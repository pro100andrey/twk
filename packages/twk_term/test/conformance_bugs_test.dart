import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';

import 'support.dart';

/// Cases the conformance oracles (xterm's source, libghostty-vt,
/// alacritty_terminal) showed twk_term to have wrong, each held at the
/// behaviour xterm has.
void main() {
  group('a wide character at the last column with autowrap off', () {
    test('is not printed, as xterm: the last cell keeps its character', () {
      final r = fed('\x1b[?7labcdefghijklmnopqrsＣ', width: 20);
      expect(r.t.lineText(0), 'abcdefghijklmnopqrs');
      expect(r.cursor, (19, 0));
      expect(r.t.wrapPending, isFalse);
      // narrow text goes on at the last column
      r.feed('x');
      expect(r.t.lineText(0), 'abcdefghijklmnopqrsx');
    });

    test('with a wrap pending it is dropped, the pending wrap cleared', () {
      final r = fed('\x1b[?7labcdeＣ', width: 5);
      expect(r.t.lineText(0), 'abcde');
      expect(r.t.wrapPending, isFalse);
      expect(r.cursor, (4, 0));
    });

    test('a cluster that grows to two columns there blanks its cell', () {
      final r = fed(
        '\x1b[?7labc\u{1F1FA}',
        width: 4,
        mode: TextMode.graphemes,
      )..feed('\u{1F1F8}');
      expect(r.t.lineText(0), 'abc');
      expect(r.t.wrapPending, isFalse);
    });

    test('REP of a wide glyph at the last column prints nothing', () {
      final r = fed('\x1b[?7laＣＣ\x1b[3b', width: 4);
      expect(r.t.lineText(0), 'aＣ');
    });
  });

  group('zero-width format characters', () {
    // text -> the cell text of column 0, as libghostty-vt and
    // alacritty_terminal both give it
    final cases = {
      'B​‍': 'B​‍', // a second one after a kept one
      'g﻿̂': 'g﻿̂', // a mark after a kept one
      'x​̂': 'x​̂',
      'a‭': 'a‭', // bidi controls
      '檞‭': '檞‭',
      'a‪‫‬‮': 'a‪‫‬‮',
      'a⁠⁦⁯‎‏￹': 'a⁠⁦⁯‎‏￹',
      'a​‍̂﻿': 'a​‍̂﻿',
    };
    for (final mode in [TextMode.legacy, TextMode.graphemes]) {
      cases.forEach((text, cell) {
        test(
          '${text.runes.map((c) => c.toRadixString(16)).join(' ')} $mode',
          () {
            // in one write, as bytes, and a character at a time
            final whole = fed(text, mode: mode);
            expect(whole.t.cellText(0, 0), cell);
            expect(whole.t.cellText(1, 0).trim(), isEmpty);
            expect(whole.cursor.$1, text.startsWith('檞') ? 2 : 1);
            final pieces = fed('', mode: mode);
            for (final c in text.runes) {
              pieces.feed(String.fromCharCode(c));
            }
            expect(pieces.t.cellText(0, 0), cell);
            expect(pieces.cursor, whole.cursor);
          },
        );
      });
    }

    test('U+2028 and U+2029 take no cell and nothing joins them, as xterm', () {
      // xterm's width table has them as unassigned: not printed
      final r = fed('a ̂');
      expect(r.t.cellText(0, 0), 'a');
      expect(r.cursor, (1, 0));
    });
  });
}
