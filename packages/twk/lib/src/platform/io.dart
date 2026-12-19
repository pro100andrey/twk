/// The process packages/twk runs in, from dart:io: `platform.dart` on the
/// VM.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate' show Isolate;
import 'dart:math' show max, min;
import 'dart:typed_data' show Uint8List;

import 'package:twk_core/libc.dart' as libc show chmodPath, getppid;
import 'package:twk_core/twk_core.dart' as core show stdioIsTerminal;

import '../scroll/log_file_source.dart';
import 'file_identity.dart';
import 'follow_machine.dart';
import 'tail_event.dart';

// loaded with this library, on the VM only: a tool reaches it by `evaluate`
export 'hot_restart.dart';

/// The process's environment.
Map<String, String> get environment => Platform.environment;

/// Whether the process runs on Windows.
bool get isWindows => Platform.isWindows;

/// `\` on Windows, `/` elsewhere.
String get pathSeparator => Platform.pathSeparator;

/// The process's id.
int get processId => pid;

/// The id of the process that started this one, -1 where there is none
/// to ask (Windows).
int get parentProcessId => Platform.isWindows ? -1 : libc.getppid();

/// The path of the working directory.
String get currentDirectory => Directory.current.path;

/// The directory [tempFile] makes its files in, made at the first call.
Directory? _tempDirectory;

/// The path of a new file named [name] (or, where one of that name was made
/// before, `name_<n>` before its extension), made empty here, in a
/// directory of this process's own under the system's one for temporary
/// files: made at the first call (`createTemp`: a name nobody can predict;
/// mode 0700 on POSIX, set here with chmod(2) as the directory's own depends
/// on the system) and used for the rest, so that no file or link planted
/// beforehand is at a path to be followed, and the system's directory
/// holds one of ours however many files are made. Each file is an exclusive
/// create. Throws a [FileSystemException] where the directory or the file
/// can't be made (a full or read-only temporary directory).
String tempFile(String name) {
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final extension = dot > 0 ? name.substring(dot) : '';
  // a directory somebody cleaned away meanwhile is made again, once
  for (var again = true; ; again = false) {
    final dir = _tempDirectory ??= _makeTempDirectory();
    try {
      for (var n = 0; ; n++) {
        final path =
            '${dir.path}${Platform.pathSeparator}'
            '${n == 0 ? name : '${stem}_$n$extension'}';
        try {
          File(path).createSync(exclusive: true);
          return path;
        } on PathExistsException {
          // made before: the next name
        }
      }
    } on PathNotFoundException {
      _tempDirectory = null;
      if (!again) {
        rethrow;
      }
    }
  }
}

/// A new private directory under the system's one for temporary files.
Directory _makeTempDirectory() {
  final dir = Directory.systemTemp.createTempSync('twk_');
  if (!Platform.isWindows) {
    final error = libc.chmodPath(dir.path, 448);
    if (error != 0) {
      try {
        dir.deleteSync();
      } on FileSystemException {
        // gone already
      }
      throw FileSystemException(
        'cannot make private',
        dir.path,
        OSError('chmod failed', error),
      );
    }
  }
  return dir;
}

/// What is at a path ([kindOf]).
enum FileKind {
  /// A directory, or a link to one.
  directory,

  /// Something else: a file, a link to one, a pipe or a socket.
  file,

  /// Nothing.
  none,
}

/// What is at [path], links followed.
FileKind kindOf(String path) => switch (FileSystemEntity.typeSync(path)) {
  FileSystemEntityType.directory => FileKind.directory,
  FileSystemEntityType.notFound => FileKind.none,
  _ => FileKind.file,
};

/// An entry of a directory ([listDirectory]): its path, and whether it is
/// a directory or a link to one.
typedef DirectoryEntry = ({String path, bool isDirectory});

/// The entries of the directory at [path], or the error listing it fails
/// with.
Stream<DirectoryEntry> listDirectory(String path) =>
    Directory(path)
        .list()
        .map((entity) => (path: entity.path, isDirectory: entity is Directory));

/// The text of the file at [path], read as UTF-8, or the error reading it
/// fails with.
Future<String> readFile(String path) => File(path).readAsString();

/// The size in bytes of the file at [path]; null where it cannot be told.
Future<int?> fileSize(String path) async {
  try {
    return await File(path).length();
  } on FileSystemException {
    return null;
  }
}

/// An event each time an entry of the directory at [path] is made,
/// removed, moved or written to: of its own entries, not of those below
/// them. It fails where the directory cannot be watched, and ends once it
/// is removed.
Stream<void> watchDirectory(String path) {
  try {
    return Directory(path).watch().map<void>((_) {});
  } on FileSystemException catch (error) {
    return Stream.error(error);
  }
}

/// The file the name holds, opened once for a look, with its identity taken
/// by the name on both sides of the open: where the two differ a file was put
/// at the name meanwhile and the handle may be of either, so it is opened
/// again. Null where there is no file.
///
/// After four opens that each saw the name change, the identity told is the
/// one before the open, not the one after it: a handle of the earlier file
/// under the later one's identity would be read as that file's and the
/// later file's first bytes never told, while the earlier identity with the
/// later file's handle is found out by the next look, which sees the name
/// hold another file and starts over, the later file read again and not lost.
///
/// [open] and [identity] are the file's and the name's, parameters for a
/// test to flap them.
Future<(RandomAccessFile, Object?)?> openNamed({
  required Future<RandomAccessFile> Function() open,
  required Object? Function() identity,
}) async {
  for (var tries = 0; ; tries++) {
    final before = identity();
    final RandomAccessFile handle;
    try {
      handle = await open();
    } on FileSystemException {
      return null;
    }
    if (before == identity() || tries >= 3) {
      return (handle, before);
    }
    await handle.close();
  }
}

/// Streams the bytes written to the file at [path] from when the stream is
/// listened to, and before them the whole lines among the last [backlog]
/// bytes there were (none for 0, the whole file for null), as they come: told
/// by a watch of its directory where the system has one, and found by a
/// look at its size each [poll] all the same, where a watch misses a write
/// or does not work (a network drive). A file cut shorter than what was
/// read (truncated, written anew) is read again from its start; one not
/// there yet is waited for. Where one is read again from its start, the
/// stream holds a [FileReset] first. Ends when the subscription is cancelled.
///
/// A file replaced at [path] (another renamed over it, as log rotation and
/// atomic saves do) is read from its start too, but only where the watch
/// works: it tells the create or move of the name, by the file's own
/// history: a create or move onto the name after the file was seen not there
/// (before the stream was listened to, or by a look) is that file's
/// appearance, however late after a look found it, and replaces nothing; any
/// other is a replacement, whatever the bytes the two files start with. The
/// order of the events among themselves, and of them and a look, is not
/// relied on. The poll alone cannot tell it, `dart:io` giving no inode, so a
/// replacement no longer than what was read goes unseen on a platform
/// without a directory watch (or on a drive where it misses events), and a
/// longer one is read from the old position.
///
/// A look that has something to read opens the file once: its length and
/// the range read are of that one handle, so a file renamed over the name in
/// the middle of a look is never read at the old file's range; the look is
/// made again when the watch told a file put at the name since it began. A
/// look the name tells nothing new to opens nothing: Windows refuses a
/// writer the rename or delete of a file open anywhere, so a follower that
/// held the file at each poll would fail its rotation.
///
/// The future of the subscription's `cancel` ends with the look under way,
/// its handle closed: on Windows the file can be deleted after it. A look is
/// real I/O and goes on in the root zone with the watch, their turns no fake
/// clock's, so that the cancel ends under a clock nobody moves; only the poll
/// is the zone's.
///
/// What is a start over and what to read is decided by a [FollowMachine];
/// the stream is the file, the watch and the poll around it. The poll runs
/// on `Timer.periodic` of the zone the stream is listened to in, so a
/// test's fake clock moves it; [startPeriodic] starts it otherwise.
Stream<TailEvent> tailFile(
  String path, {
  required int? backlog,
  required Duration poll,
  Timer Function(Duration, void Function(Timer)) startPeriodic = Timer.periodic,
}) {
  final file = File(path);
  final name = file.uri.pathSegments.last;
  final machine = FollowMachine(
    tellsIdentity: knowsFileIdentity,
    eventsTell: !Platform.isMacOS,
  );
  StreamSubscription<FileSystemEvent>? watch;
  Timer? timer;
  var reading = false;
  var again = false;
  var cancelled = false;
  var looked = Completer<void>()..complete();
  late final StreamController<TailEvent> out;

  Future<(RandomAccessFile, Object?)?> openFile() => openNamed(
    open: file.open,
    identity: () => fileIdentity(path),
  );

  Future<void> look() async {
    if (reading) {
      again = true;
      return;
    }
    reading = true;
    looked = Completer<void>();
    try {
      do {
        again = false;
        final began = machine.beginLook();
        int? named;
        try {
          named = await file.length();
        } on FileSystemException {
          named = null;
        }
        if (cancelled) {
          return;
        }
        if (machine.settled(size: named, identity: fileIdentity(path))) {
          continue;
        }
        // one handle a look: the length and the range read are of the one
        // file, whatever is renamed over the name in between
        final opened = await openFile();
        final handle = opened?.$1;
        try {
          if (cancelled) {
            return;
          }
          final size = await handle?.length();
          if (cancelled) {
            return;
          }
          if (handle != null && machine.putSince(began)) {
            // a file was put at the name since the look began, and the
            // handle may be of the file it replaced: the event stays, and
            // the look is made again with a handle of the file now there
            again = true;
            continue;
          }
          final plan = machine.look(began, size: size, identity: opened?.$2);
          if (plan.reset) {
            out.add(const FileReset());
          }
          if (handle != null && plan.reads) {
            await handle.setPosition(plan.from);
            var at = plan.from;
            while (at < plan.to) {
              final bytes = await handle.read(min(plan.to - at, _readChunk));
              if (cancelled) {
                return;
              }
              if (bytes.isEmpty) {
                break;
              }
              at += bytes.length;
              final told = machine.lineStart(bytes);
              if (told.isNotEmpty) {
                out.add(FileBytes(told));
              }
              // told: a read that fails further on goes on from here
              machine.told(bytes.length);
            }
          }
        } finally {
          await handle?.close();
        }
      } while (again && !cancelled);
    } on FileSystemException {
      // gone while it was read: looked at again at the next event or poll
    } finally {
      reading = false;
      looked.complete();
    }
  }

  void lookNow() => unawaited(Zone.root.run(look));

  out = StreamController<TailEvent>(
    onListen: () {
      // the end as the stream is listened to, before anything else can
      // write: a write after it is read
      int? size;
      try {
        size = file.lengthSync();
      } on FileSystemException {
        size = null;
      }
      machine.start(
        backlog: backlog,
        size: size,
        identity: fileIdentity(path),
      );
      if (FileSystemEntity.isWatchSupported) {
        try {
          void onEvent(FileSystemEvent e) {
            machine.nameEvent(puts: _replaces(e, name));
            lookNow();
          }

          // a watch that fails (its queue overflowed, the directory gone)
          // has lost events: a look now, and the poll goes on, read what was
          // written; a file put at the name among the lost is told where
          // files are told apart, elsewhere only once it is shorter
          void onError(Object _) {
            machine.eventsLost();
            lookNow();
          }

          // in the zone of the looks: what a look reads and what the watch
          // tells keep the order they happen in
          watch = Zone.root.run(
            () => file.parent
                .watch()
                .where((e) => _names(e, name))
                .listen(onEvent, onError: onError),
          );
        } on FileSystemException {
          // no watch of the directory: the poll alone
        }
      }
      timer = startPeriodic(poll, (_) => lookNow());
      lookNow();
    },
    onCancel: () async {
      cancelled = true;
      timer?.cancel();
      await watch?.cancel();
      await looked.future;
      unawaited(out.close());
    },
  );
  return out.stream;
}

/// The most bytes one read of a look takes: what a file stream reads at a
/// time.
const int _readChunk = 64 * 1024;

/// Whether [e] is of the entry called [name]: made, written, removed, or
/// moved from or onto it.
bool _names(FileSystemEvent e, String name) =>
    _baseName(e.path) == name || _movedOnto(e, name);

/// The last segment of [path], the name of the entry.
String _baseName(String path) {
  final slash = path.lastIndexOf('/');
  final cut = Platform.isWindows ? max(slash, path.lastIndexOf(r'\')) : slash;
  return path.substring(cut + 1);
}

/// Whether [e] puts a file at [name]: made there, or moved onto it.
bool _replaces(FileSystemEvent e, String name) =>
    e is FileSystemCreateEvent || _movedOnto(e, name);

bool _movedOnto(FileSystemEvent e, String name) {
  if (e is! FileSystemMoveEvent) {
    return false;
  }
  final to = e.destination;
  return to != null && _baseName(to) == name;
}

/// Writes [text] to the file at [path] in place of what it held.
Future<void> writeFile(String path, String text) =>
    File(path).writeAsString(text);

/// The path of the file a frame of a stack trace whose URI is [uri] is
/// in: that of a `file:` URI, or of a `package:` URI as the program
/// resolves it; null for a URI of another scheme, and for a package the
/// program can't resolve, as an AOT build resolves none.
String? sourcePath(Uri uri) {
  final file = uri.isScheme('package')
      ? Isolate.resolvePackageUriSync(uri)
      : uri;
  return file != null && file.isScheme('file') ? file.toFilePath() : null;
}

/// The lines of the text file at [path]; null where there is none to
/// read: no file there, or one that is not UTF-8.
List<String>? readLines(String path) {
  try {
    return File(path).readAsLinesSync();
  } on FileSystemException {
    return null;
  }
}

/// What [error], from one of the above, says: the system's message for a
/// [FileSystemException].
String describeFileError(Object error) => error is FileSystemException
    ? error.osError?.message ?? error.message
    : '$error';

/// Starts [executable] with [arguments] apart from this process, which
/// waits for nothing of it: an editor with a window of its own.
Future<void> startApart(String executable, List<String> arguments) async {
  await Process.start(
    executable,
    arguments,
    mode: ProcessStartMode.detached,
  );
}

/// Runs [executable] with [arguments] on this process's terminal (its
/// stdin, stdout and stderr) until it ends; its exit code.
Future<int> runOnTerminal(String executable, List<String> arguments) async {
  final p = await Process.start(
    executable,
    arguments,
    mode: ProcessStartMode.inheritStdio,
  );
  return p.exitCode;
}

/// Whether stdin is a terminal.
bool get stdinIsTerminal => stdin.hasTerminal;

/// Stdout, or stderr with [error].
Stdout _stdio({required bool error}) => error ? stderr : stdout;

/// Whether stdout, or stderr with [error], is a terminal, as the core
/// tells it ([core.stdioIsTerminal]): a pseudo-terminal of no size is one,
/// `/dev/null` is not.
bool stdioIsTerminal({bool error = false}) =>
    core.stdioIsTerminal(error: error);

/// Whether stdout, or stderr with [error], takes ANSI escapes.
bool stdioSupportsAnsi({bool error = false}) =>
    _stdio(error: error).supportsAnsiEscapes;

/// How many columns wide the terminal stdout (stderr with [error]) is; 0
/// where it has no size.
int stdioColumns({bool error = false}) {
  try {
    return _stdio(error: error).terminalColumns;
  } on StdoutException {
    return 0;
  }
}

/// Stdout, or stderr with [error], as the sink text is written to.
StringSink stdioSink({bool error = false}) => _stdio(error: error);

/// Flushes stdout and stderr.
Future<void> flushStdio() async {
  await stdout.flush();
  await stderr.flush();
}

/// The lines read from stdin, as UTF-8, without their line breaks.
Stream<String> stdinLines() =>
    stdin.transform(utf8.decoder).transform(const LineSplitter());

/// Switches the echo of what is typed at stdin on or off.
set stdinEcho(bool on) => stdin.echoMode = on;

/// Calls [onInterrupt] on each SIGINT, which then does not end the
/// process, until the subscription is cancelled; null on Windows, which
/// has no SIGINT to watch.
StreamSubscription<void>? watchInterrupt(void Function() onInterrupt) =>
    Platform.isWindows
    ? null
    : ProcessSignal.sigint.watch().listen((_) => onInterrupt());

/// Interrupts the process as Ctrl+C at a cooked terminal does: SIGINT to
/// itself, which ends it unless it watches the signal; on Windows, its end
/// with 130.
void interruptProcess() {
  if (Platform.isWindows) {
    exit(130);
  }
  Process.killPid(pid, ProcessSignal.sigint);
}

/// The code the process ends with.
int get processExitCode => exitCode;

set processExitCode(int code) => exitCode = code;

/// The file at [path] as a [LogFileSource], read where it is asked to,
/// opened now: a [FileSystemException] where it cannot be. Reads answer at
/// once; [LogFileSource.close] closes the file.
///
/// The file is followed: every [poll], and at each event of the directory's
/// watch, a look at the path tells [LogFileSource.changes] when it grew,
/// was cut, or was replaced by another file (the handle is then of the new
/// one; on Windows there is none, see below). What is a start over is
/// decided by a [FollowMachine], as for [tailFile]. The poll is a periodic
/// timer of the zone the file is opened in, so a test's fake clock moves it.
///
/// Windows refuses a rename or a delete of a file open anywhere (Dart opens
/// files without sharing delete), which a log's rotation is: there the file
/// is open only for the moment of each read, never between, and a read finds
/// whatever file the name holds then (the look that tells of a replacement
/// starts the lines over from it).
LogFileSource openLogFile(
  String path, {
  Duration poll = const Duration(seconds: 1),
  Timer Function(Duration, void Function(Timer)) startPeriodic = Timer.periodic,
}) => _IoLogFileSource(path, File(path).openSync(), poll, startPeriodic);

final class _IoLogFileSource implements LogFileSource {
  _IoLogFileSource(
    this._path,
    RandomAccessFile first,
    Duration poll,
    Timer Function(Duration, void Function(Timer)) startPeriodic,
  ) : _machine = FollowMachine(
        tellsIdentity: knowsFileIdentity,
        eventsTell: !Platform.isMacOS,
      ) {
    final size = first.lengthSync();
    if (_holds) {
      _file = first;
    } else {
      first.closeSync();
    }
    _held = fileIdentity(_path);
    _machine.start(backlog: 0, size: size, identity: _held);
    if (FileSystemEntity.isWatchSupported) {
      try {
        final name = File(_path).uri.pathSegments.last;
        _watch = Zone.root.run(
          () => File(_path).parent
              .watch()
              .where((e) => _names(e, name))
              .listen(
                (e) {
                  _machine.nameEvent(puts: _replaces(e, name));
                  _look();
                },
                onError: (Object _) {
                  _machine.eventsLost();
                  _look();
                },
              ),
        );
      } on FileSystemException {
        // no watch of the directory: the poll alone
      }
    }
    _timer = startPeriodic(poll, (_) => _look());
  }

  final String _path;
  final FollowMachine _machine;
  // where the platform lets a file open be renamed or deleted: the handle,
  // held; elsewhere null, and a file is opened for each read
  static final bool _holds = !Platform.isWindows;
  RandomAccessFile? _file;
  // the identity of the file the handle is of
  Object? _held;
  // the name holds no file now
  var _missing = false;
  var _closed = false;
  Timer? _timer;
  StreamSubscription<FileSystemEvent>? _watch;
  final _changes = StreamController<LogFileChange>.broadcast(sync: true);

  @override
  Stream<LogFileChange> get changes => _changes.stream;

  @override
  int get length => _missing ? 0 : _read((file) => file.lengthSync()) ?? 0;

  // [use] on the handle held, or on one opened for it and closed after; null
  // where the file cannot be opened (gone)
  T? _read<T>(T Function(RandomAccessFile file) use) {
    final held = _file;
    if (held != null) {
      return use(held);
    }
    final RandomAccessFile file;
    try {
      file = File(_path).openSync();
    } on FileSystemException {
      return null;
    }
    try {
      return use(file);
    } finally {
      file.closeSync();
    }
  }

  // a look at the name: what it tells, told
  void _look() {
    if (_closed) {
      return;
    }
    final began = _machine.beginLook();
    int? size;
    try {
      size = File(_path).lengthSync();
    } on FileSystemException {
      size = null;
    }
    final identity = fileIdentity(_path);
    if (_machine.settled(size: size, identity: identity)) {
      return;
    }
    final plan = _machine.look(began, size: size, identity: identity);
    _missing = size == null;
    // the handle is of the file at the name: one put there is opened anew
    final other = identity != null && _held != null && identity != _held;
    if ((plan.reset || other) && size != null) {
      try {
        if (_holds) {
          final opened = File(_path).openSync();
          _file?.closeSync();
          _file = opened;
        }
        _held = identity;
      } on FileSystemException {
        // gone again: the next look finds it
      }
    }
    if (plan.reads) {
      _machine.told(plan.to - plan.from);
    }
    if (plan.reset) {
      _changes.add(LogFileChange.reset);
    } else if (plan.reads) {
      _changes.add(LogFileChange.grown);
    }
  }

  @override
  int? peekInto(Uint8List into, int offset) =>
      _read((file) {
        file.setPositionSync(offset);
        return file.readIntoSync(into);
      }) ??
      0;

  @override
  Future<int> fetchInto(Uint8List into, int offset) async =>
      peekInto(into, offset)!;

  @override
  void close() {
    _closed = true;
    _timer?.cancel();
    unawaited(_watch?.cancel());
    unawaited(_changes.close());
    _file?.closeSync();
  }
}
