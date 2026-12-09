// Calibrates FrameWorkScheduler.defaultUnitsPerFrame (packages/twk/lib/src/
// binding/frame_work.dart): how long a slice of N units takes, where a unit
// is the reference work, one byte of source text through a lexer-like state
// machine (classify the byte, move the state, count a token at a change).
//
//   dart run tool/alloc/bin/frame_work_calibrate.dart [--units=1048576]
//
// It runs the slices as the scheduler does, a job stepped with a budget, on
// 4 MiB of text, after a warm-up of 20 passes, and prints the median, the
// 90th percentile and the longest slice in ms. The target is 2-4 ms for the
// median; the number is the one `defaultUnitsPerFrame` holds, found on s1
// (the doc comment there has the measurements).
import 'dart:typed_data';

import 'package:twk/twk.dart';

/// The reference work: a lexer-like loop over a text, a slice a step.
final class _Lexer implements FrameJob {
  _Lexer(this.text);
  final Uint8List text;
  var pos = 0;
  var state = 0;
  var tokens = 0;

  @override
  bool get isDone => pos >= text.length;

  @override
  int step(int units) {
    final end = pos + units < text.length ? pos + units : text.length;
    var s = state;
    var t = tokens;
    for (var i = pos; i < end; i++) {
      final c = text[i];
      final k = c <= 0x20
          ? 0
          : (c >= 0x30 && c <= 0x39)
          ? 1
          : (c >= 0x41 && c <= 0x7a)
          ? 2
          : 3;
      if (k != s) {
        t++;
        s = k;
      }
    }
    final spent = end - pos;
    pos = end;
    state = s;
    tokens = t;
    return spent;
  }
}

void main(List<String> args) {
  var units = FrameWorkScheduler.defaultUnitsPerFrame;
  for (final a in args) {
    if (a.startsWith('--units=')) {
      units = int.parse(a.substring(8));
    }
  }
  const sample = 'final x = foo(42, "bar") + baz.qux[7]; // a comment\n';
  final text = Uint8List(4 << 20);
  for (var i = 0; i < text.length; i++) {
    text[i] = sample.codeUnitAt(i % sample.length);
  }
  final times = <int>[];
  var sink = 0;
  for (var pass = 0; pass < 70; pass++) {
    final job = _Lexer(text);
    final scheduler = FrameWorkScheduler(onWork: () {}, unitsPerFrame: units)
      ..schedule(job);
    while (job.pending(scheduler)) {
      final sw = Stopwatch()..start();
      scheduler.runFrame();
      sw.stop();
      if (pass >= 20) {
        times.add(sw.elapsedMicroseconds);
      }
    }
    sink += job.tokens;
  }
  times.sort();
  double ms(int i) => times[i] / 1000;
  // ignore: avoid_print, the tool's report
  print(
    'units/frame $units: slices ${times.length}, '
    'median ${ms(times.length ~/ 2).toStringAsFixed(2)} ms, '
    'p90 ${ms(times.length * 9 ~/ 10).toStringAsFixed(2)} ms, '
    'max ${ms(times.length - 1).toStringAsFixed(2)} ms (check $sink)',
  );
}

extension on _Lexer {
  bool pending(FrameWorkScheduler s) => s.pending > 0;
}
