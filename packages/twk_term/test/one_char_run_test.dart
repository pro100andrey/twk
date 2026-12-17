// A single character before an ESC or the end of the chunk (the mark of a
// cursor-addressed UI) is written by `_printOne`, not by the loop of
// `_printAscii`. Each edge of that path is held to what the character-wise
// way gives (the expected screens below are what the loop writes), and to a
// reference run: the same text fed with a no-op sequence after each
// character that cannot be a run (so every character goes through the fast
// path) against the text fed whole.
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_term/twk_term.dart';

TerminalEmulator term({int width = 6, int height = 3, int scrollback = 0}) =>
    TerminalEmulator(width: width, height: height)
      ..scrollbackLimit = scrollback;

String screen(TerminalEmulator t) => [
  for (var y = 0; y < t.height; y++)
    [for (var x = 0; x < t.width; x++) t.cellText(x, y)]
        .map((c) => c.trim().isEmpty ? '.' : c)
        .join(),
].join('/');

String where(TerminalEmulator t) =>
    '${t.cursorX},${t.cursorY}${t.wrapPending ? 'w' : ''}';

void main() {
  test('a character in the middle of a row', () {
    final t = term()..feedText('\x1b[2;3Hx\x1b[1;1Hy\x1b[m');
    expect(screen(t), 'y...../..x.../......');
    expect(where(t), '1,0');
  });

  test('at the end of the chunk, with no ESC after it', () {
    final t = term()..feedText('\x1b[2;3Hx');
    expect(screen(t), '....../..x.../......');
    expect(where(t), '3,1');
  });

  test('in the last column: the wrap is pending, the next character wraps', () {
    final t = term()..feedText('\x1b[1;6Hx\x1b[m');
    expect(screen(t), '.....x/....../......');
    expect(where(t), '5,0w');
    t.feedText('y\x1b[m');
    expect(screen(t), '.....x/y...../......');
    expect(where(t), '1,1');
  });

  test('with a wrap pending, the loop wraps before the character', () {
    final t = term()..feedText('\x1b[1;6Hx\x1b[1;6Hy\x1b[m');
    expect(screen(t), '.....y/....../......');
    expect(where(t), '5,0w');
    t.feedText('\x1b[1;6Hq');
    expect(where(t), '5,0w');
    final u = term()..feedText('\x1b[1;6Hx\x1b[ma\x1b[m');
    expect(screen(u), '.....x/a...../......');
    expect(where(u), '1,1');
  });

  test('last column with autowrap off: the next character overwrites it', () {
    final t = term()..feedText('\x1b[?7l\x1b[1;6Hx\x1b[my\x1b[m');
    expect(screen(t), '.....y/....../......');
    expect(where(t), '5,0w');
  });

  test('insert mode goes the general way', () {
    final t = term()..feedText('abc\x1b[4h\x1b[1;2Hx\x1b[m');
    expect(screen(t), 'axbc../....../......');
    expect(where(t), '2,0');
  });

  test('a charset that is not ASCII maps the character', () {
    final t = term()..feedText('\x1b(0\x1b[2;2Hq\x1b[m\x1b(Bq\x1b[m');
    expect(screen(t), '....../.─q.../......');
  });

  test('the pen styles it', () {
    final t = term()..feedText('\x1b[31m\x1b[1;2Hx\x1b[m\x1b[1;4Hy\x1b[m');
    expect(t.styles.fgOf(t.styleAt(1, 0)), isNot(Color.defaultColor));
    expect(t.styles.fgOf(t.styleAt(3, 0)), Color.defaultColor);
  });

  group('a wide glyph under the cursor', () {
    test('on its right half: the left half goes blank', () {
      final t = term()..feedText('\x1b[1;2H中\x1b[1;3Hx\x1b[m');
      expect(screen(t), '..x.../....../......');
      expect(t.cellText(1, 0).trim(), isEmpty);
      expect(t.cellText(2, 0), 'x');
    });

    test('on its left half: the right half goes blank', () {
      final t = term()..feedText('\x1b[1;2H中\x1b[1;2Hx\x1b[m');
      expect(t.cellText(1, 0), 'x');
      expect(t.cellText(2, 0).trim(), isEmpty);
      expect(where(t), '2,0');
      // the blank is a cell of its own: a glyph after it does not join it
      t.feedText('y\x1b[m');
      expect(screen(t), '.xy.../....../......');
    });
  });

  test('a lazily blanked line shows only the character', () {
    // fill the screen, then scroll the filled top line out (no scrollback
    // keeps it): the line the cursor reaches is the recycled one, stale
    final t = term(width: 40)
      ..feedText('${'Z' * 40}\r\n${'Z' * 40}\r\n${'Z' * 40}\r\n')
      ..feedText('\x1b[3;5Hx\x1b[m');
    expect(screen(t).split('/')[2], '....x${'.' * 35}');
    expect(where(t), '5,2');
    final u = term(width: 40)
      ..feedText('${'Z' * 40}\r\n${'Z' * 40}\r\n${'Z' * 40}\r\n')
      ..feedText('\x1b[3;1Hx\x1b[m');
    expect(screen(u).split('/')[2], 'x${'.' * 39}');
  });

  test('a glyph that joins what follows is left to the general path', () {
    // a Prepend (U+0600) before: the character goes with it
    final t = term(width: 8)
      ..segmenter.mode = TextMode.graphemes
      ..feedText('؀\x1b[mx\x1b[m');
    final one = term(width: 8)
      ..segmenter.mode = TextMode.graphemes
      ..feed(utf8.encode('؀x'));
    expect(screen(t), screen(one));
    expect(where(t), where(one));
  });

  test('every character through the fast path equals the whole text', () {
    const text = 'the quick brown fox jumps over the lazy dog 0123456789';
    for (final width in [5, 6, 7, 20]) {
      final whole = term(width: width, height: 12)..feedText(text);
      final bits = term(width: width, height: 12);
      for (final c in text.split('')) {
        bits.feed(Uint8List.fromList([c.codeUnitAt(0), 0x1B, 0x5B, 0x6D]));
      }
      expect(screen(bits), screen(whole), reason: 'width $width');
      expect(where(bits), where(whole), reason: 'width $width');
    }
  });
}
