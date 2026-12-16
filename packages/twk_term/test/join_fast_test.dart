// A character written after another may join it (a mark, a variation
// selector, a ZWJ sequence arriving in pieces). The emulator skips the
// look-up where nothing can join: no glyph that may join what follows has
// been printed (ASCII), or the new character is a spacing one of no break
// class of its own after a cell that does not join what follows. The screen
// must be the one of both written in one piece, which segments them whole.
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_term/twk_term.dart';

TerminalEmulator make(TextMode mode, int width) => TerminalEmulator(
  width: width,
  height: 2,
  scrollbackLimit: 0,
  textMode: mode,
);

/// What the first row shows: each cell's text, the cursor.
String shown(TerminalEmulator t) => [
  for (var x = 0; x < t.width; x++) t.cellText(x, 0),
  t.cursorX,
  t.cursorY,
].join('|');

void main() {
  // cells that do and do not join what follows
  final firsts = <String>[
    'a',
    'é',
    '中',
    '¡',
    '❤',
    '❤️',
    'क',
    'क्',
    '؀',
    'ᄀ',
    '\u{1F1E6}',
    '\u{1F468}‍',
    '\u{1F600}',
    'á',
  ];

  for (final mode in TextMode.values) {
    test('every BMP character after a cell, in two writes or one ($mode)', () {
      for (final a in firsts) {
        final split = make(mode, 8);
        final whole = make(mode, 8);
        for (var c = 0x20; c <= 0xFFFF; c++) {
          if (c >= 0xD800 && c <= 0xDFFF) {
            continue;
          }
          final b = String.fromCharCode(c);
          split
            ..feed(utf8.encode('\x1bc'))
            ..feed(utf8.encode(a))
            ..feed(utf8.encode(b));
          whole
            ..feed(utf8.encode('\x1bc'))
            ..feed(utf8.encode('$a$b'));
          if (shown(split) != shown(whole)) {
            fail(
              '$mode: ${a.runes.map((r) => r.toRadixString(16))} then '
              '${c.toRadixString(16)}: ${shown(split)} against '
              '${shown(whole)}',
            );
          }
        }
      }
    });

    test('ASCII after a glyph that joins what follows ($mode)', () {
      // a Prepend, a virama, a ZWJ and a regional indicator, then letters
      for (final a in ['؀', 'क्', '\u{1F468}‍', '\u{1F1E6}']) {
        final split = make(mode, 8)
          ..feed(utf8.encode(a))
          ..feed(utf8.encode('xyz'));
        final whole = make(mode, 8)..feed(utf8.encode('${a}xyz'));
        expect(shown(split), shown(whole), reason: a.runes.toString());
      }
    });

    test(
      'ASCII before and after any glyph that joins, one write each ($mode)',
      () {
        // the first uncertain glyph lifts the shortcut for the rest of the run
        final split = make(mode, 12);
        final whole = make(mode, 12);
        const parts = ['abc', '؀', 'd', 'é', 'f', '\u{1F600}', 'g'];
        for (final p in parts) {
          split.feed(utf8.encode(p));
        }
        whole.feed(utf8.encode(parts.join()));
        expect(shown(split), shown(whole));
      },
    );
  }
}
