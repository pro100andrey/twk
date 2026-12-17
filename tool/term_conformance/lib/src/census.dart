/// A census of the sequences twk_term's emulator does not know, taken from
/// real programs run in its pseudo-terminal: each program is started in a
/// `Pty` with an emulator attached, driven by scripted keys that wait for
/// what is on the screen (never for a clock), and its output bytes are kept
/// with the count of each unknown sequence, by [UnsupportedSequence.key].
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:twk_term/twk_term.dart';

/// One step of a program's script.
sealed class Step {
  const Step();
}

/// Waits until the emulator's screen text matches [pattern].
final class Expect extends Step {
  /// A wait for [pattern].
  Expect(String pattern, {this.within = const Duration(seconds: 15)})
    : pattern = RegExp(pattern, multiLine: true);

  /// What the screen must show.
  final RegExp pattern;

  /// The real-time bound of the wait: a hang is a failure, not a wait.
  final Duration within;
}

/// Writes [text] to the program, as its keyboard would.
final class Send extends Step {
  /// Keys as bytes of [text].
  const Send(this.text);

  /// What is written.
  final String text;
}

/// A program to run and the script that drives it.
final class Program {
  /// A program [name] run as [executable] with [arguments], in the scratch
  /// directory the recorder makes, its environment [env] over a clean one.
  const Program(
    this.name,
    this.executable,
    this.arguments,
    this.steps, {
    this.env = const {},
    this.width = 100,
    this.height = 30,
    this.keepBytes = true,
    this.setup,
    this.versionArgs = const ['--version'],
    this.note = '',
  });

  /// The key of the program in the corpus.
  final String name;

  /// The command, looked up on `PATH`.
  final String executable;

  /// Its arguments.
  final List<String> arguments;

  /// What is done once the program runs.
  final List<Step> steps;

  /// Variables over the clean environment (`HOME` and `TMPDIR` are the
  /// scratch directory's already; `{scratch}` in a value is its path).
  final Map<String, String> env;

  /// The terminal's size.
  final int width;

  /// The terminal's height.
  final int height;

  /// Whether the output bytes are kept as a fixture. False where they would
  /// carry the machine's own data (processes, users, host names).
  final bool keepBytes;

  /// Prepares the scratch directory, `HOME` of the run, with fixed content.
  final void Function(Directory scratch)? setup;

  /// The arguments that make [executable] print its version.
  final List<String> versionArgs;

  /// What the run is, for the report.
  final String note;
}

/// What a run recorded.
final class Recording {
  /// A recording of [program].
  Recording(this.program);

  /// The program that was run.
  final Program program;

  /// Every byte it wrote.
  final bytes = BytesBuilder(copy: false);

  /// Each unknown sequence's count by key.
  final counts = <String, int>{};

  /// The first sequence of each key, whole (with its parameters).
  final examples = <String, String>{};

  /// Everything the emulator answered, as the program read it.
  final replies = BytesBuilder(copy: false);

  /// The exit code, null where it was killed or unknown.
  int? exitCode;

  /// Whether a step failed or the run hit its bound, and why.
  String? failure;

  /// The version line the program printed.
  var version = '';

  /// How many steps ran.
  var stepsDone = 0;

  /// The screen at the end, for the log.
  var screen = '';

  void _count(UnsupportedSequence s) {
    counts[s.key] = (counts[s.key] ?? 0) + 1;
    examples.putIfAbsent(s.key, () => s.description);
  }
}

/// Counts of the unknown sequences in [bytes], fed to a fresh emulator the
/// size of the run's terminal: what a replay of a fixture gives, which a
/// recording's own counts must equal (the program's answers are not part of
/// it: the emulator is not answered back, so queries go unanswered as in a
/// fixture's first feed).
Map<String, int> countUnknown(
  List<int> bytes, {
  int width = 100,
  int height = 30,
}) {
  final counts = <String, int>{};
  TerminalEmulator(
    width: width,
    height: height,
    onUnsupported: (s) => counts[s.key] = (counts[s.key] ?? 0) + 1,
  ).feed(Uint8List.fromList(bytes));
  return counts;
}

/// Runs [program] under a hard bound of [bound] and records it.
///
/// The child is started in a `Pty` and killed through it only, by the pid
/// it holds; it gets a scratch `HOME` made fresh in [scratchRoot].
Future<Recording> record(
  Program program, {
  required Directory scratchRoot,
  Duration bound = const Duration(seconds: 60),
}) async {
  final rec = Recording(program);
  final scratch = scratchRoot.createTempSync('${program.name}-');
  program.setup?.call(scratch);
  rec.version = _version(program, scratch);
  final env = <String, String>{
    'HOME': scratch.path,
    'TMPDIR': scratch.path,
    'XDG_CONFIG_HOME': '${scratch.path}/.config',
    'XDG_CACHE_HOME': '${scratch.path}/.cache',
    'XDG_DATA_HOME': '${scratch.path}/.local/share',
    'XDG_STATE_HOME': '${scratch.path}/.local/state',
    'PATH': Platform.environment['PATH'] ?? '/usr/bin:/bin',
    'LANG': 'C.UTF-8',
    'LC_ALL': 'C.UTF-8',
    'USER': 'census',
    'LOGNAME': 'census',
    for (final MapEntry(:key, :value) in program.env.entries)
      key: value.replaceAll('{scratch}', scratch.path),
  };
  final Pty pty;
  try {
    pty = Pty.start(
      program.executable,
      program.arguments,
      width: program.width,
      height: program.height,
      workingDirectory: scratch.path,
      environment: env,
      includeParentEnvironment: false,
    );
  } on ProcessException catch (e) {
    rec.failure = 'could not start: ${e.message}';
    return rec;
  }
  final term = TerminalEmulator(
    width: program.width,
    height: program.height,
    onOutput: (b) {
      rec.replies.add(b);
      pty.write(b);
    },
    onUnsupported: rec._count,
  );
  final changed = StreamController<void>.broadcast(sync: true);
  final ended = Completer<void>();
  final sub = pty.output.listen(
    (b) {
      rec.bytes.add(b);
      term.feed(b);
      changed.add(null);
    },
    onDone: ended.complete,
  );
  Future<bool> expect(Expect e) async {
    final done = Completer<bool>();
    void check() {
      if (!done.isCompleted && e.pattern.hasMatch(term.text)) {
        done.complete(true);
      }
    }

    final w = changed.stream.listen((_) => check());
    check();
    final t = Timer(e.within, () {
      if (!done.isCompleted) {
        done.complete(false);
      }
    });
    final ok = await Future.any([done.future, ended.future.then((_) => false)]);
    t.cancel();
    await w.cancel();
    return ok;
  }

  final hard = Timer(bound, () {
    rec.failure ??= 'hard bound of ${bound.inSeconds} s';
    pty.kill(ProcessSignal.sigkill);
  });
  for (final step in program.steps) {
    if (rec.failure != null) {
      break;
    }
    switch (step) {
      case Send(:final text):
        pty.write(utf8.encode(text));
      case Expect():
        if (!await expect(step)) {
          rec.failure =
              'never saw /${step.pattern.pattern}/ (step '
              '${rec.stepsDone + 1})';
        }
    }
    rec.stepsDone++;
  }
  rec.screen = term.text;
  // the program ends by its own script; one that does not is ended through
  // the pty, by the pid it holds, TERM first and KILL after
  final exit = pty.exitCode;
  var code = await Future.any([
    exit,
    Future<int?>.delayed(const Duration(seconds: 5), () => -999),
  ]);
  if (code == -999) {
    rec.failure ??= 'still running after its script';
    pty.kill();
    code = await Future.any([
      exit,
      Future<int?>.delayed(const Duration(seconds: 3), () => -999),
    ]);
    if (code == -999) {
      pty.kill(ProcessSignal.sigkill);
      code = await exit;
    }
  }
  rec.exitCode = code;
  hard.cancel();
  await Future.any([
    ended.future,
    Future<void>.delayed(const Duration(seconds: 2)),
  ]);
  await sub.cancel();
  await changed.close();
  pty.close();
  try {
    scratch.deleteSync(recursive: true);
  } on FileSystemException {
    // a program's own leftovers: the scratch directory is under TMPDIR's
  }
  return rec;
}

String _version(Program p, Directory scratch) {
  try {
    final r = Process.runSync(
      p.executable,
      p.versionArgs,
      environment: {
        'HOME': scratch.path,
        'PATH': Platform.environment['PATH']!,
      },
      includeParentEnvironment: false,
    );
    final out = '${r.stdout}${r.stderr}'.trim();
    final line = out.isEmpty ? '' : out.split('\n').first.trim();
    return line.replaceAll(RegExp(r'\x1b\[[0-9;]*m'), '');
  } on ProcessException {
    return '';
  }
}

/// A query a program sends and the shape of the answer it waits for.
final class QueryKind {
  const QueryKind(this.name, this.query, this.reply);

  /// What it is called.
  final String name;

  /// The program's sequence, as a regular expression over its bytes read as
  /// Latin-1.
  final String query;

  /// The terminal's answer, the same way.
  final String reply;
}

/// The queries a census counts, each against its answers.
const queryKinds = [
  QueryKind('DA1 (CSI c)', r'\x1b\[0?c', r'\x1b\[\?\d+(;\d+)*c'),
  QueryKind('DA2 (CSI > c)', r'\x1b\[>0?c', r'\x1b\[>\d+;\d+;\d+c'),
  QueryKind('DA3 (CSI = c)', r'\x1b\[=0?c', r'\x1bP!\|'),
  QueryKind('DSR 5', r'\x1b\[5n', r'\x1b\[0n'),
  QueryKind('CPR (CSI 6 n)', r'\x1b\[\??6n', r'\x1b\[\??\d+;\d+R'),
  QueryKind('DECRQM', r'\x1b\[\??\d+\$p', r'\x1b\[\??\d+;\d\$y'),
  QueryKind('DECRQSS', r'\x1bP\$q[^\x1b]*\x1b\\', r'\x1bP[01]\$r'),
  QueryKind('XTGETTCAP', r'\x1bP\+q[^\x1b]*\x1b\\', r'\x1bP[01]\+r'),
  QueryKind('XTVERSION', r'\x1b\[>0?q', r'\x1bP>\|'),
  QueryKind('window pixels (CSI 14 t)', r'\x1b\[14t', r'\x1b\[4;\d+;\d+t'),
  QueryKind('cell pixels (CSI 16 t)', r'\x1b\[16t', r'\x1b\[6;\d+;\d+t'),
  QueryKind('text size (CSI 18 t)', r'\x1b\[18t', r'\x1b\[8;\d+;\d+t'),
  QueryKind('title (CSI 21 t)', r'\x1b\[21t', r'\x1b\]l'),
  QueryKind(
    'OSC color query',
    r'\x1b\](4;\d+|1[0-9]);\?(\x07|\x1b\\)',
    r'\x1b\]\d+(;\d+)?;rgb:',
  ),
  QueryKind('kitty keyboard (CSI ? u)', r'\x1b\[\?u', r'\x1b\[\?\d+u'),
  QueryKind('color scheme (CSI ? 996 n)', r'\x1b\[\?996n', r'\x1b\[\?997;'),
  QueryKind(
    'kitty graphics (APC G a=q)',
    r'\x1b_G[^\x1b]*a=q[^\x1b]*\x1b\\',
    r'\x1b_G',
  ),
  QueryKind(
    'sixel registers (CSI ? S)',
    r'\x1b\[\?\d+;\d+(;\d+)?S',
    r'\x1b\[\?\d+;\d+;',
  ),
];

/// Queries sent and answers given, by [QueryKind.name], for a program's
/// [sent] bytes and the emulator's [answered] ones.
Map<String, List<int>> countQueries(List<int> sent, List<int> answered) {
  final out = latin1.decode(sent);
  final back = latin1.decode(answered);
  return {
    for (final q in queryKinds)
      if (RegExp(q.query).allMatches(out).length case final n when n > 0)
        q.name: [n, RegExp(q.reply).allMatches(back).length],
  };
}
