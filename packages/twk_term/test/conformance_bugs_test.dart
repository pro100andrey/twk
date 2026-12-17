import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_term/twk_term.dart';

import 'support.dart';

/// Cases the conformance oracles (xterm's source, libghostty-vt,
/// alacritty_terminal) showed twk_term to have wrong, each held at the
/// behaviour xterm has.
void main() {
  group('a wide character at the last column with autowrap off', () {
    test('is not printed, as xterm: the last cell keeps its character', () {
      final r = fed('\x1b[?7labcdefghijklmnopqrs\uFF23', width: 20);
      expect(r.t.lineText(0), 'abcdefghijklmnopqrs');
      expect(r.cursor, (19, 0));
      expect(r.t.wrapPending, isFalse);
      // narrow text goes on at the last column
      r.feed('x');
      expect(r.t.lineText(0), 'abcdefghijklmnopqrsx');
    });

    test('with a wrap pending it is dropped, the pending wrap cleared', () {
      final r = fed('\x1b[?7labcde\uFF23', width: 5);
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
      final r = fed('\x1b[?7la\uFF23\uFF23\x1b[3b', width: 4);
      expect(r.t.lineText(0), 'a\uFF23');
      // the one REP repeats is the dropped one, not the one before it
      final dropped = fed('\x1b[?7lab\uFF23\x1b[2b', width: 3);
      expect(dropped.t.lineText(0), 'ab');
    });
  });

  group('REP after a zero-width character', () {
    // xterm: lastchar is the character just printed, and REP does nothing
    // where its width is 0 (charproc.c, CASE_REP); libghostty-vt and
    // alacritty_terminal agree
    for (final mode in [TextMode.legacy, TextMode.graphemes]) {
      test('a format character repeats nothing, $mode', () {
        final r = fed('ab​\x1b[3b', mode: mode);
        expect(r.t.lineText(0), 'ab​');
        expect(r.cursor, (2, 0));
      });

      test('a combining mark repeats nothing, $mode', () {
        final r = fed('á\x1b[3b', mode: mode);
        expect(r.cursor, (1, 0));
        expect(r.t.cellText(0, 0), 'á');
      });

      test('a mark arriving in a write of its own repeats nothing, $mode', () {
        final r = fed('\u4E2D', mode: mode)
          ..feed('\u0301')
          ..feed('\x1b[2b');
        expect(r.cursor, (2, 0));
        final s = fed('e', mode: mode)
          ..feed('\u0301')
          ..feed('\x1b[2b');
        expect(s.cursor, (1, 0));
      });

      test('a printed character is repeated again after them, $mode', () {
        final r = fed('a​\x1b[2bc\x1b[2b', mode: mode);
        expect(r.cursor, (4, 0));
        expect(r.t.lineText(0), 'a​ccc');
      });
    }
  });

  group('zero-width format characters', () {
    // text -> the cell text of column 0, as libghostty-vt and
    // alacritty_terminal both give it
    final cases = {
      'B\u200B\u200D': 'B\u200B\u200D', // a second one after a kept one
      'g\uFEFF\u0302': 'g\uFEFF\u0302', // a mark after a kept one
      'x\u200B\u0302': 'x\u200B\u0302',
      'a\u202D': 'a\u202D', // bidi controls
      '\u6A9E\u202D': '\u6A9E\u202D',
      'a\u202A\u202B\u202C\u202E': 'a\u202A\u202B\u202C\u202E',
      'a\u2060\u2066\u206F\u200E\u200F\uFFF9':
          'a\u2060\u2066\u206F\u200E\u200F\uFFF9',
      'a\u200B\u200D\u0302\uFEFF': 'a\u200B\u200D\u0302\uFEFF',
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
            expect(whole.cursor.$1, text.startsWith('\u6A9E') ? 2 : 1);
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

    test(
      'a ZWJ kept in a cell does not join the regional indicator after it',
      () {
        // the ZWJ ends nothing, so the flag pairs the two after it, not the
        // one before it
        final r = fed('\u{1F1FA}', mode: TextMode.graphemes, width: 8)
          ..feed('\u200D')
          ..feed('\u{1F1EF}\u{1F1F5}');
        expect(r.t.cellText(0, 0), '\u{1F1FA}\u200D');
        expect(r.t.cellText(2, 0), '\u{1F1EF}\u{1F1F5}');
      },
    );

    test('U+2028 and U+2029 take no cell and nothing joins them, as xterm', () {
      // xterm's width table has them as unassigned: not printed
      final r = fed('a\u2028\u0302');
      expect(r.t.cellText(0, 0), 'a');
      expect(r.cursor, (1, 0));
    });
  });

  group('EL with a wrap pending', () {
    // xterm's ClearInLine ends with ResetWrap ("with the right part
    // cleared, we can't be wrapping", util.c): every EL cancels the wrap, and
    // the cursor's own cell goes with EL 0 and 2 (Alacritty keeps both)
    test(
      'EL 0 erases the last cell and the next character stays on the row',
      () {
        final r = fed(r'abcde\e[0KX', width: 5, height: 3);
        expect(r.rows, ['abcdX', '', '']);
        expect(r.t.line(0).wrapped, isFalse);
      },
    );

    test('EL 1 erases up to the last cell, as does EL 2 the row', () {
      final one = fed(r'abcde\e[1KX', width: 5, height: 3);
      expect(one.rows, ['    X', '', '']);
      final two = fed(r'abcde\e[2KX', width: 5, height: 3);
      expect(two.rows, ['    X', '', '']);
    });

    test('ECH and ED 0 do the same', () {
      expect(
        fed(r'abcde\e[XX', width: 5, height: 3).rows,
        ['abcdX', '', ''],
      );
      expect(
        fed(r'abcde\e[0JX', width: 5, height: 3).rows,
        ['abcdX', '', ''],
      );
    });
  });

  group('color scheme notifications (mode 2031)', () {
    test('DECRQM tells the state, set and reset by the program', () {
      final r = Rig()
        ..feed(r'\e[?2031$p\e[?2031h\e[?2031$p\e[?2031l\e[?2031$p');
      expect(r.takeSent(), r'\e[?2031;2$y\e[?2031;1$y\e[?2031;2$y');
    });

    test('a change of the scheme is sent while it is set, once each', () {
      final r = Rig()..feed(r'\e[?2031h');
      expect(r.takeSent(), isEmpty, reason: 'setting it tells nothing');
      r.t.colorSchemeDark = false;
      expect(r.takeSent(), r'\e[?997;2n');
      r.t.colorSchemeDark = false;
      expect(r.takeSent(), isEmpty, reason: 'no change');
      r.t.colorSchemeDark = true;
      expect(r.takeSent(), r'\e[?997;1n');
      r.feed(r'\e[?2031l');
      r.t.colorSchemeDark = false;
      expect(r.takeSent(), isEmpty, reason: 'reset');
      // the change made while it was reset is not told when it is set again
      r.feed(r'\e[?2031h');
      expect(r.takeSent(), isEmpty);
      r.feed(r'\e[?996n');
      expect(r.takeSent(), r'\e[?997;2n');
    });

    test('with no scheme set it follows the default background', () {
      final r = Rig()..feed(r'\e[?2031h');
      r.t.defaultBackground = 0xFFFFFF;
      expect(r.takeSent(), r'\e[?997;2n');
      r.t.defaultBackground = 0xF0F0F0;
      expect(r.takeSent(), isEmpty, reason: 'still light');
      r.t.defaultBackground = 0x202020;
      expect(r.takeSent(), r'\e[?997;1n');
      // a program's own OSC 11 is not the host's scheme
      r.feed(r'\e]11;#ffffff\e\');
      expect(r.takeSent(), isEmpty);
      r.feed(r'\e[?996n');
      expect(r.takeSent(), r'\e[?997;1n');
      // the host's word holds over the colors; null gives them back
      r.t.colorSchemeDark = false;
      expect(r.takeSent(), r'\e[?997;2n');
      r.t.defaultBackground = 0x000000;
      expect(r.takeSent(), isEmpty);
      r.t.colorSchemeDark = null;
      expect(r.takeSent(), r'\e[?997;1n');
    });

    test('XTSAVE and XTRESTORE keep it', () {
      final r = Rig()..feed(r'\e[?2031h\e[?2031s\e[?2031l\e[?2031r');
      expect(r.t.mode(TerminalMode.colorScheme), isTrue);
    });
  });
}
