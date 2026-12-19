import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk_term/twk_term.dart';
import 'package:twk_term_conformance/src/decrqcra.dart';

List<(int, Decrqcra)> scanText(DecrqcraScanner s, String t) =>
    s.scan(utf8.encode(t));

void main() {
  group('DecrqcraScanner', () {
    test('finds a request and where it ends', () {
      final s = DecrqcraScanner();
      final r = scanText(s, 'ab\x1b[7;0;1;2;3;4*yc');
      expect(r, hasLength(1));
      expect(r.single.$1, 17);
      expect(r.single.$2.id, 7);
      expect(r.single.$2.params, [7, 0, 1, 2, 3, 4]);
    });

    test('finds one split between writes, and empty parameters', () {
      final s = DecrqcraScanner();
      expect(scanText(s, '\x1b[3;;;'), isEmpty);
      final r = scanText(s, '2;5*y');
      expect(r.single.$2.params, [3, null, null, 2, 5]);
    });

    test('ignores other sequences', () {
      final s = DecrqcraScanner();
      expect(scanText(s, '\x1b[1;2y\x1b[3*z\x1b[m\x1b[*x'), isEmpty);
    });
  });

  group('Decrqcra.reply', () {
    test('sums the code points of the rectangle, empty cells as spaces', () {
      final t = TerminalEmulator(width: 10, height: 3)..feedText('ab\r\nc');
      String reply(String params) => Decrqcra([
        for (final p in params.split(';')) int.tryParse(p),
      ]).reply(t);
      expect(reply('1;0;1;1;1;1'), '\x1bP1!~0061\x1b\\');
      expect(reply('2;0;1;1;1;2'), '\x1bP2!~00C3\x1b\\');
      expect(reply('3;0;3;3;3;3'), '\x1bP3!~0020\x1b\\');
      // The whole screen by default: 'a' + 'b' + 'c' + 27 spaces.
      expect(
        reply('4'),
        '\x1bP4!~0${(0x61 + 0x62 + 0x63 + 27 * 32).toRadixString(16).toUpperCase().padLeft(3, '0')}\x1b\\',
      );
    });
  });
}
