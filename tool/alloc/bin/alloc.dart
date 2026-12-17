// What a frame allocates: objects and bytes per frame (or per event), the
// classes they are, and the collections they cost, for the scenarios of
// tool/bench.dart and for apps of twk and twk_rich.
//
//   dart pub get                         # once, at the root: the workspace
//   dart run tool/alloc/bin/alloc.dart [--size=200x60] [--frames=N]
//       [--top=8] [--only=NAME,...] [--json=PATH] [--cpu]
//       [--trace=CLASS,...] [--trace-frames=N] [--peak=N] [--toggle=N]
//       [--probe=N] [--linear]
//
// The gallery's own scenario is bin/alloc_gallery.dart: the gallery is a
// big program of its own, and a page being edited stops only that one.
//
// Each scenario is warmed up (at least 200 steps and 1.5 s, so the hot code
// is optimised). Then its steps are counted in windows: a full collection,
// a reading of the VM's allocation profile, the steps, a reading — the
// difference is what they allocated, since the profile counts garbage not
// yet collected; a window a collection ran in is dropped and the next is
// half as long (lib/profiler.dart). How many steps is --frames, else the
// scenario's own (FrameScenario.steps, AppScenario.steps): 2000 for most,
// fewer for the text-layout ones, whose frames allocate megabytes, so that
// every window holds a collection. Then as many steps run unprofiled, for
// the collections and the time. JIT, not AOT (an executable has no VM
// service): what escapes is allocated in both. Counts don't depend on the
// machine's load; the µs column does, and is JIT time — tool/bench.dart is
// the clock. The VM's own classes (code, inline caches, type objects) are
// summed apart as (vm): the JIT's work more than the program's.
//
// Columns: B/unit and obj/unit allocated per frame (per event for `keys`
// and `mouse-flood`), B out/fr the bytes written per frame written,
// fr/unit frames written per unit; then, of the unprofiled run: scav/kst
// and old/kst the new- and old-space collections per 1000 steps (a step
// is a frame, a burst of 2000 events for `keys`, of 100 for
// `mouse-flood`), gc ms/kst their time, max ms the longest one, µs/unit
// the wall time. With --trace=CLASS,... the scenario then runs 200 steps
// more (as it went on) with the VM's allocation tracing of those classes,
// and lists where their objects were allocated: a stack a line, the
// innermost of the program's frames first and the dart: frame that
// allocated before them, with the objects a unit (`_List`, `_Int32List`,
// `_ArrayIterator`: the class names the profile prints). An app runs on
// a synchronous clock of the tool's own (lib/sync_clock.dart): its steps
// cost what the app does, not a test clock's turns of the event loop;
// `app-idle`, where nothing changes, shows what is left of the tool's,
// some 20 B a frame. Below each line, the classes allocated the most
// bytes per unit, with bytes/objects.
//
// A scenario that is meant to be still (`hidden-tab`: spinners, a progress
// bar and a task list that tick in a hidden tab, TickerMode off) is
// asserted to be: a line `quiet: ok` under it, or `quiet: FAILED` and exit
// code 1 when it allocates more than 64 B a step or writes a frame.
//
// The scenarios that follow the branch's additions (the rest of
// lib/app_scenarios.dart is as old as the tool):
//   layout-40k, layout-160k, rewrap, long-line-cut, mixed-visual
//                                  the frame benchmark's scenarios of long
//                                  texts (see the header of tool/bench.dart):
//                                  a first layout of 40k / 160k characters, a
//                                  re-wrap at 200 and 120 columns, a 20k line
//                                  cut with "…", 10k of mixed scripts in
//                                  visual order
//   type-40k, log-visual           a character typed into the 40k paragraph
//                                  and taken back; a log of 200 lines with
//                                  Hebrew in every 20th, in visual order
//   hand-off, hand-auto, hand-on   20 mouse motions a frame over Buttons, a
//                                  TabBar and a sortable Table, under
//                                  ThemeData.pointerMode off / auto / on
//   table-100k-ascii, gauges-live-ascii, markdown-stream-ascii
//                                  the scenarios of those names under
//                                  Glyphs.ascii
//   chips-narrow                   Chip, ChipList, ValueStepper,
//                                  SegmentedButton, Breadcrumbs with long
//                                  labels in 28 columns, changing each frame
//   chat-idle, chat-typing, chat-stream
//                                  twk_rich's example chat (scenarios/chat.dart):
//                                  waiting at its prompt, a letter typed and
//                                  taken back a frame, an answer streaming in
//   hidden-tab                     what ticks, in a hidden tab: still
//   log-follow                     a LogView following an appended file; the
//                                  file I/O is counted, the µs mean nothing
//   dash, dash-rows, dash-one, dash-bd
//                                  the frame benchmark's scenarios of Hawk
//                                  TUI's dashboard (see the header of
//                                  tool/bench.dart)
//   rich-copy-100k, highlight-*, diff-align-shifted-insert, diff-word-20k,
//   json-50mb-parse-expand-100k, json-path-query-50mb, image-webp-vp8,
//   image-webp-vp8l
//                                  the rest of twk_rich's scenarios
//                                  (lib/rich_scenarios.dart); the image ones
//                                  and image-blocks-alpha-blit are asserted
//                                  not to grow the style table over their
//                                  steps: a line `styles: ok` or
//                                  `styles: FAILED`, exit code 1
//   --peak=N                       after a scenario that copies
//                                  (rich-copy-100k: it names the size of
//                                  its text), N single
//                                  steps each between a full collection and
//                                  a reading: the heap's growth, in use and
//                                  of capacity, and the process's RSS
//                                  high-water (VmHWM, reset before the
//                                  step), each against the copied text's
//                                  size. The step is synchronous, so the
//                                  service cannot be asked during it: the
//                                  heap's peak is the largest of the heap
//                                  after each collection that ran in it
//                                  and the reading after it (a collection
//                                  the resolution); the RSS's a page
//   --toggle=N                     scenario json-toggle-100k: N expansions
//                                  and N folds of the 100k-item array of
//                                  the 50 MB document through
//                                  JsonController.toggle, each timed by
//                                  itself, no frame pumped; the median
//                                  against 100 us. JIT only: the tool runs
//                                  no AOT
//   --probe=N                      after each app scenario, N single steps,
//                                  each timed by itself (the median, JIT),
//                                  and the counters its scenario names read
//                                  before and after (rich-select-drag-100k:
//                                  lines the painters of the window broke,
//                                  which a layout adds to; code-scroll-*:
//                                  line strings the SourceDocument made)
//   --linear                       the Markdown streams (table-500,
//                                  list-500, mega-paragraph-100k) as
//                                  NAME@1x and NAME@4x: the cost of a piece
//                                  of 16 bytes late in the input at that
//                                  size (the last 400 pieces, the first 250
//                                  of them uncounted); equal costs are a
//                                  stream linear in its input
//   img-kitty-anim, img-kitty, img-sixel, img-blocks
//                                  the frame benchmark's scenarios of an
//                                  animated image (see the header of
//                                  tool/bench.dart)
import 'dart:io';

import 'package:twk_alloc/app_scenarios.dart';
import 'package:twk_alloc/profiler.dart';
import 'package:twk_alloc/report.dart';
import 'package:twk_alloc/rich_scenarios.dart';
import 'package:twk_frame_scenarios/frame_scenarios.dart';

import '../scenarios/chat.dart';

var _sink = 0;

Future<void> main(List<String> args) async {
  final AllocOptions opts;
  try {
    opts = AllocOptions.parse(args);
  } on FormatException catch (e) {
    stderr.writeln(e.message);
    exitCode = 64;
    return;
  }
  final p = await Profiler.connect();
  final report = AllocReport(opts);
  for (final s in frameScenarios) {
    if (!opts.wants(s.name)) {
      continue;
    }
    final frame = s.start(s.rig(opts.width, opts.height));
    var bytes = 0;
    final sample = await p.measure(
      (i) => bytes += frame(i),
      frames: opts.frames ?? s.steps,
      cpu: opts.cpu,
      warmup: 500,
      counting: () => bytes = 0,
    );
    final events = s.name == 'keys';
    report.add(
      s.name,
      sample,
      unit: events ? 'event' : 'frame',
      perStep: events ? 2000 : 1,
      frames: s.write ? sample.steps : null,
      bytesOut: s.write ? bytes : null,
    );
    if (opts.trace.isNotEmpty) {
      const steps = 200;
      report.traces(
        await p.trace(
          opts.trace,
          (i) => bytes += frame(i),
          steps: steps,
          from: sample.next,
          frames: opts.traceFrames,
        ),
        steps,
        perStep: events ? 2000 : 1,
      );
    }
    _sink += bytes;
  }
  for (final s in [...appScenarios, ...richScenarios, ...chatScenarios]) {
    if (!opts.wants(s.name)) {
      continue;
    }
    if (opts.trace.isNotEmpty && s.name.startsWith('code-scroll')) {
      startTracer = p;
      startTraceClasses = opts.trace;
      startTraceFrames = opts.traceFrames;
    }
    final (run, step) = await s.start(opts.width, opts.height);
    startTracer = null;
    if (startTraced.isNotEmpty) {
      stdout.writeln('    (its first 300 frames, traced)');
      report.traces(startTraced, 300);
      startTraced = const [];
    }
    var frames = 0;
    var bytes = 0;
    final styles = run.binding.twkApp.screen.styles;
    int? stylesBefore;
    final sample = await p.measure(
      step,
      frames: opts.frames ?? s.steps,
      cpu: opts.cpu,
      warmup: 100,
      counting: () {
        frames = run.frames;
        bytes = run.bytes;
        // after the warm-up, before any step counted
        stylesBefore ??= styles.length;
      },
    );
    report.add(
      s.name,
      sample,
      unit: s.unit,
      perStep: s.perStep,
      frames: run.frames - frames,
      bytesOut: run.bytes - bytes,
    );
    if (styleStable.contains(s.name)) {
      final ok = report.expectStylesStable(
        s.name,
        before: stylesBefore ?? styles.length,
        after: styles.length,
      );
      if (!ok) {
        exitCode = 1;
      }
    }
    if (s.quiet) {
      final ok = report.expectQuiet(
        s.name,
        sample,
        perStep: s.perStep,
        frames: run.frames - frames,
      );
      if (!ok) {
        exitCode = 1;
      }
    }
    if (opts.peak > 0 && s.payload != null) {
      final payload = s.payload!();
      final peaks = [
        for (var k = 0; k < opts.peak; k++) await p.peak(step, sample.next + k),
      ];
      report
        ..peaks(s.name, peaks, payload)
        ..live(await p.live());
    }
    if (opts.probe > 0) {
      final probe = richProbes[s.name];
      final before = probe?.call() ?? const <String, int>{};
      final micros = <int>[];
      final sw = Stopwatch();
      for (var k = 0; k < opts.probe; k++) {
        sw
          ..reset()
          ..start();
        final r = step(sample.next + k);
        if (r is Future<void>) {
          await r;
        }
        sw.stop();
        micros.add(sw.elapsedMicroseconds);
      }
      report.probed(
        s.name,
        steps: opts.probe,
        medianMicros: median(micros).toDouble(),
        before: before,
        after: probe?.call() ?? const <String, int>{},
      );
    }
    if (opts.trace.isNotEmpty) {
      final steps = s.steps < 200 ? s.steps : 200;
      report.traces(
        await p.trace(
          opts.trace,
          step,
          steps: steps,
          from: sample.next,
          frames: opts.traceFrames,
        ),
        steps,
        perStep: s.perStep,
      );
    }
    await run.stop();
  }
  if (opts.linear) {
    for (final base in streamLinear) {
      for (final scale in [1, 4]) {
        final name = '$base@${scale}x';
        if (!opts.wants(name)) {
          continue;
        }
        final m = await measureStreamLate(
          p,
          base,
          scale,
          opts.width,
          opts.height,
          trace: opts.trace,
          traceFrames: opts.traceFrames,
        );
        stdout.writeln(
          '$name: pieces ${m.from}..${m.to} of ${m.pieces}'
          '${m.to > m.pieces ? ' (PAST THE END)' : ''}',
        );
        report.add(name, m.sample, unit: 'piece');
        if (opts.trace.isNotEmpty) {
          report.traces(m.traced, 100);
        }
      }
    }
  }
  if (opts.toggle > 0 && opts.wants('json-toggle-100k')) {
    final t = await timeToggles(opts.width, opts.height, opts.toggle);
    report.toggles(
      'json-toggle-100k',
      expand: t.expand,
      fold: t.fold,
      overhead: t.overhead,
      target: 100,
    );
  }
  report.end();
  if (_sink == 42) {
    stdout.writeln();
  }
  await p.close();
  // the apps' bindings may hold a timer still
  exit(exitCode);
}
