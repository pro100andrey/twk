/// A program run in a pseudo-terminal, through dart:ffi on Linux and macOS.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart' show visibleForTesting;
import 'package:twk_core/twk_core.dart' show maxCellPixels;

import 'libc.dart' as c;

// Examples can assume:
// import 'dart:io';

/// The most one message of [Pty.output] carries.
const _chunk = 65536;

/// How many messages may wait for the listener before the pseudo-terminal
/// is read no further (and the program blocks in its writes).
const _inFlight = 4;

// What the main isolate tells the I/O isolate, a byte each through a pipe.
const _ack = 0x61; // a message of output was taken
const _want = 0x77; // say when the master takes writes again
const _quit = 0x71; // stop reading: the terminal is closed

/// How long a program may run on after [Pty.close] hung its terminal up
/// before it is killed.
const _hangUpGrace = Duration(seconds: 1);

// What the I/O isolate tells the main one, besides output and the end.
const _writable = 'writable';
const _hangup = 'hangup';

/// [Pty.tellsExitCode]: macOS by a kqueue watching the program from
/// before it runs (it starts suspended), Linux from 6.15 by the pidfd
/// (PIDFD_INFO_EXIT) where it is made with the program (pidfd_spawn): one
/// opened after it may come after the VM reaped a program that ended at
/// once.
final bool _tellsExitCode = () {
  if (Platform.isMacOS) {
    return true;
  }
  if (!c.spawnMakesPidfd) {
    return false;
  }
  final version = RegExp(
    r'(\d+)\.(\d+)',
  ).firstMatch(Platform.operatingSystemVersion);
  if (!Platform.isLinux || version == null) {
    return false;
  }
  final [major, minor] = [
    for (final i in [1, 2]) int.parse(version[i]!),
  ];
  return major > 6 || major == 6 && minor >= 15;
}();

/// The variables that name the terminal a program runs in, or the
/// multiplexer, and those that say this process runs in CI: this
/// process's, which a program in the emulator is not in, so they are left
/// out of its environment ([Pty.start]); [Pty.start]'s `environment` can
/// set any of them. As tool/pty_run.py's HOST_TERMINAL, held to the same
/// names by test/tool/host_terminal_test.dart.
const _hostTerminal = {
  'TERM_PROGRAM',
  'TERM_PROGRAM_VERSION',
  'TERM_SESSION_ID',
  'LC_TERMINAL',
  'LC_TERMINAL_VERSION',
  'COLORFGBG',
  'ITERM_SESSION_ID',
  'KITTY_WINDOW_ID',
  'KITTY_PID',
  'GHOSTTY_RESOURCES_DIR',
  'WEZTERM_PANE',
  'WEZTERM_EXECUTABLE',
  'KONSOLE_VERSION',
  'KONSOLE_DBUS_SESSION',
  'VTE_VERSION',
  'WT_SESSION',
  'ALACRITTY_WINDOW_ID',
  'TMUX',
  'TMUX_PANE',
  'STY',
  'XTERM_VERSION',
  'MLTERM',
  // what twk_core's runsInCi takes for a build: its apps then write plain
  // text, not frames
  'CI',
  'CONTINUOUS_INTEGRATION',
  'BUILD_NUMBER',
  'RUN_ID',
};

/// The environment of a program [Pty.start] runs: [parent] without the
/// variables that name the terminal it runs in, TERM and COLORTERM of the
/// emulator, [given] over all of them. Not exported.
Map<String, String> ptyEnvironment(
  Map<String, String> parent,
  Map<String, String>? given,
) => {
  for (final MapEntry(:key, :value) in parent.entries)
    if (!_hostTerminal.contains(key)) key: value,
  'TERM': 'xterm-256color',
  'COLORTERM': 'truecolor',
  ...?given,
};

/// How the program's terminal processes what it writes (`c_oflag`), set
/// before the program runs ([Pty.start]'s `output`).
enum PtyOutput {
  /// As the system made it: the flags are left alone.
  system,

  /// As a terminal gives them: output processed, NL written as CR NL
  /// (OPOST and ONLCR), tabs not expanded (TAB0), no CR written as NL,
  /// none left out in column 0 and NL not doing CR's work (no OCRNL,
  /// ONOCR or ONLRET). What reaches [Pty.output] is then the program's
  /// bytes with a CR before each LF ([Pty.nlToCrNl]).
  terminal,
}

/// Bigger than `struct termios` on Linux (60 bytes) and macOS (72).
const _termiosBytes = 256;

/// The terminal's attributes as the I/O isolate read them through the
/// master ([Pty.modesAtEnd]).
final class _Modes {
  const _Modes(this.bytes);

  final Uint8List bytes;
}

/// The program's end, as the I/O isolate saw it.
final class _Exited {
  const _Exited(this.code);

  /// See [Pty.exitCode].
  final int? code;
}

/// A program run in a pseudo-terminal: what it writes comes out of
/// [output], what [write] is given it reads from its terminal, and
/// [resize] sets the size it reads (TIOCGWINSZ) and sends it SIGWINCH.
///
/// The program leads a session of its own with the pseudo-terminal as its
/// controlling terminal and its process group in the foreground: `tty`
/// names [ttyName], Ctrl+C written to it is SIGINT to that group, a shell
/// runs jobs and stops them with Ctrl+Z. It starts with every signal at
/// its default and none blocked, IUTF8 set on the terminal.
///
/// The child is made with posix_spawn (pidfd_spawn where glibc has it),
/// never with a fork of the VM: a new session (POSIX_SPAWN_SETSID), the
/// slave opened as descriptor 0 by its leader, which makes it the
/// controlling terminal, then duplicated to 1 and 2, every other
/// descriptor closed. macOS opens it before the session is made: there
/// `/bin/sh` opens it again as the leader, then execs the program through
/// `env`, the environment given to sh as its own. The master is read by
/// an isolate of its own polling it, which also waits for the program's
/// end.
///
/// `ls` run to its end, its output printed:
///
/// ```dart
/// final pty = Pty.start('ls', const ['--color=always']);
/// await pty.output.forEach(stdout.add);
/// print('exit code: ${await pty.exitCode}');
/// ```
///
/// See also:
///
///  * `TerminalSession`, a program in a [Pty] with the emulator it writes
///    to, for a `TerminalView`.
final class Pty {
  Pty._(
    this.pid,
    this.ttyName,
    this._master,
    this._pidfd,
    this._wakeIn,
    this._wakeOut,
    this._width,
    this._height,
    this._cellWidth,
    this._cellHeight,
  ) : _scratch = c.calloc(1, _chunk + 16).cast();

  /// Runs [executable] with [arguments] in a new pseudo-terminal of
  /// [width] by [height] cells.
  ///
  /// The program's environment is this process's (unless
  /// [includeParentEnvironment] is false) without the variables that name
  /// the terminal this process runs in (`TERM_PROGRAM`, `LC_TERMINAL`,
  /// `KITTY_WINDOW_ID`, `TMUX` and kin), with
  /// TERM set to `xterm-256color`, the dialect the emulator speaks, and
  /// COLORTERM to `truecolor`, and [environment] over all of them: a
  /// program in the emulator is not told it runs in the terminal around
  /// it. An [executable] without a slash is looked for in its PATH.
  /// [cellWidth] and [cellHeight] are the size of a cell in pixels, 0 where
  /// it is not known: the program reads it as the terminal's size in
  /// pixels (`ws_xpixel` and `ws_ypixel` of TIOCGWINSZ, [width] and
  /// [height] times a cell), which `kitten icat`, chafa and others size an
  /// image by, and is told 0 by 0 without it. Both must be known (not 0) to
  /// be told; a size in pixels is at most 65535.
  /// [output] says how the terminal processes the program's output; it is
  /// set before the program runs, so its first byte is already so.
  /// Throws a [ProcessException] when the program can't be started (on
  /// macOS, where sh execs it through env, one found and executable that
  /// still won't run, of another architecture or with a bad `#!` line,
  /// ends at once instead, its exit code env's, 126 or 127), an
  /// [ArgumentError] for an argument, a variable or a directory with a NUL
  /// character in it, an [UnsupportedError] off Linux and macOS.
  factory Pty.start(
    String executable,
    List<String> arguments, {
    int width = 80,
    int height = 24,
    int cellWidth = 0,
    int cellHeight = 0,
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    PtyOutput output = PtyOutput.system,
  }) {
    if (!Platform.isLinux && !Platform.isMacOS) {
      throw UnsupportedError('Pty runs on Linux and macOS only');
    }
    _checkSize(width, height, cellWidth, cellHeight);
    final env = ptyEnvironment(
      includeParentEnvironment ? Platform.environment : const {},
      environment,
    );
    final path = _resolve(executable, arguments, env['PATH']);
    final scope = c.NativeScope();
    final attr = scope.alloc<Void>(1024);
    final actions = scope.alloc<Void>(1024);
    var attrMade = false;
    var actionsMade = false;
    var master = -1;
    var slave = -1;
    final wake = scope.alloc<Int>(2 * sizeOf<Int>())
      ..[0] = -1
      ..[1] = -1;
    Never fail(String call, int code) => throw ProcessException(
      executable,
      arguments,
      c.describe(call, code),
      code,
    );
    void check(String call, int rc) {
      if (rc != 0) {
        fail(call, rc);
      }
    }

    // the program once spawned, until a Pty answers for it
    var spawnedPid = -1;
    var spawnedPidfd = -1;
    // the kqueue watching it (macOS), until the I/O isolate has it
    var spawnedKq = -1;
    try {
      if (c.pipe(wake) != 0) {
        fail('pipe', c.errno);
      }
      c.setCloexec(wake[0]);
      c.setCloexec(wake[1]);
      c.setNonblocking(wake[1]);
      master = c.posixOpenpt(c.oRdwr | c.oNoctty);
      if (master < 0) {
        fail('posix_openpt', c.errno);
      }
      c.setCloexec(master);
      if (c.grantpt(master) != 0) {
        fail('grantpt', c.errno);
      }
      if (c.unlockpt(master) != 0) {
        fail('unlockpt', c.errno);
      }
      final name = c.ptsName(master, scope);
      final slavePath = scope.string(name);
      // Opened here too, to set it up before the program runs; O_NOCTTY,
      // so it never becomes this process's controlling terminal.
      slave = c.open(slavePath, c.oRdwr | c.oNoctty | c.oCloexec, 0);
      if (slave < 0) {
        fail('open $name', c.errno);
      }
      if (!_setSize(
        slave,
        width,
        height,
        cellWidth,
        cellHeight,
        scope.alloc(8),
      )) {
        fail('ioctl TIOCSWINSZ', c.errno);
      }
      // c_iflag's low 32 bits come first on both (a 64-bit field on macOS,
      // little-endian on x86-64 and arm64).
      final termios = scope.alloc<Uint32>(256);
      if (c.tcgetattr(slave, termios.cast()) == 0) {
        termios.value |= c.iutf8;
        if (output == PtyOutput.terminal) {
          // c_oflag follows c_iflag, as wide as it: 32 bits on Linux, 64 on
          // macOS (little-endian on both, so its low half is the first)
          final oflag = termios + (Platform.isMacOS ? 2 : 1);
          oflag.value =
              (oflag.value | c.opost | c.onlcr) &
              ~(c.ocrnl | c.onocr | c.onlret | c.tabExpand);
        }
        c.tcsetattr(slave, c.tcsanow, termios.cast());
      }

      check('posix_spawnattr_init', c.spawnattrInit(attr));
      attrMade = true;
      final none = scope.alloc<Void>(256);
      final all = scope.alloc<Void>(256);
      c.sigemptyset(none);
      c.sigfillset(all);
      check('posix_spawnattr_setsigmask', c.spawnattrSetsigmask(attr, none));
      // What the VM ignores (SIGPIPE) would stay ignored across exec.
      check(
        'posix_spawnattr_setsigdefault',
        c.spawnattrSetsigdefault(attr, all),
      );
      check(
        'posix_spawnattr_setflags (POSIX_SPAWN_SETSID needs glibc 2.26)',
        c.spawnattrSetflags(
          attr,
          c.spawnSetsid |
              c.spawnSetSigMask |
              c.spawnSetSigDef |
              c.spawnCloexecDefault |
              c.spawnStartSuspended,
        ),
      );
      check('posix_spawn_file_actions_init', c.actionsInit(actions));
      actionsMade = true;
      if (workingDirectory != null) {
        final addchdir =
            c.actionsAddchdir ??
            (throw UnsupportedError(
              'posix_spawn_file_actions_addchdir_np is missing',
            ));
        check(
          'posix_spawn_file_actions_addchdir_np',
          addchdir(actions, scope.string(workingDirectory)),
        );
      }
      // Opened by the new session's leader without O_NOCTTY: it becomes
      // the controlling terminal, the leader's process group the
      // foreground one.
      check(
        'posix_spawn_file_actions_addopen',
        c.actionsAddopen(actions, 0, slavePath, c.oRdwr, 0),
      );
      check(
        'posix_spawn_file_actions_adddup2',
        c.actionsAdddup2(actions, 0, 1),
      );
      check(
        'posix_spawn_file_actions_adddup2',
        c.actionsAdddup2(actions, 0, 2),
      );
      if (c.actionsAddclosefrom case final closefrom?) {
        check(
          'posix_spawn_file_actions_addclosefrom_np',
          closefrom(actions, 3),
        );
      }
      final pid = scope.alloc<Int>(sizeOf<Int>());
      final pidfd = scope.alloc<Int>(sizeOf<Int>());
      final entries = [
        for (final MapEntry(:key, :value) in env.entries) '$key=$value',
      ];
      // macOS opens the file actions' slave before the new session is made
      // (POSIX_SPAWN_SETSID), so it is no controlling terminal: Ctrl+C
      // would signal nothing, a shell run no jobs, close hang up nothing.
      // sh, the session's leader by then, opens it again, which makes it
      // one, and execs the program through env, in the environment as
      // given (sh's own, not in its arguments, which ps shows anyone;
      // without what sh adds to it, PWD and SHLVL where they weren't, with
      // the prompts it unsets) and
      // its name as argv[0], which env finds in that environment's PATH
      // as posix_spawn would.
      final (
        String spawned,
        List<String> argv,
        List<String> envp,
      ) = Platform.isMacOS
          ? (
              '/bin/sh',
              macosSpawnArgv(
                name: name,
                env: env,
                path: path,
                executable: executable,
                arguments: arguments,
              ),
              entries,
            )
          : (path, [executable, ...arguments], entries);
      check(
        'posix_spawn $path',
        c.spawn(
          pid,
          pidfd,
          scope.string(spawned),
          actions,
          attr,
          scope.strings(argv),
          scope.strings(envp),
        ),
      );
      spawnedPid = pid.value;
      spawnedPidfd = pidfd.value;
      // macOS: the program's end told through a kqueue, whoever waits for
      // it (the VM does, while a Process of its own runs). It was made
      // suspended, so the watch is set before it runs and cannot miss its
      // end; then it is let run. A watch that could not be made (-1)
      // leaves waitpid, as in Linux before 6.15.
      final kq = spawnedKq = Platform.isMacOS ? c.watchExit(pid.value) : -1;
      // refused, it would stay stopped, and the Pty never end: killed
      // instead, by the catch below
      if (Platform.isMacOS &&
          !signalProcess(pid.value, -1, ProcessSignal.sigcont)) {
        throw StateError('the program could not be let run (SIGCONT)');
      }
      c.setNonblocking(master);
      final pty = Pty._(
        pid.value,
        name,
        master,
        pidfd.value,
        wake[0],
        wake[1],
        width,
        height,
        cellWidth,
        cellHeight,
      );
      // the Pty answers for the program from here on
      spawnedPid = -1;
      spawnedPidfd = -1;
      spawnedKq = -1;
      unawaited(
        Isolate.spawn(
          _ioLoop,
          (master, wake[0], pid.value, pidfd.value, kq, pty._port.sendPort),
          onExit: pty._port.sendPort,
          onError: pty._port.sendPort,
          debugName: 'pty ${pid.value}',
        ).then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) {
            if (kq >= 0) {
              c.close(kq); // the I/O isolate never ran to close it
            }
            pty._ioFailed(error, stack);
          },
        ),
      );
      return pty;
    } catch (_) {
      // a program spawned that no Pty will answer for (suspended on
      // macOS, which nothing would let run) is killed, not left behind
      if (spawnedPid > 0 || spawnedPidfd >= 0) {
        signalProcess(spawnedPid, spawnedPidfd, ProcessSignal.sigkill);
      }
      if (spawnedPidfd >= 0) {
        c.close(spawnedPidfd);
      }
      if (spawnedKq >= 0) {
        c.close(spawnedKq);
      }
      _reapKilled(spawnedPid);
      for (final fd in [master, wake[0], wake[1]]) {
        if (fd >= 0) {
          c.close(fd);
        }
      }
      rethrow;
    } finally {
      if (slave >= 0) {
        c.close(slave);
      }
      if (attrMade) {
        c.spawnattrDestroy(attr);
      }
      if (actionsMade) {
        c.actionsDestroy(actions);
      }
      scope.release();
    }
  }

  /// The program's process id, or -1 when it ended before its id was read.
  final int pid;

  /// The slave's path, e.g. `/dev/pts/3`: what `tty` prints in it.
  final String ttyName;

  int _master;

  /// A pidfd for the program, or -1: closed here (then -1), used by the I/O
  /// isolate.
  int _pidfd;
  final int _wakeIn;
  final int _wakeOut;

  /// [_chunk] bytes for writes, then the wake byte and a winsize.
  final Pointer<Uint8> _scratch;

  late final _port = RawReceivePort(_onMessage, 'pty');
  late final _output = StreamController<Uint8List>(
    onListen: _payAcks,
    onResume: _payAcks,
    onCancel: _payAcks,
  );
  final _exit = Completer<int?>();
  final _pending = ListQueue<Uint8List>();
  var _pendingAt = 0;
  var _awaiting = false;
  var _acksOwed = 0;
  var _closed = false;
  var _hungUp = false;
  var _ended = false;
  Uint8List? _modesAtEnd;
  int _width;
  int _height;
  int _cellWidth;
  int _cellHeight;

  /// What the program writes to its terminal, in pieces of up to 64 KiB.
  /// Single-subscription; while it isn't listened to or is paused, the
  /// terminal is read no further and the program blocks in its writes. It
  /// ends when every descriptor of the slave was closed (the program and
  /// what it left running ended, or closed them), or [close] was called.
  ///
  /// Ended so, the terminal is hung up once the program ended, not
  /// before: a program closes its terminal before its exit (cat at the end
  /// of its input does), and the hang-up's SIGHUP would kill it in
  /// between, its exit code lost.
  Stream<Uint8List> get output => _output.stream;

  /// The program's exit code once it ended, the signal's number negated
  /// when one killed it (as `dart:io`'s `Process.exitCode`).
  ///
  /// The VM waits for any child while a `Process` it started runs, so it
  /// may take the program's end first; the code is then still known: on
  /// Linux 6.15 and later through the pidfd made with the program
  /// (pidfd_spawn, glibc 2.39), on macOS through a kqueue (EVFILT_PROC,
  /// NOTE_EXITSTATUS) set while the program, spawned suspended, has not
  /// run yet. Elsewhere it is null in that case: on an older Linux, or
  /// one whose pidfd is opened after the spawn, which a program that ended
  /// at once and was reaped is gone before. [tellsExitCode] says which of
  /// those this platform is.
  Future<int?> get exitCode => _exit.future;

  /// Whether [exitCode] knows the code of a program the VM waited for
  /// first: on macOS, and on Linux 6.15 and later with pidfd_spawn;
  /// elsewhere it is null then, as a test that also runs a `Process` (the
  /// test runner's compiler does throughout) finds. The testing guide's
  /// recipe expects the code by it.
  static bool get tellsExitCode => _tellsExitCode;

  /// The terminal's attributes (`struct termios`, in 256 bytes) as the
  /// program left them, read through the master when it
  /// ended or when the terminal hung up, whichever came first; null
  /// before, or where they could not be read.
  ///
  /// A descriptor of the slave of one's own reads them no more by then on
  /// macOS, which revokes a session's controlling terminal once its
  /// leader ends: what checks that a program put its terminal back reads
  /// them here.
  Uint8List? get modesAtEnd => _modesAtEnd;

  /// Whether the terminal writes the program's NL as CR NL (OPOST and ONLCR of
  /// `c_oflag`), read through the master when asked, a system call each
  /// time: a program's bare LF reaches [output] with the CR before it
  /// while it is true. Once the master is closed (soon after the program
  /// ended, or [close]) it is the flag as [modesAtEnd] has it, so a
  /// program that ended before the question was asked still has its
  /// answer; null where the kernel would not say, or when the terminal
  /// closed before the attributes were read.
  bool? get nlToCrNl {
    if (_master < 0) {
      final left = _modesAtEnd;
      if (left == null) {
        return null;
      }
      final oflag = Platform.isMacOS ? 2 : 1;
      final flags = ByteData.sublistView(left)
          .getUint32(oflag * 4, Endian.host);
      return flags & (c.opost | c.onlcr) == (c.opost | c.onlcr);
    }
    final scope = c.NativeScope();
    try {
      final termios = scope.alloc<Uint32>(_termiosBytes);
      if (c.tcgetattr(_master, termios.cast()) != 0) {
        return null;
      }
      final oflag = termios + (Platform.isMacOS ? 2 : 1);
      return oflag.value & (c.opost | c.onlcr) == (c.opost | c.onlcr);
    } finally {
      scope.release();
    }
  }

  /// The process group in the foreground of the terminal (tcgetpgrp(3) on
  /// the master): the program's own, [pid], while it alone runs there, and
  /// another while a shell started in it runs a job in the foreground
  /// (`less`, a build); null once the master is closed (soon after
  /// [close]), or where the kernel would not say. Read when asked: a
  /// system call each time.
  ///
  /// Whether a shell is busy, to ask before closing it:
  ///
  /// ```dart
  /// final pty = Pty.start('bash', const []);
  /// final group = pty.foregroundProcessGroup;
  /// final busy = group != null && group != pty.pid;
  /// ```
  int? get foregroundProcessGroup {
    if (_master < 0) {
      return null;
    }
    final group = c.tcgetpgrp(_master);
    return group > 0 ? group : null;
  }

  /// How many columns the terminal has, as [resize] set it last.
  int get width => _width;

  /// How many rows the terminal has, as [resize] set it last.
  int get height => _height;

  /// The width of a cell in pixels the program's terminal says it has, as
  /// [resize] set it last; 0 where it is not known.
  int get cellWidth => _cellWidth;

  /// The height of a cell in pixels, as [cellWidth].
  int get cellHeight => _cellHeight;

  /// How many bytes of the program's output the master holds that this
  /// side has not read yet (FIONREAD); null once the master is closed or
  /// where the kernel would not say. For a test's report of a wait that
  /// failed: output the program wrote that is still there, unread, is a
  /// reader that stopped, not output the terminal lost.
  @visibleForTesting
  int? get debugUnreadOutput {
    if (_master < 0) {
      return null;
    }
    final n = c.calloc(1, 8).cast<Int>();
    try {
      return c.ioctl(_master, c.fionread, n.cast()) == 0 ? n.value : null;
    } finally {
      c.free(n.cast());
    }
  }

  /// Hands [bytes] to the program as typed input. What the terminal doesn't
  /// take at once waits, in order, for the program to read; dropped once
  /// the terminal hung up or was closed.
  void write(List<int> bytes) {
    if (_closed || _hungUp || bytes.isEmpty) {
      return;
    }
    final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    if (_pending.isEmpty) {
      final done = _writeSome(data, 0);
      if (done == data.length) {
        return;
      }
      _pending.add(Uint8List.fromList(Uint8List.sublistView(data, done)));
      _pendingAt = 0;
    } else {
      _pending.add(Uint8List.fromList(data));
    }
    _awaitWritable();
  }

  /// Sets the terminal's size; the program's foreground process group gets
  /// SIGWINCH when it changed. A [cellWidth] and [cellHeight], in pixels
  /// (0 for not known), change the size in pixels the program reads
  /// ([Pty.start]); left out, they stay as they were.
  void resize(int width, int height, {int? cellWidth, int? cellHeight}) {
    final cw = cellWidth ?? _cellWidth;
    final ch = cellHeight ?? _cellHeight;
    _checkSize(width, height, cw, ch);
    if (width == _width &&
        height == _height &&
        cw == _cellWidth &&
        ch == _cellHeight) {
      return;
    }
    _width = width;
    _height = height;
    _cellWidth = cw;
    _cellHeight = ch;
    if (_master >= 0) {
      _setSize(_master, width, height, cw, ch, (_scratch + _chunk + 8).cast());
    }
  }

  /// Sends [signal] to the program; false once it ended or when it
  /// couldn't be sent.
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) =>
      !_exit.isCompleted && signalProcess(pid, _pidfd, signal);

  /// Hangs the terminal up, as closing its window does: [output] ends,
  /// input still waiting is dropped, and the program (with its foreground
  /// job) gets SIGHUP as the master closes, also when it closed the
  /// terminal itself and runs on. A program still running a second later,
  /// one that ignores SIGHUP, is killed (SIGKILL): until it ends, the
  /// terminal's resources stay and keep this process from exiting.
  void close() {
    if (_closed) {
      return;
    }
    _closed = true;
    _pending.clear();
    if (_hungUp) {
      // the I/O isolate reads the master no more: it is closed here
      _closeMaster();
    } else {
      _wake(_quit);
    }
    // real time: the app's clock (`TWK_DRIVEN`) is not for a program's end
    Zone.root.createTimer(_hangUpGrace, () {
      // once the I/O isolate ended, the program was reaped or killed
      if (!_ended && !_exit.isCompleted) {
        signalProcess(pid, _pidfd, ProcessSignal.sigkill);
      }
    });
  }

  void _onMessage(Object? message) {
    switch (message) {
      case final TransferableTypedData data:
        _output.add(data.materialize().asUint8List());
        if (_output.isPaused) {
          _acksOwed++;
        } else {
          _wake(_ack);
        }
      case _writable:
        _flush();
      case _hangup:
        // on close, or every descriptor of the slave closed: the master is
        // closed then, or once the program ended (_end)
        _hangUp(closeMaster: _closed);
      case _Modes(:final bytes):
        _modesAtEnd ??= bytes;
      case _Exited(:final code):
        _exit.complete(code);
      case [final Object error, final Object? stack]:
        _output.addError(RemoteError('$error', '$stack'));
      case null:
        _end();
    }
  }

  void _ioFailed(Object error, StackTrace stack) {
    _output.addError(error, stack);
    _end();
  }

  /// The I/O isolate ended: after the hang-up and the program's end, or
  /// when it failed (the program is then killed).
  void _end() {
    if (_ended) {
      return;
    }
    _ended = true;
    _port.close();
    c.close(_wakeIn);
    c.close(_wakeOut);
    if (!_exit.isCompleted) {
      signalProcess(pid, _pidfd, ProcessSignal.sigkill);
    }
    if (_pidfd >= 0) {
      c.close(_pidfd);
      _pidfd = -1;
    }
    _hangUp();
    c.free(_scratch.cast());
    if (!_exit.isCompleted && pid <= 0) {
      _exit.complete(null);
    } else if (!_exit.isCompleted) {
      final status = c.calloc(1, sizeOf<Int>()).cast<Int>();
      // real time, as the hang-up grace
      Zone.root.createPeriodicTimer(const Duration(milliseconds: 10), (timer) {
        final r = c.waitpid(pid, status, c.wnohang);
        if (r != 0) {
          timer.cancel();
          _exit.complete(r == pid ? _exitCodeOf(status.value) : null);
          c.free(status.cast());
        }
      });
    }
  }

  /// The output ends, the input is dropped; with [closeMaster] the
  /// terminal is hung up.
  void _hangUp({bool closeMaster = true}) {
    if (closeMaster) {
      _closeMaster();
    }
    if (_hungUp) {
      return;
    }
    _hungUp = true;
    _pending.clear();
    unawaited(_output.close());
  }

  void _closeMaster() {
    if (_master >= 0) {
      c.close(_master);
      _master = -1;
    }
  }

  void _payAcks() {
    for (; _acksOwed > 0; _acksOwed--) {
      _wake(_ack);
    }
  }

  void _wake(int byte) {
    if (_ended) {
      return;
    }
    final p = (_scratch + _chunk)..value = byte;
    c.write(_wakeOut, p.cast(), 1);
  }

  void _awaitWritable() {
    if (!_awaiting) {
      _awaiting = true;
      _wake(_want);
    }
  }

  void _flush() {
    _awaiting = false;
    while (_pending.isNotEmpty && !_hungUp) {
      final head = _pending.first;
      final at = _writeSome(head, _pendingAt);
      if (at < head.length) {
        _pendingAt = at;
        _awaitWritable();
        return;
      }
      _pending.removeFirst();
      _pendingAt = 0;
    }
  }

  /// Writes [data] from [start] on until the master takes no more; where
  /// it got to (the end when the write failed for good).
  int _writeSome(Uint8List data, int start) {
    var at = start;
    while (at < data.length) {
      final n = math.min(data.length - at, _chunk);
      _scratch.asTypedList(n).setRange(0, n, data, at);
      final wrote = c.write(_master, _scratch.cast(), n);
      if (wrote > 0) {
        at += wrote;
        continue;
      }
      final error = c.errno;
      if (wrote < 0 && error == c.eintr) {
        continue;
      }
      return wrote < 0 && error != c.eagain ? data.length : at;
    }
    return at;
  }
}

/// The most columns or rows a pty's size holds (an unsigned short).
const _maxCells = 0xffff;

void _checkSize(
  int width,
  int height, [
  int cellWidth = 0,
  int cellHeight = 0,
]) {
  RangeError.checkValueInInterval(width, 1, _maxCells, 'width');
  RangeError.checkValueInInterval(height, 1, _maxCells, 'height');
  RangeError.checkValueInInterval(cellWidth, 0, maxCellPixels, 'cellWidth');
  RangeError.checkValueInInterval(cellHeight, 0, maxCellPixels, 'cellHeight');
}

/// TIOCSWINSZ on [fd], through the 8 bytes at [winsize]: `struct winsize`,
/// four unsigned shorts (rows, columns, width and height in pixels) on both
/// Linux and macOS. The pixels are the cells' times their size, both 0 where
/// a cell's size is not known, and at most 65535.
bool _setSize(
  int fd,
  int width,
  int height,
  int cellWidth,
  int cellHeight,
  Pointer<Uint16> winsize,
) {
  final known = cellWidth > 0 && cellHeight > 0;
  winsize
    ..[0] = height
    ..[1] = width
    ..[2] = known ? math.min(width * cellWidth, maxCellPixels) : 0
    ..[3] = known ? math.min(height * cellHeight, maxCellPixels) : 0;
  return c.ioctl(fd, c.tiocswinsz, winsize.cast()) == 0;
}

/// [executable] itself when it has a slash, else the first executable file
/// of that name in [path], as execvp looks.
String _resolve(String executable, List<String> arguments, String? path) {
  if (executable.contains('/')) {
    return executable;
  }
  if (executable.isNotEmpty) {
    for (final dir in (path ?? '/usr/bin:/bin').split(':')) {
      final candidate = '${dir.isEmpty ? '.' : dir}/$executable';
      final stat = FileStat.statSync(candidate);
      if (stat.type == FileSystemEntityType.file && stat.mode & 0x49 != 0) {
        return candidate;
      }
    }
  }
  throw ProcessException(executable, arguments, 'not found in PATH', 2);
}

/// A wait status as `dart:io` gives exit codes.
/// Sends [signal] to the program [pid] and [pidfd] name: through the pidfd
/// where there is one, which reaches that process and no other, else by
/// [pid] only when it is positive — kill(2) with 0 signals the caller's
/// process group and with -1 every process the user owns. False when it
/// wasn't sent. [throughPidfd], [toPidfd] and [toPid] stand in for the
/// system in tests.
bool signalProcess(
  int pid,
  int pidfd,
  ProcessSignal signal, {
  bool? throughPidfd,
  int Function(int pidfd, int signal) toPidfd = c.pidfdSendSignal,
  bool Function(int pid, ProcessSignal signal) toPid = Process.killPid,
}) {
  if (pidfd >= 0 && (throughPidfd ?? c.pidfdSignals)) {
    return toPidfd(pidfd, signal.signalNumber) == 0;
  }
  return pid > 0 && toPid(pid, signal);
}

int _exitCodeOf(int status) =>
    status & 0x7f == 0 ? status >> 8 & 0xff : -(status & 0x7f);

/// Waits for the program [pid], killed after a setup that failed, so that
/// no zombie of it is left: at once where it is gone, else every 10 ms for
/// up to a second, without blocking (waitpid is a leaf call). Nothing for
/// a pid that is not positive, which names no child of this process but
/// any of them.
void _reapKilled(int pid) {
  if (pid <= 0) {
    return;
  }
  final status = c.calloc(1, sizeOf<Int>()).cast<Int>();
  // its id once reaped, -1 once the VM reaped it (a Process ran): done
  bool reaped() => c.waitpid(pid, status, c.wnohang) != 0;
  if (reaped()) {
    c.free(status.cast());
    return;
  }
  var tries = 0;
  Zone.root.createPeriodicTimer(const Duration(milliseconds: 10), (timer) {
    if (reaped() || ++tries >= 100) {
      timer.cancel();
      c.free(status.cast());
    }
  });
}

/// The I/O isolate: reads the master while the listener keeps up, says
/// when it takes writes again, waits for the program's end (on a pidfd
/// where there is one, else every 20 ms). It polls with a timeout either
/// way, so the VM can stop it when it exits.
void _ioLoop((int, int, int, int, int, SendPort) args) {
  final (master, wake, pid, pidfd, kq, port) = args;
  final scope = c.NativeScope();
  final fds = scope.alloc<c.PollFd>(3 * sizeOf<c.PollFd>());
  final buf = scope.alloc<Uint8>(_chunk);
  final status = scope.alloc<Int>(sizeOf<Int>());
  var reading = true;
  var reaped = false;
  var wantOut = false;
  var inFlight = 0;
  // Running since waitpid found the program waited for by somebody else:
  // the kernel keeps its end for the pidfd a few milliseconds later (or
  // never, before Linux 6.15).
  Stopwatch? taken;

  // the terminal's attributes, through the master while it is read
  // (closed by the main isolate once it hung up): what the program left
  final termios = scope.alloc<Uint8>(_termiosBytes);
  void modes() {
    if (reading && c.tcgetattr(master, termios.cast()) == 0) {
      port.send(_Modes(Uint8List.fromList(termios.asTypedList(_termiosBytes))));
    }
  }

  void ended(int? status) {
    modes();
    reaped = true;
    port.send(_Exited(status == null ? null : _exitCodeOf(status)));
  }

  void hangUp() {
    modes();
    reading = false;
    port.send(_hangup);
  }

  void watch(int at, int fd, int events) => fds[at]
    ..fd = fd
    ..events = events
    ..revents = 0;

  try {
    while (reading || !reaped) {
      var n = 0;
      final masterAt = reading && (inFlight < _inFlight || wantOut) ? n++ : -1;
      if (masterAt >= 0) {
        watch(
          masterAt,
          master,
          (inFlight < _inFlight ? c.pollIn : 0) | (wantOut ? c.pollOut : 0),
        );
      }
      final wakeAt = n++;
      watch(wakeAt, wake, c.pollIn);
      final pidAt = !reaped && pidfd >= 0 && taken == null ? n++ : -1;
      if (pidAt >= 0) {
        watch(pidAt, pidfd, c.pollIn);
      }
      final timeout = reaped
          ? 1000
          : taken != null
          ? 5
          : pidfd < 0
          ? 20
          : 1000;
      if (c.poll(fds, n, timeout) < 0) {
        continue;
      }
      if (fds[wakeAt].revents != 0) {
        final got = c.read(wake, buf.cast(), 64);
        for (var i = 0; i < got; i++) {
          switch (buf[i]) {
            case _ack:
              inFlight--;
            case _want:
              wantOut = true;
            case _quit when reading:
              hangUp();
          }
        }
      }
      if (masterAt >= 0 && reading) {
        final revents = fds[masterAt].revents;
        final broken = revents & (c.pollHup | c.pollErr | c.pollNval) != 0;
        if (wantOut && (revents & c.pollOut != 0 || broken)) {
          wantOut = false;
          port.send(_writable);
        }
        if (inFlight < _inFlight && (revents & c.pollIn != 0 || broken)) {
          var got = 0;
          var eof = false;
          while (got < _chunk) {
            final r = c.read(master, (buf + got).cast(), _chunk - got);
            if (r > 0) {
              got += r;
              continue;
            }
            final error = r < 0 ? c.errno : 0;
            if (error == c.eintr) {
              continue;
            }
            // 0 or EIO: every descriptor of the slave was closed.
            eof = error != c.eagain;
            break;
          }
          if (got > 0) {
            port.send(TransferableTypedData.fromList([buf.asTypedList(got)]));
            inFlight++;
          }
          if (eof) {
            hangUp();
          }
        }
      }
      if (!reaped && taken == null && (pidAt < 0 || fds[pidAt].revents != 0)) {
        if (pid <= 0) {
          // No id to wait for (the program ended before it was read):
          // waitpid would reap any child; the pidfd tells its end.
          taken = Stopwatch()..start();
        } else {
          final r = c.waitpid(pid, status, c.wnohang);
          if (r == pid) {
            ended(status.value);
          } else if (r < 0 && c.errno == c.echild) {
            taken = Stopwatch()..start();
          }
        }
      }
      if (!reaped && taken != null) {
        final how = pidfd >= 0
            ? c.pidfdExitStatus(pidfd)
            : kq >= 0
            ? c.exitStatusFrom(kq)
            : null;
        if (how != null || pidfd < 0 || taken.elapsedMilliseconds > 500) {
          ended(how);
        }
      }
    }
  } finally {
    if (kq >= 0) {
      c.close(kq);
    }
    scope.release();
  }
}

/// The arguments `sh` is spawned with on macOS (see `Pty.start`): it execs
/// the program through `/usr/bin/env`, which takes an argument with a `=` as
/// an assignment (after `--` as well), so a [executable] with one is not
/// given to `env` but to `/usr/bin/nice -n 0`, which execs it as it is: no
/// second shell to add PWD and SHLVL or unset PS1 and PS2 again, argv[0] is
/// [path]. A bare name found by `env` in a PATH directory with a `=` needs
/// no detour. Not exported.
List<String> macosSpawnArgv({
  required String name,
  required Map<String, String> env,
  required String path,
  required String executable,
  required List<String> arguments,
}) {
  final assignments = <String>[
    for (final added in const ['PWD', 'SHLVL'])
      if (!env.containsKey(added)) ...['-u', added],
    '--',
    // what sh, not interactive, unsets of it
    for (final unset in const ['PS1', 'PS2'])
      if (env[unset] case final value?) '$unset=$value',
  ];
  return [
    'sh',
    '-c',
    r'exec 0<>"$0" 1>&0 2>&0 && exec /usr/bin/env "$@"',
    name,
    ...assignments,
    if (executable.contains('=')) ...[
      '/usr/bin/nice',
      '-n',
      '0',
      path,
    ] else
      executable,
    ...arguments,
  ];
}
