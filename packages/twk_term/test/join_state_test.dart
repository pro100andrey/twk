// What the print path remembers of the glyph before (a cluster ended, a
// glyph dropped for want of room, the cells a narrow glyph in the last column
// covered) belongs to the screen it was written on: a full reset and a new
// size start over, as a new terminal does.
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_term/twk_term.dart';

TerminalEmulator make(int width, {TextMode mode = TextMode.graphemes}) =>
    TerminalEmulator(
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
  for (final mode in TextMode.values) {
    test('RIS forgets the cluster a mark ended ($mode)', () {
      // a mark with no base ends the cluster; after RIS a mark that follows
      // a cursor move joins the cell left of the cursor, as in a new terminal
      final used = make(8, mode: mode)
        ..feed(utf8.encode('́'))
        ..reset()
        ..feed(utf8.encode('\x1b[5Ć'));
      final fresh = make(8, mode: mode)..feed(utf8.encode('\x1b[5Ć'));
      expect(shown(used), shown(fresh));
    });

    test('a new size forgets the glyph dropped on a one-column screen '
        '($mode)', () {
      // the wide glyph found no room; what continues it is dropped with it
      // only on the screen that dropped it
      final used = make(1, mode: mode)
        ..feed(utf8.encode('\u{1F600}'))
        ..resize(4, 2)
        ..feed(utf8.encode('\u{1F3FD}'));
      final fresh = make(4, mode: mode)..feed(utf8.encode('\u{1F3FD}'));
      expect(shown(used), shown(fresh));
    });

    test('a new size forgets the cluster a mark ended ($mode)', () {
      final used = make(8, mode: mode)
        ..feed(utf8.encode('́'))
        ..resize(9, 2)
        ..feed(utf8.encode('\x1b[5Ć'));
      final fresh = make(9, mode: mode)..feed(utf8.encode('\x1b[5Ć'));
      expect(shown(used), shown(fresh));
    });
  }
}
