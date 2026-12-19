import 'package:test/test.dart';
import 'package:twk_wasm_alloc/budgets.dart';
import 'package:twk_wasm_alloc/gate.dart';
import 'package:twk_wasm_alloc/gc_log.dart';
import 'package:twk_wasm_alloc/host.dart';
import 'package:twk_wasm_alloc/kinds.dart';
import 'package:twk_wasm_alloc/loads.dart';

String gc(int allocated) =>
    '[1:0x1:0] 5 ms: GC: {"pause":0.5,"allocated":$allocated,"gc":"s"}';

void main() {
  group('the GC log', () {
    test(
      'counts the collections between begin and end, the forced one too',
      () {
        final log = readGcLog([
          gc(999),
          '#BEGIN a 1000 2',
          gc(300),
          gc(200),
          '#FORCED',
          gc(100),
          '#END a 1',
          gc(7),
        ]);
        expect(log.problems, isEmpty);
        expect(log.measures.single.name, 'a');
        expect(log.measures.single.allocated, 600);
        expect(log.measures.single.perByte, closeTo(0.6, 1e-9));
      },
    );

    test('reads several spans, each its own', () {
      final log = readGcLog([
        '#BEGIN a 10 1',
        gc(10),
        '#END a 0',
        '#BEGIN b 10 1',
        gc(40),
        '#END b 0',
      ]);
      expect([for (final m in log.measures) m.perByte], [1.0, 4.0]);
    });

    test('a load measured in passes is one measure, of its least pass', () {
      final log = readGcLog([
        // the first pass has what a tier-up allocates, the others do not
        '#BEGIN a 100 1',
        gc(900),
        '#END a 0',
        '#BEGIN a 100 1',
        gc(40),
        '#END a 0',
        '#BEGIN b 100 1',
        gc(7),
        '#END b 0',
        '#BEGIN a 100 1',
        gc(55),
        '#END a 0',
      ]);
      expect(log.problems, isEmpty);
      expect([for (final m in log.measures) m.name], ['a', 'b']);
      expect(log.measures.first.allocated, 40);
      expect(log.measures.first.samples, [900, 40, 55]);
      expect(log.measures.first.perByte, closeTo(0.4, 1e-9));
    });

    test('says what looks wrong: no GC line, an unfinished span, an error', () {
      expect(readGcLog(['#BEGIN a 10 1', '#END a 0']).problems, [
        contains('no collection logged'),
      ]);
      expect(readGcLog(['#BEGIN a 10 1', gc(1)]).problems, [
        'a began and did not end',
      ]);
      expect(readGcLog(['TypeError: x is not a function']).problems, [
        'TypeError: x is not a function',
      ]);
    });
  });

  group('the verdict', () {
    final budgetsOf = {'a': 1.0, 'b': 2.0};

    test('passes at the budget, fails above it', () {
      final ok = Verdict(
        [const Measure('a', 100, 100), const Measure('b', 100, 150)],
        budgets: budgetsOf,
      );
      expect(ok.passed, isTrue);
      final bad = Verdict([const Measure('a', 100, 101)], budgets: budgetsOf);
      expect(bad.passed, isFalse);
      expect(
        bad.render(),
        contains('a allocates 1.01 B per byte, budget 1.00'),
      );
    });

    test('a passing load far under its budget says it could be tightened', () {
      final v = Verdict([const Measure('a', 100, 10)], budgets: {'a': 1});
      expect(v.passed, isTrue);
      expect(v.render(), contains('a could be tightened to 0.12'));
      expect(
        Verdict([const Measure('a', 100, 95)], budgets: {'a': 1}).render(),
        isNot(contains('tightened')),
      );
    });

    test('a load without a budget fails, and a problem fails', () {
      final v = Verdict([const Measure('c', 10, 0)], budgets: budgetsOf);
      expect(v.passed, isFalse);
      expect(v.render(), contains('c has no budget'));
      expect(Verdict(const [], problems: ['x']).passed, isFalse);
    });
  });

  group('the ratchet', () {
    test('a budget is margin over the measure, to the cent up, floored', () {
      expect(budgetFor(10), closeTo(10 * margin, 0.011));
      expect(budgetFor(0.001), floor);
      expect(budgetFor(1), closeTo(margin, 0.011));
    });

    test('tighten lowers a budget and never raises one', () {
      final text = tighten(
        [const Measure('a', 100, 500), const Measure('b', 100, 1)],
        old: {'a': 1.0, 'b': 2.0},
      );
      expect(text, contains("'a': 1.00,"));
      expect(text, contains("'b': 0.05,  // was 2.00"));
    });

    test('every load has a budget and every budget a load', () {
      expect(budgets.keys.toSet(), loadNames.toSet());
      expect(budgets.values.every((b) => b >= floor), isTrue);
    });
  });

  group('the loads', () {
    test('are deterministic, as long as they say, in 64 KiB chunks', () {
      final a = buildLoads(['sgr-rgb', 'cjk']);
      final b = buildLoads(['sgr-rgb', 'cjk']);
      for (var i = 0; i < a.length; i++) {
        expect(a[i].bytes, b[i].bytes);
        expect(a[i].bytes.length, greaterThanOrEqualTo(loadBytes));
        expect(a[i].chunks.length, (a[i].bytes.length / chunkSize).ceil());
        expect(
          a[i].chunks.fold<int>(0, (n, c) => n + c.length),
          a[i].bytes.length,
        );
      }
    });

    test('every named load builds, none is empty', () {
      for (final l in buildLoads()) {
        expect(l.bytes, isNotEmpty, reason: l.name);
      }
      expect(() => buildLoads(['nope']), throwsArgumentError);
    });

    test('the generator is the same everywhere', () {
      final r = Rng(1);
      expect([r.next(), r.next(), r.next()], [270369, 67634689, 2647435461]);
    });
  });

  group('the host', () {
    test('reads node versions', () {
      expect(nodeMajor('v26.15.0\n'), 26);
      expect(nodeMajor('v22.0.0'), 22);
      expect(nodeMajor('deno 2'), isNull);
    });

    test('knows the GC log format it reads', () {
      expect(
        readsGcFormat('[1:0x5:0]  48 ms: GC: {"pause":13.2,"gc":"mc"}\n'),
        isTrue,
      );
      // node 22's --trace-gc-nvp: key=value pairs, no JSON
      expect(
        readsGcFormat('[1:0x5:0]  48 ms: pause=13.2 mutator=30.0 gc=mc\n'),
        isFalse,
      );
      expect(readsGcFormat(''), isFalse);
    });

    test('the budgets hold from their SDK on, not for an older one', () {
      final (major, minor) = budgetSdk;
      expect(sdkTooOld('$major.$minor.0 (stable) (Tue)'), isNull);
      expect(sdkTooOld('$major.${minor + 1}.2 (stable)'), isNull);
      expect(sdkTooOld('${major + 1}.0.0-1.0.dev (dev)'), isNull);
      expect(
        sdkTooOld('$major.${minor - 1}.7 (stable) (Mon)'),
        allOf(contains('Dart $major.${minor - 1}'), contains('budgetSdk')),
      );
      expect(sdkTooOld('${major - 1}.99.0 (stable)'), isNotNull);
      expect(sdkTooOld('unknown'), contains('not read'));
    });

    test('the kinds repeat their unit', () {
      final bytes = repeatUnit('ab');
      expect(bytes.length, 2 * kindReps);
      expect(kindUnits, isNotEmpty);
    });

    test(
      'the title and link kinds change what they send, the -same repeat',
      () {
        // the emulator answers a repeat of the last title or link from a cache
        String payloads(String unit, String introducer) => unit
            .split('\x1b]')
            .skip(1)
            .map((p) => p.split(RegExp('[\x07\x1b]')).first)
            .where((p) => p.startsWith(introducer) && p.length > 4)
            .toSet()
            .join('|');
        expect(
          payloads(kindUnits['osc-title']!, '0;').split('|'),
          hasLength(2),
        );
        expect(payloads(kindUnits['osc-link']!, '8;').split('|'), hasLength(2));
        expect(
          payloads(kindUnits['osc-title-same']!, '0;').split('|'),
          hasLength(1),
        );
        expect(
          payloads(kindUnits['osc-link-same']!, '8;').split('|'),
          hasLength(1),
        );
      },
    );
  });
}
