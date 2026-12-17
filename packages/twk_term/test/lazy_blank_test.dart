// A line cleared in the default style is not written out at once: a recycled
// line of text (more than TerminalLine.lazyMin columns used) keeps its old
// cells, marked stale, until something reads them (the `words` getter writes
// the blanks first) or the print loop overwrites them from column 0 and
// blanks only what its text did not cover. These tests read a lazily
// cleared line through every reader, the first reader of the line each
// time, and print over it from column 0 covering all, part and none of the
// stale extent, each against what an eagerly cleared line shows.
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_term/twk_term.dart';

const width = 40;
const height = 6;

TerminalEmulator term({int scrollback = 100}) =>
    TerminalEmulator(width: width, height: height)
      ..scrollbackLimit = scrollback;

/// A recycled line the emulator's ways make: row 0 written full of `Z`, then
/// cleared by EL 2 (`el`), by a line feed that scrolls a region of rows 0
/// to 2 (`region`, row 2 gets the blank line), or by a whole-screen scroll
/// with no scrollback that recycles the top line to the bottom (`screen`),
/// all in one `feed` with [tail] after them: in debug mode a `feed` ends
/// with the invariants check, which reads (and so writes out) every line.
/// `direct` is a line cleared by `TerminalLine.clear` after the `feed`, so
/// that nothing has read it. Returns the emulator and the blank row.
(TerminalEmulator, int) recycled(String how, [String tail = '']) {
  final t = term(scrollback: how == 'screen' ? 0 : 100);
  switch (how) {
    case 'el':
      t.feedText('\x1b[1;1H${'Z' * width}\x1b[2K$tail');
      return (t, 0);
    case 'direct':
      t.feedText('\x1b[1;1H${'Z' * width}');
      t.line(0).clear(StyleId.base);
      t.feedText(tail);
      return (t, 0);
    case 'region':
      // rows 0..2 turned by a line feed at row 2: the old row 0 comes
      // round to row 2, blanked
      t.feedText(
        '\x1b[1;3r\x1b[1;1H${'Z' * width}\x1b[3;1H\n\x1b[3;1H$tail',
      );
      return (t, 2);
    case 'screen':
      t.feedText('\x1b[1;1H${'Z' * width}\x1b[$height;1H\n$tail');
      return (t, height - 1);
  }
  throw ArgumentError(how);
}

const hows = ['direct', 'el', 'region', 'screen'];

/// The readers of a line. Each is given a fresh emulator and reads the line
/// first; it returns what it saw, the same as for the eager blank line.
final readers = <String, Object? Function(TerminalEmulator t, int y)>{
  'lineText': (t, y) => t.lineText(y),
  'cellAt': (t, y) => [for (var x = 0; x < width; x++) t.cellAt(x, y)],
  'cellText': (t, y) => [for (var x = 0; x < width; x++) t.cellText(x, y)],
  'styleAt': (t, y) => [for (var x = 0; x < width; x++) t.styleAt(x, y).value],
  'text': (t, y) => t.text,
  'glyphAt': (t, y) => [for (var x = 0; x < width; x++) t.line(y).glyphAt(x)],
  'words': (t, y) => t.line(y).words.toList(),
  'contentWidth': (t, y) => t.line(y).contentWidth,
  'debugUsedHolds': (t, y) => t.line(y).debugUsedHolds,
  'debugAssertInvariants': (t, y) => t.debugAssertInvariants(),
  'wrapped': (t, y) => t.line(y).wrapped,
  'width': (t, y) => t.line(y).width,
};

void main() {
  final blank = TerminalLine(width);
  final blankWords = blank.words.toList();

  group('every reader of a lazily cleared line, first', () {
    for (final how in hows) {
      for (final r in readers.entries) {
        test('$how: ${r.key}', () {
          final (t, y) = recycled(how);
          final got = r.value(t, y);
          final (e, ey) = recycled(how);
          // the eager line: written out by reading it, then read again
          e.line(ey).words;
          expect(got, r.value(e, ey));
          if (r.key == 'words') {
            expect(got, blankWords);
          }
          if (r.key == 'lineText') {
            expect(got, '');
          }
          if (r.key == 'debugUsedHolds') {
            expect(got, isTrue);
          }
        });
      }
    }

    test('erase of a part, resize and paint read the blanks too', () {
      for (final op in [
        (TerminalEmulator t, int y) => t.line(y).erase(3, 9, StyleId.base),
        (TerminalEmulator t, int y) =>
            t.line(y).resize(width + 9, StyleId.base),
        (TerminalEmulator t, int y) =>
            t.line(y).resize(width - 9, StyleId.base),
        (TerminalEmulator t, int y) => t.resize(width - 7, height),
        (TerminalEmulator t, int y) => t.resize(width + 7, height),
        (TerminalEmulator t, int y) => t.feedText('\x1b[${y + 1};5H\x1b[5@'),
        (TerminalEmulator t, int y) => t.feedText('\x1b[${y + 1};5H\x1b[5P'),
        (TerminalEmulator t, int y) => t.feedText('\x1b[${y + 1};5H\x1b[5X'),
        (TerminalEmulator t, int y) => t.feedText('\x1b[${y + 1};5H\x1b[K'),
        (TerminalEmulator t, int y) => t.feedText('\x1b[${y + 1};5H\x1b[1K'),
        (TerminalEmulator t, int y) => t.feedText('\x1b#8'),
      ]) {
        for (final how in hows) {
          final (t, y) = recycled(how);
          op(t, y);
          final (e, ey) = recycled(how);
          e.line(ey).words; // written out first
          op(e, ey);
          expect(t.text, e.text);
          for (var r = 0; r < t.height; r++) {
            expect(t.line(r).words.toList(), e.line(r).words.toList());
          }
        }
      }
    });

    test('a scrolled-off lazily cleared line reaches the scrollback blank', () {
      final t = term()
        ..feedText('\x1b[1;1H${'Q' * width}\x1b[2K\x1b[$height;1H\n\n');
      expect(t.scrollbackLength, 2);
      final l = t.scrollbackLine(0);
      expect(l.text(t.glyphs), '');
      expect(l.words.toList(), blankWords);
      expect(t.scrollbackLine(1).text(t.glyphs), '');
    });
  });

  group('text printed over a stale line from column 0', () {
    for (final how in hows) {
      for (final n in [1, 7, 16, 17, 39, 40]) {
        test('$how: $n columns of a $width-column stale extent', () {
          final text = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMN'.substring(
            0,
            n,
          );
          final y = how == 'region' ? 2 : (how == 'screen' ? height - 1 : 0);
          final (t, _) = recycled(how, '\x1b[${y + 1};1H$text');
          expect(t.lineText(y), text);
          final words = t.line(y).words;
          for (var x = n; x < width; x++) {
            expect(words[x], blankWords[x], reason: 'column $x');
          }
          expect(t.line(y).debugUsedHolds, isTrue);
          expect(t.debugAssertInvariants(), isTrue);
        });
      }
    }

    test('text from a column other than 0 writes the stale blanks out', () {
      for (final x0 in [1, 5, 20, 37]) {
        final (t, y) = recycled('el', '\x1b[1;${x0 + 1}Hhi');
        final words = t.line(y).words;
        for (var x = 0; x < width; x++) {
          if (x < x0 || x >= x0 + 2 && x < width) {
            expect(words[x], blankWords[x], reason: 'x0 $x0 column $x');
          }
        }
        expect(t.lineText(y), '${' ' * x0}hi');
      }
    });

    test('text in two pieces, the second continuing the first', () {
      final (t, y) = recycled('el', '\x1b[1;1Hab');
      t.feedText('cd');
      expect(t.lineText(y), 'abcd');
      expect(t.line(y).debugUsedHolds, isTrue);
      expect(
        t.line(y).words.sublist(4).every((w) => w == blankWords[0]),
        isTrue,
      );
    });

    test('a styled text over it, wide glyphs, a wrap', () {
      final (t, y) = recycled('el', '\x1b[1;1H\x1b[31m中文x');
      expect(t.lineText(y), '中文x');
      expect(t.line(y).debugUsedHolds, isTrue);
      expect(t.line(y).words[5], blankWords[5]);
      // the line cleared again and a full line written: nothing left over
      t.feedText('\x1b[2K\x1b[${y + 1};1H${'w' * (width + 3)}');
      expect(t.lineText(y), 'w' * width);
      expect(t.lineText(y + 1), 'www');
    });
  });

  group('TerminalLine alone', () {
    test('a new line of more than lazyMin columns reads blank', () {
      for (final w in [1, 16, 17, 64, 200]) {
        expect(TerminalLine(w).words, everyElement(blankWords[0]));
      }
    });

    test('clear of a written line reads blank, in whichever order', () {
      final line = TerminalLine(width)..touch(width);
      line.words.fillRange(0, width, 0x41);
      line.clear(StyleId.base);
      expect(line.used, 0);
      expect(line.contentWidth, 0);
      expect(line.words, orderedEquals(blankWords));
      // a second clear of the cleared line, then a write, then a read
      line
        ..clear(StyleId.base)
        ..words[3] = 0x42
        ..touch(4);
      expect(line.contentWidth, 4);
      expect(line.words.sublist(4), everyElement(blankWords[0]));
    });

    test('a clear in a style is eager', () {
      final line = TerminalLine(width)..touch(width);
      line.words.fillRange(0, width, 0x41);
      line
        ..clear(StyleId.base)
        ..clear(const StyleId(1));
      expect(line.used, width);
      expect(line.words.toSet().length, 1);
      expect(line.styleAt(0), 1);
    });

    test('words replaced after a clear are not blanked over', () {
      final line = TerminalLine(width)..touch(width);
      line.words.fillRange(0, width, 0x41);
      line.clear(StyleId.base);
      final fresh = Uint64List(width)..fillRange(0, width, 0x43);
      line.words = fresh;
      expect(line.words, same(fresh));
      expect(line.words, everyElement(0x43));
    });
  });

  group('CR LF in one chunk is a CR then an LF', () {
    // the print loop takes the pair in one turn; fed a byte at a time, each
    // control goes by itself
    String dump(TerminalEmulator t) {
      final b = StringBuffer('${t.cursorX},${t.cursorY},${t.scrollbackLength}');
      for (var i = 0; i < t.scrollbackLength; i++) {
        b.write('|${t.scrollbackLine(i).wrapped}');
      }
      for (var y = 0; y < height; y++) {
        b.write('|${t.lineText(y)}/${t.line(y).wrapped}/${t.line(y).used}');
      }
      return b.toString();
    }

    final setups = {
      'top': '',
      'bottom': '\x1b[$height;1H',
      'margin bottom': '\x1b[1;3r\x1b[3;1H',
      'inside margins': '\x1b[1;3r\x1b[2;1H',
      'below margins': '\x1b[1;3r\x1b[5;1H',
      'newline mode': '\x1b[20h\x1b[$height;1H',
      'pending wrap': '\x1b[$height;1H${'w' * width}',
      'no autowrap': '\x1b[?7l\x1b[$height;1H${'w' * width}',
    };
    final streams = [
      'a\r\nb\r\nc',
      'a\r\n',
      '\r\n\r\nz',
      'ab\r\r\ncd\n\r\nef\r',
      'x\r\n${'Y' * 20}\r\nq\r\n',
    ];
    for (final e in setups.entries) {
      for (final text in streams) {
        test(
          '${e.key}: ${text.replaceAll('\r', r'\r').replaceAll('\n', r'\n')}',
          () {
            final whole = term()..feedText('${e.value}$text');
            final bytes = term()..feedText(e.value);
            for (final c in text.split('')) {
              bytes.feedText(c);
            }
            expect(dump(whole), dump(bytes));
          },
        );
      }
    }
  });
}
