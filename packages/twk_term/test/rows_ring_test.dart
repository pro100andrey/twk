// The ring of rows asserts what its unchecked reads rely on, in a debug run.
import 'package:test/test.dart';
import 'package:twk_term/src/emulator/buffer.dart';
import 'package:twk_term/src/emulator/rows.dart';

Rows rows({int limit = 0, int height = 3}) =>
    Rows([for (var y = 0; y < height; y++) TerminalLine(4)], limit: limit);

void main() {
  group('Rows asserts', () {
    final bad = <String, void Function(Rows)>{
      'a row read below 0': (r) => r[-1],
      'a row read past the rows': (r) => r[3],
      'a row written below 0': (r) => r[-1] = TerminalLine(4),
      'a row written past the rows': (r) => r[3] = TerminalLine(4),
      'history read of none': (r) => r.historyAt(0),
      'history view read of none': (r) => r.history[0],
      'a rotate past the rows': (r) => r.rotateUp(0, 4, 1),
      'a rotate down past the rows': (r) => r.rotateDown(0, 4, 1),
      'a rotate from below 0': (r) => r.rotateUp(-1, 2, 1),
    };
    for (final MapEntry(key: name, value: use) in bad.entries) {
      test(name, () {
        expect(() => use(rows()), throwsA(isA<AssertionError>()));
      });
    }

    test('a row read after the length shrank', () {
      final r = rows()..length = 2;
      expect(r[1], isNotNull);
      expect(() => r[2], throwsA(isA<AssertionError>()));
    });

    test('a sound ring passes the check through scrolls', () {
      final r = rows(limit: 5);
      for (var i = 0; i < 40; i++) {
        final fresh = r.scrollUp(keep: true);
        if (fresh == null) {
          r[2] = TerminalLine(4);
        }
        if (i % 7 == 0) {
          r.rotateUp(0, 3, 1);
        }
        expect(r.debugCheck(), isTrue, reason: 'scroll $i');
      }
      expect(r.history.length, 5);
      r
        ..limit = 2
        ..clearHistory();
      expect(r.debugCheck(), isTrue);
    });

    final corruptions = <String, void Function(Rows)>{
      'a row without a line': (r) => r.debugCorrupt(deadRow: true),
      'a stray slot': (r) => r.debugCorrupt(strayRingSlot: true),
      'a shared line': (r) => r.debugCorrupt(sharedLine: true),
      'a leaked free slot': (r) => r.debugCorrupt(leakedFree: true),
    };
    for (final MapEntry(key: name, value: corrupt) in corruptions.entries) {
      test('the check fires on $name', () {
        final r = rows(limit: 4);
        for (var i = 0; i < 6; i++) {
          r.scrollUp(keep: true);
          r[2] = TerminalLine(4);
        }
        expect(r.debugCheck(), isTrue);
        corrupt(r);
        expect(r.debugCheck, throwsA(isA<AssertionError>()));
      });
    }
  });
}
