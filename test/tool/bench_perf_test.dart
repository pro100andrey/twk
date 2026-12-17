// tool/bench_perf.dart: the instruction counter's parsing and judging, and
// the counter itself where this machine has it.
import 'dart:ffi';

import 'package:test/test.dart';

import '../../tool/bench_perf.dart';

void main() {
  group('the measuring executable output', () {
    test('lines of six tab-separated columns, - for not counted', () {
      final m = parseMeasured(
        'wrap\t30.7\t19814\t423379\t310000\t120\n'
        'keys\t95.4\t-1\t-\t-\t-\n\n',
      );
      expect(m.unavailable, isNull);
      expect(m.scenarios, [
        (
          name: 'wrap',
          us: 30.7,
          bytes: 19814,
          instructions: 423379,
          cycles: 310000,
          l1iMisses: 120,
        ),
        (
          name: 'keys',
          us: 95.4,
          bytes: -1,
          instructions: null,
          cycles: null,
          l1iMisses: null,
        ),
      ]);
    });

    test('a first line says why nothing was counted', () {
      final m = parseMeasured(
        '$unavailablePrefix${describeErrno(13)}\nwrap\t30.7\t19814\t-\t-\t-\n',
      );
      expect(m.unavailable, describeErrno(13));
      expect(m.scenarios.single.instructions, isNull);
    });

    test('a line of another shape is refused', () {
      expect(
        () => parseMeasured('wrap\t30.7\t19814\t5\n'),
        throwsFormatException,
      );
    });
  });

  group('the gate', () {
    test('more than 2 % more instructions regress; 2 % and less do not', () {
      final worse = instructionRegressions(
        {'a': 1000, 'b': 1000, 'c': 1000, 'd': 1000},
        {'a': 1021, 'b': 1020, 'c': 900, 'd': 1500},
      );
      expect(worse, ['a ×1.02', 'd ×1.50']);
    });

    test('a scenario missing or not counted on one side is left out', () {
      expect(
        instructionRegressions({'a': 0, 'b': 10}, {'a': 5, 'c': 50}),
        isEmpty,
      );
    });
  });

  group('the counter', () {
    test('errnos that mean "refused" name themselves', () {
      for (final e in [1, 2, 13]) {
        expect(describeErrno(e), startsWith('perf_event_open failed: E'));
      }
      expect(describeErrno(999), 'perf_event_open failed: errno 999');
    });

    test('syscall numbers are known for the Linux ABIs it runs on', () {
      expect(perfEventOpenSyscall(Abi.linuxX64), 298);
      expect(perfEventOpenSyscall(Abi.linuxArm64), 241);
      expect(perfEventOpenSyscall(Abi.windowsX64), isNull);
      expect(perfEventOpenSyscall(Abi.macosArm64), isNull);
    });

    test('cycles and L1i misses open like instructions, or are refused', () {
      for (final e in PerfEvent.values) {
        String? why;
        final c = PerfCounter.open((w) => why = w, event: e);
        if (c == null) {
          expect(why, isNotEmpty, reason: '$e');
        } else {
          c.close();
        }
      }
    });

    test('counts more instructions for more work, or says why not', () {
      String? why;
      final c = PerfCounter.open((w) => why = w);
      if (c == null) {
        // refused here (paranoid, container, VM, other OS): said, not thrown
        expect(why, isNotEmpty);
        return;
      }
      int work(int n) {
        var x = 0;
        for (var i = 0; i < n; i++) {
          x = (x * 31 + i) & 0xffff;
        }
        return x;
      }

      // JIT-compiled first: the compiler's own instructions are not the loop's
      var sink = work(1000000) + work(100000);
      c.start();
      sink += work(100000);
      final small = c.stop();
      c.start();
      sink += work(1000000);
      final big = c.stop();
      c.close();
      expect(sink, isNot(-1));
      expect(small, isNotNull);
      expect(big, isNotNull);
      expect(small, greaterThan(100000));
      // ten times the work: well over three times the count, JIT noise aside
      expect(big! / small!, greaterThan(3));
    });
  });
}
