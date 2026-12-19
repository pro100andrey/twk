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
  int? dataMissesAdded,
  int? cyclesAdded,
}) => judgeScenario(
  time: time,
  instructions: instructions,
  moreBytes: moreBytes,
  timesCount: timesCount,
  dataMissesAdded: dataMissesAdded,
  cyclesAdded: cyclesAdded,
);

void main() {
  group('a scenario slower by more than 5 %', () {
    test('with the same instructions is layout, and does not fail', () {
      for (final i in [0.99, 1.0, 1.01]) {
        final v = _judge(time: 1.10, instructions: i);
        expect(v.criterion, Criterion.layout, reason: '$i');
        expect(v.bytes || v.instructions, isFalse, reason: '$i');
      }
    });

    test('is layout whether or not the times count', () {
      final v = _judge(time: 1.10, timesCount: false);
      expect(v.criterion, Criterion.layout);
      expect(v.bytes || v.instructions, isFalse);
    });

    test('with more instructions fails by them, past 2 %', () {
      final v = _judge(time: 1.10, instructions: 1.03);
      expect(v, (
        criterion: Criterion.instructions,
        bytes: false,
        instructions: true,
      ));
    });

    test('with 1 to 2 % more instructions fails by time', () {
      final v = _judge(time: 1.08, instructions: 1.015);
      expect(v, (criterion: Criterion.time, bytes: false, instructions: false));
    });

    test('with fewer instructions by more than 1 % fails by time', () {
      // the work shrank and the time grew: not the placement's doing alone
      final v = _judge(time: 1.08, instructions: 0.95);
      expect(v, (criterion: Criterion.time, bytes: false, instructions: false));
    });

    test('with no instruction count is judged by time, as before', () {
      expect(_judge(time: 1.08, instructions: null), (
        criterion: Criterion.time,
        bytes: false,
        instructions: false,
      ));
      expect(_judge(time: 1.08, instructions: null, timesCount: false), (
        criterion: Criterion.timeUnreliable,
        bytes: false,
        instructions: false,
      ));
    });

    test('fails by time only where the times count', () {
      expect(_judge(time: 1.08, instructions: 1.015, timesCount: false), (
        criterion: Criterion.timeUnreliable,
        bytes: false,
        instructions: false,
      ));
    });
  });

  group('a time loss over the same instructions with the data side moved', () {
    // 8 % of a 1 M cycle frame: 80 k cycles lost
    test('L1d misses that explain a quarter of the loss fail by time', () {
      // 1500 misses at 20 cycles: 30 k of 80 k, 38 %
      final v = _judge(time: 1.08, dataMissesAdded: 1500, cyclesAdded: 80000);
      expect(v, (criterion: Criterion.time, bytes: false, instructions: false));
    });

    test('is not failed where the times do not count', () {
      final v = _judge(
        time: 1.08,
        timesCount: false,
        dataMissesAdded: 1500,
        cyclesAdded: 80000,
      );
      expect(v, (
        criterion: Criterion.timeUnreliable,
        bytes: false,
        instructions: false,
      ));
    });

    test('a few misses against a large loss stay layout', () {
      // 500 misses: 10 k of 80 k, 12 %
      final v = _judge(time: 1.08, dataMissesAdded: 500, cyclesAdded: 80000);
      expect(v.criterion, Criterion.layout);
    });

    test('a rise under the floor is noise, and stays layout', () {
      final v = _judge(time: 1.08, dataMissesAdded: 100, cyclesAdded: 200);
      expect(v.criterion, Criterion.layout);
    });

    test('misses down or not counted stay layout', () {
      expect(
        _judge(
          time: 1.08,
          dataMissesAdded: -900,
          cyclesAdded: 80000,
        ).criterion,
        Criterion.layout,
      );
      expect(_judge(time: 1.08).criterion, Criterion.layout);
      expect(
        _judge(time: 1.08, dataMissesAdded: 1500).criterion,
        Criterion.layout,
        reason: 'no cycles counted',
      );
    });

    test('with the time not lost the data misses decide nothing', () {
      final v = _judge(dataMissesAdded: 9000, cyclesAdded: 80000);
      expect(v.criterion, Criterion.okInstructions);
    });
  });

  group('the other criteria', () {
    test('more bytes fail, whatever the rest', () {
      expect(_judge(moreBytes: true, time: 0.9, instructions: 0.9), (
        criterion: Criterion.bytes,
        bytes: true,
        instructions: false,
      ));
    });

    test('more bytes and more instructions are both named, bytes decide', () {
      expect(_judge(moreBytes: true, instructions: 1.5), (
        criterion: Criterion.bytes,
        bytes: true,
        instructions: true,
      ));
    });

    test('more than 2 % more instructions fail with the time unchanged', () {
      expect(_judge(instructions: 1.021), (
        criterion: Criterion.instructions,
        bytes: false,
        instructions: true,
      ));
      expect(_judge(instructions: 1.02).bytes, isFalse);
    });

    test('5 % slower exactly is not slower', () {
      expect(_judge(time: 1.05, instructions: 1.015).bytes, isFalse);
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

    test('a layout line without its `): ` is a failure, not none', () {
      final r = judgeReport(
        report('x').replaceFirst('failed): x', 'failed) x'),
      );
      expect(r.failed, isTrue);
      expect(r.notes.single, contains('unreadable'));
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
