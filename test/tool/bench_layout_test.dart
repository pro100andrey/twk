// tool/bench_judge.dart: what decides a scenario of the frame benchmark,
// and the report's reading by the bench verb.
import 'package:test/test.dart';

import '../../tool/bench_judge.dart';
import '../../tool/xtask/bench.dart' show judgeReport;

Verdict _judge({
  double time = 1.0,
  double? instructions = 1.0,
  bool moreBytes = false,
  bool timesCount = true,
}) => judgeScenario(
  time: time,
  instructions: instructions,
  moreBytes: moreBytes,
  timesCount: timesCount,
);

void main() {
  group('a scenario slower by more than 5 %', () {
    test('with the same instructions is layout, and does not fail', () {
      for (final i in [0.99, 1.0, 1.01]) {
        final v = _judge(time: 1.10, instructions: i);
        expect(v.criterion, Criterion.layout, reason: '$i');
        expect(v.fails, isFalse, reason: '$i');
      }
    });

    test('is layout whether or not the times count', () {
      final v = _judge(time: 1.10, timesCount: false);
      expect(v.criterion, Criterion.layout);
      expect(v.fails, isFalse);
    });

    test('with more instructions fails by them, past 2 %', () {
      final v = _judge(time: 1.10, instructions: 1.03);
      expect(v, (criterion: Criterion.instructions, fails: true));
    });

    test('with 1 to 2 % more instructions fails by time', () {
      final v = _judge(time: 1.08, instructions: 1.015);
      expect(v, (criterion: Criterion.time, fails: true));
    });

    test('with fewer instructions by more than 1 % fails by time', () {
      // the work shrank and the time grew: not the placement's doing alone
      final v = _judge(time: 1.08, instructions: 0.95);
      expect(v, (criterion: Criterion.time, fails: true));
    });

    test('with no instruction count is judged by time, as before', () {
      expect(_judge(time: 1.08, instructions: null), (
        criterion: Criterion.time,
        fails: true,
      ));
      expect(_judge(time: 1.08, instructions: null, timesCount: false), (
        criterion: Criterion.timeUnreliable,
        fails: false,
      ));
    });

    test('fails by time only where the times count', () {
      expect(_judge(time: 1.08, instructions: 1.015, timesCount: false), (
        criterion: Criterion.timeUnreliable,
        fails: false,
      ));
    });
  });

  group('the other criteria', () {
    test('more bytes fail, whatever the rest', () {
      expect(_judge(moreBytes: true, time: 0.9, instructions: 0.9), (
        criterion: Criterion.bytes,
        fails: true,
      ));
    });

    test('more than 2 % more instructions fail with the time unchanged', () {
      expect(_judge(instructions: 1.021), (
        criterion: Criterion.instructions,
        fails: true,
      ));
      expect(_judge(instructions: 1.02).fails, isFalse);
    });

    test('5 % slower exactly is not slower', () {
      expect(_judge(time: 1.05, instructions: 1.015).fails, isFalse);
      expect(
        _judge(time: 1.05, instructions: null).criterion,
        Criterion.okTime,
      );
    });

    test('nothing worse passes, said by what judged it', () {
      expect(_judge(time: 0.97).criterion, Criterion.okInstructions);
      expect(_judge(instructions: null).criterion, Criterion.okTime);
    });
  });

  group('the report', () {
    String report(String layout) =>
        'twk_core frame benchmark · 200x60 · AOT · 5 rounds · Dart 3.13.5\n'
        'pinned to CPU 23 · sibling CPU 11 busy up to 0.4% · load 1.2 → 1.3\n'
        '\n'
        'slower by more than 5%: none\n'
        'layout (slower by more than 5%, instructions:u within 1%, not '
        'failed): $layout\n'
        'more bytes per frame: none\n'
        'more instructions:u by more than 2%: none\n';

    test('a layout scenario is noted and does not fail', () {
      final r = judgeReport(report('uni-cjk ×1.09 (instructions ×1.000)'));
      expect(r.failed, isFalse);
      expect(r.notes.single, contains('placement'));
      expect(r.notes.single, contains('uni-cjk ×1.09'));
    });

    test('no layout scenario says what it said before', () {
      final r = judgeReport(report('none'));
      expect(r.failed, isFalse);
      expect(r.notes, [
        'bench: no more bytes, no more instructions:u, none slower',
      ]);
    });
  });
}
