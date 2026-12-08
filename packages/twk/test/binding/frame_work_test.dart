// The queue of background work between frames (lib/src/binding/frame_work.dart):
// its order, its budget, its cancelling, and the frames it asks for, on the
// fake clock of an app.
import 'package:test/test.dart';
import 'package:twk/twk.dart';

import 'harness.dart';

/// A job of [total] units that records each slice it is given in [log].
final class _Job implements FrameJob {
  _Job(this.name, this.total, this.log, {this.onStep});
  final String name;
  int total;
  final List<String> log;
  final void Function()? onStep;
  @override
  bool get isDone => total <= 0;
  @override
  int step(int units) {
    final n = units < total ? units : total;
    total -= n;
    log.add('$name:$n');
    onStep?.call();
    return n;
  }
}

void main() {
  group('scheduler on its own', () {
    late int asked;
    FrameWorkScheduler make([int units = 10]) {
      asked = 0;
      return FrameWorkScheduler(onWork: () => asked++, unitsPerFrame: units);
    }

    test('the priority first, then the order of scheduling; one budget '
        'shared in that order', () {
      final s = make();
      final log = <String>[];
      s
        ..schedule(_Job('a', 6, log))
        ..schedule(_Job('b', 6, log), priority: 1)
        ..schedule(_Job('c', 6, log), priority: 1)
        ..runFrame();
      expect(log, ['b:6', 'c:4']);
      expect(s.pending, 2);
      log.clear();
      s.runFrame();
      expect(log, ['c:2', 'a:6']);
      expect(s.pending, 0);
    });

    test('a frame is asked for on scheduling and while work is left', () {
      final s = make();
      final log = <String>[];
      s.schedule(_Job('a', 15, log));
      expect(asked, 1);
      s.runFrame();
      expect(asked, 2);
      s.runFrame();
      expect(asked, 2, reason: 'done');
    });

    test('cancel releases the slot, also from inside a step', () {
      final s = make();
      final log = <String>[];
      late WorkHandle b;
      final a = s.schedule(_Job('a', 5, log));
      b = s.schedule(_Job('b', 5, log));
      a.cancel();
      expect(a.isActive, isFalse);
      expect(s.pending, 1);
      s
        ..schedule(_Job('c', 5, log, onStep: () => b.cancel()))
        ..runFrame();
      expect(log, ['b:5', 'c:5'], reason: 'b ran before c cancelled it');
      expect(s.pending, 0);
      final d = s.schedule(_Job('d', 50, log));
      s.runFrame();
      d.cancel();
      s.runFrame();
      expect(log.where((e) => e.startsWith('d')), hasLength(1));
    });

    test('a job scheduled by a step waits for the next frame', () {
      final s = make();
      final log = <String>[];
      s.schedule(
        _Job('a', 2, log, onStep: () => s.schedule(_Job('n', 2, log))),
      );
      s.runFrame();
      expect(log, ['a:2']);
      s.runFrame();
      expect(log, ['a:2', 'n:2']);
    });

    test('a job that throws is taken off and the error goes on', () {
      final s = make();
      final log = <String>[];
      s
        ..schedule(_Job('a', 5, log, onStep: () => throw StateError('x')))
        ..schedule(_Job('b', 5, log));
      expect(s.runFrame, throwsStateError);
      expect(s.pending, 1);
      s.runFrame();
      expect(log, ['a:5', 'b:5']);
    });

    test('close cancels everything and drops what comes later', () {
      final s = make();
      final log = <String>[];
      final a = s.schedule(_Job('a', 5, log));
      s.close();
      expect(a.isActive, isFalse);
      expect(s.pending, 0);
      expect(s.schedule(_Job('b', 5, log)).isActive, isFalse);
      s.runFrame();
      expect(log, isEmpty);
    });

    test('a budget below 1 is refused', () {
      expect(
        () => FrameWorkScheduler(onWork: () {}, unitsPerFrame: 0),
        throwsRangeError,
      );
    });
  });

  group('on an app', () {
    test('slices a frame each, the same on the fake clock, and no timer is '
        'left once it is done', () async {
      final key = GlobalKey<ProbeState>();
      final run = Run(Probe(key: key, (_) => const Label('app')));
      await run.settle();
      final binding = AppBinding.of(key.currentContext!);
      final frames = binding.framesBegun;
      final log = <String>[];
      const unit = FrameWorkScheduler.defaultUnitsPerFrame;
      binding.frameWork.schedule(_Job('a', unit * 2 + 5, log));
      await run.settle();
      expect(log, ['a:$unit', 'a:$unit', 'a:5']);
      expect(binding.framesBegun - frames, 3);
      expect(binding.frameWork.pending, 0);
      final idle = binding.framesBegun;
      await run.settle(100);
      expect(binding.framesBegun, idle, reason: 'no frame without work');
      expect(run.clock.pendingTimers, 0);
    });

    test('the end of the app cancels what is left', () async {
      final key = GlobalKey<ProbeState>();
      final run = Run(Probe(key: key, (_) => const Label('app')));
      await run.settle();
      final binding = AppBinding.of(key.currentContext!);
      final handle = binding.frameWork.schedule(
        _Job('a', 1 << 40, <String>[]),
      );
      binding.quit();
      await run.ended();
      expect(handle.isActive, isFalse);
      await run.settle();
      expect(run.clock.pendingTimers, 0);
    });
  });
}
