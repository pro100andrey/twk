// Frame benchmark of the core: the time and the bytes of one frame for the
// updates of an agent-chat screen and of a word-wrapped paragraph, plus
// decoding a burst of input.
//
//   dart run tool/bench.dart --baseline=HEAD   # the working tree against HEAD
//   dart run tool/bench.dart                   # the working tree alone
//
// Options: --size=COLSxROWS (200x60), --rounds=N (5), --only=NAME[,NAME]
// (scenario names as in the report). --measure times in this process only
// and prints tab-separated lines (what the compiled executables do).
//
// Scenarios of the branch's text work: `ellipsis-dots` (the cut with the
// ASCII ellipsis "...", `Glyphs.ascii`'s) and, on a terminal whose
// ambiguous characters take two cells (`FrameScenario.ambiguousWidth`, the
// rig's canvas and the checking emulator both), `wrap-ambig` and
// `ellip-ambig`. A scenario that needs an API an older `--baseline`'s core
// lacks (`ellipsis-dots`: `RenderParagraph.ellipsis`) is left out of the
// baseline's build, by the stand-in of
// `tool/frame_scenarios/lib/src/branch_api.dart` copied over it when the
// build without it fails, and is reported as "not in the baseline".
//
// Scenarios of the long texts, where the paragraph's layout does the most
// work and the frame little (a new paragraph each frame has only the frame
// number in front of it changed, so the presenter writes a few bytes):
//   layout-40k, layout-160k  a new RenderParagraph of 40k / 160k characters
//                            of word-wrapped Latin text (a line break after
//                            every tenth sentence), laid out for the first
//                            time: a document opened, a log loaded
//   rewrap                   the 40k paragraph laid out again at 120 and at
//                            200 columns in turn (a resize); the whole
//                            screen changes
//   long-line-cut            a new line of 20k characters, TextWrap.none,
//                            one line, cut off with "…" at 200 columns
//   mixed-visual             a new paragraph of 10k characters of CJK,
//                            Hebrew, Arabic, emoji with ZWJ, flags,
//                            combining marks and Latin, in visual order
//   type-40k                 a character typed into the 40k paragraph 200
//                            characters in and taken back, in turn: an edit
//                            that moves what follows it
//   log-visual               a new log of 200 lines, a message in Hebrew in
//                            every 20th, in visual order: many paragraphs,
//                            a few of them with right-to-left text
// They use only what the baseline's core has (RenderParagraph and its wrap,
// overflow and maxLines), so every baseline has their numbers.
//
// Scenarios of Hawk TUI's dashboard (a third party's benchmark of twk
// against Rust frameworks, rtwk-hawk-benchmark, 2026-11), of the render
// objects twk's widgets make for it: a Header, a List of 40 rows in boxes,
// a word-wrapped Body, a progress bar, in bordered and titled panels:
//   dash       the 40 rows' text changed, the selection moved, the bar
//              grown, as the benchmark's every frame
//   dash-rows  the rows' text alone
//   dash-one   the bar alone
//   dash-bd    dash with the List and the Body in repaint boundaries
//
// Scenarios of an image of 12 frames of 40 x 12 cells beside a spinner,
// built of the core's TerminalImages (the decoders of twk_rich left out;
// what a frame costs the core and the terminal):
//   img-kitty-anim    on a terminal that plays kitty's animations
//                     (TerminalCaps.kittyAnimation): the frames sent before,
//                     a frame the image's bookkeeping and the spinner
//   img-kitty         on kitty's protocol without it (Konsole, Ghostty), as
//                     an Image draws it: each frame's image sent once and
//                     kept (ImageKeep), then placed again
//   img-sixel         the next frame in sixel, of no runs to compress
//   img-blocks        the next frame in half blocks: 480 cells recolored
// The emulator checks them as the others (images over reserved cells).
// img-kitty-anim needs ImageAnimation: a baseline from before it has
// no number for it.
//
// Before a scenario is timed it runs for 64 frames into the test emulator
// (package:twk_test/vt.dart): a screen that differs from what was painted, or
// output the emulator rejects, stops the benchmark, so a broken scenario
// can't report a fast number. Bytes per frame are the mean over those
// frames: exact, the same on every machine. Times are the median of batches
// of frames, AOT-compiled.
//
// The benchmark compiles itself (`dart compile exe`) and runs the executable
// once per round. With --baseline it also compiles itself against REF,
// checked out in a temporary git worktree, and runs the two executables
// alternately, so load that drifts during the run affects both alike. REF
// is a commit of this repository, whose history starts with the core at
// packages/twk_core in a pub workspace with the scenarios' package; what
// else of this file or the scenarios uses what REF's core lacks makes the
// build against REF fail, said as such.
//
// Instructions: next to the time the report gives the user-space
// instructions one frame takes (`instructions:u`), counted by
// `perf_event_open` (tool/bench_perf.dart) on the measuring thread over a
// fixed number of frames after a fixed warm-up, so two runs of one build agree
// to a few parts in a hundred thousand wherever the code sits and whatever
// else the machine does. The gate fails on more than 2 % more of them. Beside
// them the report gives the cycles:u and the L1i and L1d misses per frame,
// and, per scenario, which criterion decided it (tool/bench_judge.dart): a
// time loss of more than 5 % over instructions within 1 % of the baseline's
// is `layout` (the code's placement) and not failed, unless the extra L1d
// misses a frame (at 20 cycles each) explain a quarter of the cycles lost:
// that is the data's, and `time`. Where
// the counter is refused (`perf_event_paranoid`, a container, a virtual
// machine, macOS, Windows) the report says so and has the times only.
//
// On a busy machine timings are noise: pin the run to one core
// (`taskset -c 23 dart run tool/bench.dart ...`; the executables inherit
// it) and keep that core's SMT sibling idle. The report gives the load
// average and how busy the sibling was.
import 'dart:io';
import 'dart:typed_data';

import 'package:twk_core/twk_core.dart';

import 'package:twk_frame_scenarios/frame_scenarios.dart';
import 'package:twk_test/vt.dart';

import 'bench_judge.dart';
import 'bench_perf.dart';

const _usage =
    'usage: dart run tool/bench.dart [--baseline=REF] [--size=COLSxROWS] '
    '[--rounds=N] [--only=NAME,...] [--measure]';

/// Frames run into the emulator before a scenario is timed.
const _verifyFrames = 64;

// timing: the median of [_samples] batches of about [_batchMicros] each,
// after [_warmupMicros] of frames that aren't counted
const _warmupMicros = 100000;
const _batchMicros = 20000;
const _samples = 15;

/// A busy SMT sibling above this share of a round is reported.
const _siblingBusyLimit = 0.05;

// what the frames return, kept so the work can't be optimised away
var _sink = 0;

Future<void> main(List<String> args) async {
  final _Options opts;
  try {
    opts = _Options.parse(args);
  } on FormatException catch (e) {
    stderr
      ..writeln(e.message)
      ..writeln(_usage);
    exitCode = 64;
    return;
  }
  // a compiled executable measures; `dart run` (the script is the source)
  // compiles and orchestrates
  if (opts.measure || !Platform.script.path.endsWith('.dart')) {
    exitCode = _measure(opts);
  } else {
    exitCode = await _run(opts);
  }
}

// --------------------------------------------------------------- measure --

/// Times the scenarios in this process and prints one line per scenario:
/// seven tab-separated columns: name, µs per frame, bytes written by the
/// [_verifyFrames] checked frames (-1 when it doesn't write), then
/// instructions:u, cycles:u, L1i misses and L1d misses per frame (`-` when
/// not counted, the first line then saying why for the instructions).
int _measure(_Options opts) {
  String? why;
  final counters = _Counters.open((w) => why = w);
  if (counters == null) {
    stdout.writeln('$unavailablePrefix${why ?? 'unknown'}');
  }
  for (final s in frameScenarios) {
    if (opts.only != null && !opts.only!.contains(s.name)) {
      continue;
    }
    final int bytes;
    try {
      bytes = _verify(s, opts.width, opts.height);
    } on ScenarioBroken catch (e) {
      stderr.writeln('${s.name}: ${e.message}');
      return 1;
    }
    final us = _time(s.start(s.rig(opts.width, opts.height)));
    final c = counters?.count(s, opts.width, opts.height);
    String col(int? n) => n == null ? '-' : '$n';
    stdout.writeln(
      '${s.name}\t$us\t$bytes\t${col(c?.instructions)}'
      '\t${col(c?.cycles)}\t${col(c?.l1iMisses)}\t${col(c?.l1dMisses)}',
    );
  }
  counters?.close();
  if (_sink + scenarioSink == 42) {
    stdout.writeln();
  }
  return 0;
}

/// The four counters a scenario is measured with, running together: the
/// instructions, and where the CPU has them the cycles, the L1i and the L1d
/// read misses.
final class _Counters {
  _Counters._(this._instructions, this._cycles, this._l1i, this._l1d);

  /// Opens them, or returns null and says why in [why] when the instructions
  /// are not there; the others are null when the CPU lacks them.
  static _Counters? open(void Function(String why) why) {
    final instructions = PerfCounter.open(why);
    if (instructions == null) {
      return null;
    }
    PerfCounter? extra(PerfEvent e) => PerfCounter.open((_) {}, event: e);
    return _Counters._(
      instructions,
      extra(PerfEvent.cycles),
      extra(PerfEvent.l1iMisses),
      extra(PerfEvent.l1dMisses),
    );
  }

  final PerfCounter _instructions;
  final PerfCounter? _cycles;
  final PerfCounter? _l1i;
  final PerfCounter? _l1d;

  void close() {
    _instructions.close();
    _cycles?.close();
    _l1i?.close();
    _l1d?.close();
  }

  /// Instructions:u, cycles:u, L1i and L1d misses per frame of [s]: a new
  /// rig, [instructionWarmupFrames] frames uncounted, then
  /// [instructionFrames] counted. Each is null where the kernel gave its
  /// counter only part of the time, or the CPU has none.
  ({int? instructions, int? cycles, int? l1iMisses, int? l1dMisses}) count(
    FrameScenario s,
    int w,
    int h,
  ) {
    final frame = s.start(s.rig(w, h));
    var i = 1;
    for (; i <= instructionWarmupFrames; i++) {
      _sink += frame(i);
    }
    _l1d?.start();
    _l1i?.start();
    _cycles?.start();
    _instructions.start();
    for (final end = i + instructionFrames; i < end; i++) {
      _sink += frame(i);
    }
    final n = _instructions.stop();
    final c = _cycles?.stop();
    final m = _l1i?.stop();
    final d = _l1d?.stop();
    int? perFrame(int? total) =>
        total == null ? null : (total / instructionFrames).round();
    return (
      instructions: perFrame(n),
      cycles: perFrame(c),
      l1iMisses: perFrame(m),
      l1dMisses: perFrame(d),
    );
  }
}

/// Runs [s] for [_verifyFrames] frames into the emulator and returns the
/// bytes they wrote; throws [ScenarioBroken] when the screen isn't what was
/// painted or the emulator rejected the output.
int _verify(FrameScenario s, int w, int h) {
  final rig = s.rig(w, h);
  final frame = s.start(rig);
  if (!s.write) {
    for (var i = 1; i <= _verifyFrames; i++) {
      frame(i);
    }
    return -1;
  }
  // not strict: every complaint is collected and reported, not just the
  // first
  final vt = Vt(
    w,
    h,
    strict: false,
    segmenter: TextSegmenter(ambiguousWidth: s.ambiguousWidth),
    konsoleImages: s.caps.konsoleImages,
  )..feed(rig.presenter.out.view);
  var bytes = 0;
  for (var i = 1; i <= _verifyFrames; i++) {
    bytes += frame(i);
    vt.feed(rig.presenter.out.view);
  }
  final problems = [
    ...vt.errors.take(5),
    ..._mismatches(rig, vt),
    if (vt.printWraps > 0) '${vt.printWraps} wraps caused by printing',
    if (vt.syncDepth != 0) 'DEC 2026 left open (depth ${vt.syncDepth})',
  ];
  if (problems.isNotEmpty) {
    throw ScenarioBroken(
      'the emulator disagrees with the frames:\n  ${problems.join('\n  ')}',
    );
  }
  return bytes;
}

/// Where the emulator's screen differs from what [rig]'s surface holds,
/// the first [limit]: a cell's glyph or its half of a wide one, its
/// colors (a blank's foreground only where a line on it shows it), its
/// attributes, its underline's color and its link.
List<String> _mismatches(FrameRig rig, Vt vt, {int limit = 5}) {
  final out = <String>[];
  final surface = rig.surface;
  for (var y = 0; y < surface.height; y++) {
    for (var x = 0; x < surface.width; x++) {
      final i = y * surface.width + x;
      final c = cellGlyphAt(surface, i);
      if ((c & kSkip) != 0) {
        continue;
      }
      final why = _differs(rig, c, cellRawStyleAt(surface, i), vt.cell(x, y));
      if (why != null) {
        out.add('($x,$y) $why');
        if (out.length >= limit) {
          return out;
        }
      }
    }
  }
  return out;
}

/// How [v] differs from the cell [c] of style [s]; null where it does not.
String? _differs(FrameRig rig, int c, int s, VtCell v) {
  if ((c & kCont) != 0) {
    return v.role == -1
        ? null
        : 'want trailing half, got "${v.text}" role ${v.role}';
  }
  final wantRole = (c & kWide) != 0 ? 2 : 0;
  final text = rig.glyphs.stringOf(c);
  if (v.role != wantRole || v.text != text) {
    return 'want "$text"/$wantRole got "${v.text}"/${v.role}';
  }
  final styles = rig.styles;
  final (:fg, :bg, :attrs, underline: ul, :link) = cellStyleOf(styles, s);
  if (bg != v.bg) {
    return 'bg want ${bg.toRadixString(16)} got ${v.bg.toRadixString(16)}';
  }
  const visible =
      Attr.underlineMask | Attr.strike | Attr.overline | Attr.reverse;
  if (text == ' ' && (attrs & Attr.reverse) == 0) {
    if ((attrs & visible) != (v.attrs & visible)) {
      return 'attrs(blank) want $attrs got ${v.attrs}';
    }
    // lines on a space are drawn in the foreground color (an underline
    // unless it has its own color)
    final linesUseFg =
        (attrs & (Attr.strike | Attr.overline)) != 0 ||
        ((attrs & Attr.underlineMask) != 0 && ul == 0);
    if (linesUseFg && fg != v.fg) {
      return 'fg(blank) want ${fg.toRadixString(16)} '
          'got ${v.fg.toRadixString(16)}';
    }
  } else {
    if (fg != v.fg) {
      return 'fg want ${fg.toRadixString(16)} got ${v.fg.toRadixString(16)}';
    }
    if (attrs != v.attrs) {
      return 'attrs want $attrs got ${v.attrs}';
    }
  }
  if ((attrs & Attr.underlineMask) != 0 && ul != v.ul) {
    return 'ul color';
  }
  return link != v.link ? 'link want $link got ${v.link}' : null;
}

/// Median µs per frame of [frame].
double _time(int Function(int i) frame) {
  final sw = Stopwatch()..start();
  var i = 1;
  while (sw.elapsedMicroseconds < _warmupMicros) {
    _sink += frame(i++);
  }
  final perBatch = (i * _batchMicros ~/ sw.elapsedMicroseconds).clamp(
    1,
    1 << 30,
  );
  final samples = Float64List(_samples);
  for (var k = 0; k < _samples; k++) {
    sw.reset();
    for (var n = 0; n < perBatch; n++) {
      _sink += frame(i++);
    }
    samples[k] = sw.elapsedMicroseconds / perBatch;
  }
  samples.sort();
  return samples[_samples ~/ 2];
}

// ------------------------------------------------------------------- run --

/// One compiled build of the benchmark and what its rounds measured.
final class _Build {
  _Build(this.label, this.exe);
  final String label;
  final String exe;
  final us = <String, List<double>>{};
  final bytes = <String, int>{};

  /// Instructions:u per frame, a count per round.
  final instructions = <String, List<int>>{};

  /// Cycles:u, L1i and L1d misses per frame, a count per round, where counted.
  final cycles = <String, List<int>>{};
  final l1iMisses = <String, List<int>>{};
  final l1dMisses = <String, List<int>>{};

  /// Why the executable did not count them, where it did not.
  String? unavailable;
}

/// Compiles the benchmark (and the baseline), runs the rounds and prints
/// the report.
Future<int> _run(_Options opts) async {
  final top = await Process.run('git', ['rev-parse', '--show-toplevel']);
  if (top.exitCode != 0) {
    stderr.writeln('bench: run it inside the twk repository');
    return 1;
  }
  final root = (top.stdout as String).trim();
  final tmp = await Directory.systemTemp.createTemp('twk_bench_');
  final base = '${tmp.path}/base';
  var worktree = false;
  try {
    final builds = <_Build>[];
    final baseline = opts.baseline;
    if (baseline != null) {
      final sha = await Process.run('git', [
        'rev-parse',
        '--verify',
        '--quiet',
        '--short',
        '$baseline^{commit}',
      ], workingDirectory: root);
      if (sha.exitCode != 0) {
        stderr.writeln('bench: no commit $baseline');
        return 1;
      }
      await _forgetStaleBases(root);
      final add = await Process.run('git', [
        'worktree',
        'add',
        '--detach',
        base,
        baseline,
      ], workingDirectory: root);
      if (add.exitCode != 0) {
        stderr.write(add.stderr);
        return 1;
      }
      worktree = true;
      // the same scenarios on both sides: this file and the scenarios'
      // package, against REF's core
      for (final file in [
        'tool/bench.dart',
        'tool/bench_perf.dart',
        'tool/bench_judge.dart',
        'tool/frame_scenarios/pubspec.yaml',
        'tool/frame_scenarios/lib/frame_scenarios.dart',
      ]) {
        await File('$base/$file').parent.create(recursive: true);
        await File('$root/$file').copy('$base/$file');
      }
      final api = '$root/tool/frame_scenarios/lib/src';
      final apiAt = '$base/tool/frame_scenarios/lib/src';
      await Directory(apiAt).create(recursive: true);
      await File('$api/branch_api.dart').copy('$apiAt/branch_api.dart');
      if (!await pubGetBaseline(base)) {
        return 1;
      }
      var exe = await _compile(base, '${tmp.path}/before', quiet: true);
      if (exe == null) {
        // the core of REF may lack what some scenarios use: they drop out
        // of its build
        await File(
          '$api/branch_api_baseline.dart',
        ).copy('$apiAt/branch_api.dart');
        exe = await _compile(base, '${tmp.path}/before');
      }
      if (exe == null) {
        stderr.writeln(
          'bench: this tool/bench.dart does not compile against '
          '$baseline: the core API it uses changed since',
        );
        return 1;
      }
      builds.add(_Build('$baseline (${(sha.stdout as String).trim()})', exe));
    }
    final exe = await _compile(root, '${tmp.path}/after');
    if (exe == null) {
      return 1;
    }
    builds.add(_Build('working tree', exe));

    final noise = _Noise();
    // a progress line, overwritten, where stderr is a terminal
    final progress = stderr.hasTerminal;
    for (var r = 0; r < opts.rounds; r++) {
      // alternate the order, so neither build always runs second
      final order = r.isEven ? builds : builds.reversed;
      for (final b in order) {
        if (progress) {
          stderr.write('\x1b[2K\rround ${r + 1}/${opts.rounds} · ${b.label}');
        }
        final before = noise.sample();
        final res = await Process.run(b.exe, opts.childArgs);
        noise.account(before, noise.sample());
        if (res.exitCode != 0) {
          if (progress) {
            stderr.writeln();
          }
          stderr
            ..writeln('bench: ${b.label} failed')
            ..write(res.stderr);
          return 1;
        }
        final m = parseMeasured(res.stdout as String);
        b.unavailable = m.unavailable ?? b.unavailable;
        for (final r in m.scenarios) {
          (b.us[r.name] ??= []).add(r.us);
          b.bytes[r.name] = r.bytes;
          final n = r.instructions;
          if (n != null) {
            (b.instructions[r.name] ??= []).add(n);
          }
          final cy = r.cycles;
          if (cy != null) {
            (b.cycles[r.name] ??= []).add(cy);
          }
          final l1 = r.l1iMisses;
          if (l1 != null) {
            (b.l1iMisses[r.name] ??= []).add(l1);
          }
          final l1d = r.l1dMisses;
          if (l1d != null) {
            (b.l1dMisses[r.name] ??= []).add(l1d);
          }
        }
      }
    }
    if (progress) {
      stderr.write('\x1b[2K\r');
    }
    _report(opts, builds, noise);
    return 0;
  } finally {
    if (worktree) {
      await Process.run('git', [
        'worktree',
        'remove',
        '--force',
        base,
      ], workingDirectory: root);
    }
    await tmp.delete(recursive: true);
  }
}

/// Unregisters the worktrees of baselines that runs killed before their
/// clean-up left in [root]'s git: those in a `twk_bench_` directory of the
/// system's temporary one that is gone. No other worktree is touched, as
/// `git worktree prune` would every one whose directory is missing.
Future<void> _forgetStaleBases(String root) async {
  final list = await Process.run('git', [
    'worktree',
    'list',
    '--porcelain',
  ], workingDirectory: root);
  if (list.exitCode != 0) {
    return;
  }
  final ours = '${Directory.systemTemp.path}/twk_bench_';
  for (final line in (list.stdout as String).split('\n')) {
    if (!line.startsWith('worktree ')) {
      continue;
    }
    final path = line.substring('worktree '.length);
    if (path.startsWith(ours) && !Directory(path).existsSync()) {
      await Process.run('git', [
        'worktree',
        'remove',
        '--force',
        path,
      ], workingDirectory: root);
    }
  }
}

/// Compiles `tool/bench.dart` of the checkout at [dir] to [out]; returns
/// [out], or null (after printing why) when it doesn't compile.
Future<String?> _compile(String dir, String out, {bool quiet = false}) async {
  final res = await Process.run(Platform.resolvedExecutable, [
    'compile',
    'exe',
    'tool/bench.dart',
    '-o',
    out,
  ], workingDirectory: dir);
  if (res.exitCode != 0) {
    if (!quiet) {
      stderr
        ..write(res.stdout)
        ..write(res.stderr);
    }
    return null;
  }
  return out;
}

double _median(List<double> xs) => (List.of(xs)..sort())[xs.length ~/ 2];

/// The spread of [xs] around its median, as a percentage.
String _spread(List<double> xs) {
  final s = List.of(xs)..sort();
  final m = s[s.length ~/ 2];
  return m == 0 ? '' : '±${((s.last - s.first) / m * 50).round()}%';
}

double _medianInt(List<int> xs) => _median([for (final x in xs) x.toDouble()]);

/// The spread of the counts [xs] as a percentage, two decimals: they
/// agree to hundredths where the times do to whole percents.
String _spreadInstr(List<int> xs) {
  final s = List.of(xs)..sort();
  final m = s[s.length ~/ 2];
  return m == 0 ? '' : '±${((s.last - s.first) / m * 50).toStringAsFixed(2)}%';
}

String _instr(List<int>? xs) =>
    xs == null || xs.isEmpty ? '-' : _medianInt(xs).round().toString();

/// The ratio of the medians of [after] to [before], null where either is
/// missing or the baseline's is zero.
double? _ratioOf(List<int>? before, List<int>? after) {
  if (before == null || after == null || before.isEmpty || after.isEmpty) {
    return null;
  }
  final b = _medianInt(before);
  return b == 0 ? null : _medianInt(after) / b;
}

String _num(double us) => us < 10
    ? us.toStringAsFixed(2)
    : (us < 100 ? us.toStringAsFixed(1) : us.toStringAsFixed(0));

String _bytes(int total) =>
    total < 0 ? '-' : (total / _verifyFrames).toStringAsFixed(1);

void _report(_Options opts, List<_Build> builds, _Noise noise) {
  final dart = Platform.version.split(' ').first;
  stdout
    ..writeln(
      'twk_core frame benchmark · ${opts.width}x${opts.height} · AOT · '
      '${opts.rounds} rounds · Dart $dart',
    )
    ..writeln(noise.describe());
  if (builds.length == 2) {
    stdout.writeln('before: ${builds[0].label} · after: ${builds[1].label}');
  }
  stdout.writeln();
  final names = [
    for (final s in frameScenarios)
      if (builds.last.us.containsKey(s.name)) s.name,
  ];
  final slower = <String>[];
  final layout = <String>[];
  final moreBytes = <String>[];
  final moreInstructions = <String>[];
  var counted = 0;
  if (builds.length == 1) {
    final b = builds.single;
    stdout.writeln(
      '${'scenario'.padRight(14)}${'µs/frame'.padLeft(10)}'
      '${''.padLeft(6)}${'instr:u/frame'.padLeft(15)}${''.padLeft(8)}'
      '${'B/frame'.padLeft(10)}',
    );
    for (final n in names) {
      final i = b.instructions[n];
      stdout.writeln(
        '${n.padRight(14)}${_num(_median(b.us[n]!)).padLeft(10)}'
        '${_spread(b.us[n]!).padLeft(6)}${_instr(i).padLeft(15)}'
        '${(i == null || i.isEmpty ? '' : _spreadInstr(i)).padLeft(8)}'
        '${_bytes(b.bytes[n]!).padLeft(10)}',
      );
    }
  } else {
    final [before, after] = builds;
    stdout.writeln(
      '${'scenario'.padRight(14)}${'before µs'.padLeft(10)}${''.padLeft(6)}'
      '${'after µs'.padLeft(10)}${''.padLeft(6)}${'ratio'.padLeft(8)}'
      '${'before instr'.padLeft(14)}${'after instr'.padLeft(14)}'
      '${'ratio'.padLeft(8)}${'cycles'.padLeft(8)}${'L1i miss'.padLeft(9)}'
      '${'L1d miss'.padLeft(9)}'
      '${'before B'.padLeft(10)}${'after B'.padLeft(10)}  decided by',
    );
    final missing = <String>[];
    for (final n in names) {
      if (!before.us.containsKey(n)) {
        missing.add(n);
        stdout.writeln(
          '${n.padRight(14)}${'not in the baseline'.padLeft(16)}'
          '${_num(_median(after.us[n]!)).padLeft(12)}'
          '${_spread(after.us[n]!).padLeft(6)}'
          '${''.padLeft(8)}${''.padLeft(10)}'
          '${_instr(after.instructions[n]).padLeft(14)}'
          '${''.padLeft(8 + 8 + 9 + 9)}'
          '${_bytes(after.bytes[n]!).padLeft(10)}',
        );
        continue;
      }
      final a = _median(after.us[n]!);
      final b = _median(before.us[n]!);
      final ratio = a / b;
      final moreB = after.bytes[n]! > before.bytes[n]!;
      final bi = before.instructions[n];
      final ai = after.instructions[n];
      double? iRatio;
      if (bi != null && ai != null) {
        final mb = _medianInt(bi).round();
        final ma = _medianInt(ai).round();
        if (mb > 0) {
          counted++;
          iRatio = ma / mb;
        }
      }
      final cRatio = _ratioOf(before.cycles[n], after.cycles[n]);
      final lRatio = _ratioOf(before.l1iMisses[n], after.l1iMisses[n]);
      final dRatio = _ratioOf(before.l1dMisses[n], after.l1dMisses[n]);
      final cb = before.cycles[n];
      final ca = after.cycles[n];
      final cAdded = cb == null || ca == null || cb.isEmpty || ca.isEmpty
          ? null
          : _medianInt(ca).round() - _medianInt(cb).round();
      final dBefore = before.l1dMisses[n];
      final dAfter = after.l1dMisses[n];
      final dAdded =
          dBefore == null || dAfter == null || dBefore.isEmpty || dAfter.isEmpty
          ? null
          : _medianInt(dAfter).round() - _medianInt(dBefore).round();
      final v = judgeScenario(
        time: ratio,
        instructions: iRatio,
        moreBytes: moreB,
        timesCount: noise.timesCount,
        dataMissesAdded: dAdded,
        cyclesAdded: cAdded,
      );
      // what the loss was made of: work, cycles, and the data side
      final detail = [
        if (iRatio != null) 'instructions ×${iRatio.toStringAsFixed(3)}',
        if (cAdded != null) 'cycles ${cAdded >= 0 ? '+' : ''}$cAdded',
        if (dAdded != null) 'L1d misses ${dAdded >= 0 ? '+' : ''}$dAdded',
      ];
      final slowerBy =
          '$n ×${ratio.toStringAsFixed(2)}'
          '${detail.isEmpty ? '' : ' (${detail.join(', ')})'}';
      if (v.bytes) {
        moreBytes.add(n);
      }
      if (v.instructions) {
        moreInstructions.add('$n ×${iRatio!.toStringAsFixed(2)}');
      }
      switch (v.criterion) {
        case Criterion.time || Criterion.timeUnreliable:
          slower.add(slowerBy);
        case Criterion.layout:
          layout.add(slowerBy);
        case Criterion.bytes ||
            Criterion.instructions ||
            Criterion.okInstructions ||
            Criterion.okTime:
          break;
      }
      String x(double? r, int d) => r == null ? '' : '×${r.toStringAsFixed(d)}';
      stdout.writeln(
        '${n.padRight(14)}${_num(b).padLeft(10)}'
        '${_spread(before.us[n]!).padLeft(6)}${_num(a).padLeft(10)}'
        '${_spread(after.us[n]!).padLeft(6)}'
        '${'×${ratio.toStringAsFixed(2)}'.padLeft(8)}'
        '${_instr(bi).padLeft(14)}${_instr(ai).padLeft(14)}'
        '${x(iRatio, 3).padLeft(8)}${x(cRatio, 2).padLeft(8)}'
        '${x(lRatio, 2).padLeft(9)}${x(dRatio, 2).padLeft(9)}'
        '${_bytes(before.bytes[n]!).padLeft(10)}'
        '${_bytes(after.bytes[n]!).padLeft(10)}  ${v.criterion.label}',
      );
    }
    stdout
      ..writeln()
      ..writeln(
        'slower by more than ${((timeSlower - 1) * 100).round()}%: '
        '${slower.isEmpty ? 'none' : slower.join(', ')}',
      )
      ..writeln(
        'layout (slower by more than ${((timeSlower - 1) * 100).round()}%, '
        'instructions:u within ${(instructionsSame * 100).round()}%, L1d '
        'misses not the loss, not failed): '
        '${layout.isEmpty ? 'none' : layout.join(', ')}',
      )
      ..writeln(
        'more bytes per frame: '
        '${moreBytes.isEmpty ? 'none' : moreBytes.join(', ')}',
      )
      ..writeln(
        'not in the baseline: '
        '${missing.isEmpty ? 'none' : missing.join(', ')}',
      );
    final unavailable = before.unavailable ?? after.unavailable;
    if (unavailable != null || counted == 0) {
      stdout.writeln(
        'instructions:u not counted: ${unavailable ?? 'no counts'} — '
        'wall time only',
      );
    } else {
      stdout.writeln(
        'more instructions:u by more than '
        '${((instructionsMore - 1) * 100).round()}%: '
        '${moreInstructions.isEmpty ? 'none' : moreInstructions.join(', ')}',
      );
    }
  }
  if (builds.length == 1 && builds.single.unavailable != null) {
    stdout.writeln(
      '\ninstructions:u not counted: ${builds.single.unavailable} — '
      'wall time only',
    );
  }
  stdout
    ..writeln()
    ..writeln('scenarios:');
  for (final s in frameScenarios) {
    if (names.contains(s.name)) {
      stdout.writeln('  ${s.name.padRight(12)} ${s.about}');
    }
  }
}

// ----------------------------------------------------------------- noise --

/// What else ran during the rounds (Linux only): the load average, and how
/// busy the SMT siblings of the CPUs this process is pinned to were.
final class _Noise {
  _Noise() {
    final online = sample().keys.toSet();
    final allowed = _allowedCpus();
    if (allowed != null &&
        online.isNotEmpty &&
        allowed.length < online.length) {
      pinned = allowed;
      siblings = {
        for (final c in allowed) ..._siblingsOf(c),
      }.difference(allowed);
    }
  }

  final String? _loadStart = _loadAverage();

  /// The CPUs this process may run on, when fewer than all of them.
  Set<int>? pinned;
  var siblings = <int>{};

  /// The highest share of a round a sibling was busy.
  var siblingBusy = 0.0;

  /// Busy and total jiffies per CPU (empty where /proc/stat isn't there).
  Map<int, (int, int)> sample() {
    final out = <int, (int, int)>{};
    try {
      for (final line in File('/proc/stat').readAsLinesSync()) {
        final m = RegExp(r'^cpu(\d+) (.*)$').firstMatch(line);
        if (m == null) {
          continue;
        }
        final t = m[2]!.trim().split(' ').map(int.parse).toList();
        final total = t.fold(0, (a, b) => a + b);
        // idle and iowait are not busy
        out[int.parse(m[1]!)] = (total - t[3] - t[4], total);
      }
    } on FileSystemException {
      // not Linux
    }
    return out;
  }

  void account(Map<int, (int, int)> before, Map<int, (int, int)> after) {
    for (final c in siblings) {
      final b = before[c];
      final a = after[c];
      if (a == null || b == null || a.$2 == b.$2) {
        continue;
      }
      final busy = (a.$1 - b.$1) / (a.$2 - b.$2);
      if (busy > siblingBusy) {
        siblingBusy = busy;
      }
    }
  }

  /// The times count: pinned, and the core's sibling was (nearly) idle.
  bool get timesCount => pinned != null && siblingBusy <= _siblingBusyLimit;

  String describe() {
    final load = _loadStart == null
        ? ''
        : ' · load $_loadStart → ${_loadAverage()}';
    final p = pinned;
    if (p == null) {
      return 'not pinned to a core: expect noise (taskset -c N)$load';
    }
    final cpus = p.join(',');
    if (siblings.isEmpty) {
      return 'pinned to CPU $cpus$load';
    }
    final pct = (siblingBusy * 100).toStringAsFixed(1);
    final warn = siblingBusy > _siblingBusyLimit
        ? ' — busy: the times are not reliable'
        : '';
    return 'pinned to CPU $cpus · sibling CPU ${siblings.join(',')} '
        'busy up to $pct%$warn$load';
  }

  static String? _loadAverage() {
    try {
      return File('/proc/loadavg').readAsStringSync().split(' ').first;
    } on FileSystemException {
      return null;
    }
  }

  static Set<int>? _allowedCpus() {
    try {
      final line = File('/proc/self/status')
          .readAsLinesSync()
          .firstWhere((l) => l.startsWith('Cpus_allowed_list:'));
      return _cpuList(line.substring(line.indexOf(':') + 1));
    } on Object {
      return null;
    }
  }

  static Set<int> _siblingsOf(int cpu) {
    try {
      return _cpuList(
        File(
          '/sys/devices/system/cpu/cpu$cpu/topology/thread_siblings_list',
        ).readAsStringSync(),
      );
    } on FileSystemException {
      return {};
    }
  }

  /// "0-3,8,10-11" → {0, 1, 2, 3, 8, 10, 11}
  static Set<int> _cpuList(String s) => {
    for (final part in s.trim().split(','))
      if (part.contains('-'))
        for (
          var c = int.parse(part.split('-')[0]);
          c <= int.parse(part.split('-')[1]);
          c++
        )
          c
      else
        int.parse(part),
  };
}

// --------------------------------------------------------------- options --

final class _Options {
  _Options._(
    this.width,
    this.height,
    this.rounds,
    this.only,
    this.baseline, {
    required this.measure,
  });

  factory _Options.parse(List<String> args) {
    var w = 200;
    var h = 60;
    var rounds = 5;
    Set<String>? only;
    String? baseline;
    var measure = false;
    for (final a in args) {
      final eq = a.indexOf('=');
      final name = eq < 0 ? a : a.substring(0, eq);
      final value = eq < 0 ? null : a.substring(eq + 1);
      switch (name) {
        case '--measure' when value == null:
          measure = true;
        case '--baseline' when value != null && value.isNotEmpty:
          baseline = value;
        case '--rounds' when value != null:
          rounds = int.tryParse(value) ?? 0;
          if (rounds < 1) {
            throw FormatException('bad --rounds: $value');
          }
        case '--size' when value != null:
          final m = RegExp(r'^(\d+)x(\d+)$').firstMatch(value);
          w = m == null ? 0 : int.parse(m[1]!);
          h = m == null ? 0 : int.parse(m[2]!);
          if (w < 40 || h < 10) {
            throw FormatException('bad --size: $value (at least 40x10)');
          }
        case '--only' when value != null:
          only = value.split(',').toSet();
        default:
          throw FormatException('unknown option $a');
      }
    }
    final known = {for (final s in frameScenarios) s.name};
    // a baseline's build lacks scenarios the working tree has: it is asked
    // for them all the same and runs those it has
    final unknown = measure
        ? const <String>{}
        : only?.difference(known) ?? const <String>{};
    if (unknown.isNotEmpty) {
      throw FormatException(
        'no scenario ${unknown.join(', ')} (there are ${known.join(', ')})',
      );
    }
    return _Options._(w, h, rounds, only, baseline, measure: measure);
  }

  final int width;
  final int height;
  final int rounds;
  final Set<String>? only;
  final String? baseline;
  final bool measure;

  /// What the compiled executables are run with.
  List<String> get childArgs => [
    '--measure',
    '--size=${width}x$height',
    if (only != null) '--only=${only!.join(',')}',
  ];
}

/// The result of running [argv] in [dir], as `Process.run` gives it.
typedef RunIn = Future<ProcessResult> Function(List<String> argv, String dir);

Future<ProcessResult> _runIn(List<String> argv, String dir) =>
    Process.run(argv.first, argv.sublist(1), workingDirectory: dir);

/// `dart pub get --offline` in [dir], the baseline's worktree, and where
/// that fails (a package of the checkout not in the pub cache yet) once
/// more online, saying so. What pub says, on both of its streams, is
/// printed when the last try fails. Whether [dir] is resolved.
Future<bool> pubGetBaseline(
  String dir, {
  RunIn run = _runIn,
  void Function(String) say = _say,
}) async {
  final dart = Platform.resolvedExecutable;
  var get = await run([dart, 'pub', 'get', '--offline'], dir);
  if (get.exitCode != 0) {
    say(
      'bench: dart pub get --offline failed in $dir; trying online once\n'
      '${get.stdout}${get.stderr}',
    );
    get = await run([dart, 'pub', 'get'], dir);
  }
  if (get.exitCode != 0) {
    say('bench: dart pub get failed in $dir:\n${get.stdout}${get.stderr}');
    return false;
  }
  return true;
}

void _say(String message) => stderr.writeln(message);
