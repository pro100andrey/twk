import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart' show TextMode;
import 'package:twk_term/emulator.dart';
import 'package:twk_web/src/terminal/input/selection.dart';

TerminalEmulator emulator({int width = 20, int height = 5, int limit = 100}) =>
    TerminalEmulator(
      width: width,
      height: height,
      scrollbackLimit: limit,
      textMode: TextMode.graphemes,
    );

/// The absolute row of screen row [y].
int abs(TerminalEmulator em, int y) => em.screenAbsoluteRow + y;

void main() {
  group('copy', () {
    test(
      'a drag over rows takes the cells, the blanks at line ends trimmed',
      () {
        final em = emulator()..feedText('hello   \r\nworld\r\nlast');
        final s = CellSelection(em)
          ..start(abs(em, 0), 2)
          ..extend(abs(em, 1), 3);
        expect(s.active, isTrue);
        expect(s.text(), 'llo\nworl');
      },
    );

    test('a press without motion selects nothing', () {
      final em = emulator()..feedText('hello');
      final s = CellSelection(em)..start(abs(em, 0), 2);
      expect(s.active, isFalse);
      expect(s.text(), '');
    });

    test('a head before the anchor is the same selection', () {
      final em = emulator()..feedText('hello world');
      final s = CellSelection(em)
        ..start(abs(em, 0), 8)
        ..extend(abs(em, 0), 6);
      expect(s.text(), 'wor');
    });

    test('a wide glyph is copied once, whichever half the drag ends on', () {
      final em = emulator()..feedText('a日本b');
      // cells: a 日(1,2) 本(3,4) b(5)
      final s = CellSelection(em)
        ..start(abs(em, 0), 2) // the trailing half of 日
        ..extend(abs(em, 0), 3); // the leading half of 本
      expect(s.text(), '日本');
      final t = CellSelection(em)
        ..start(abs(em, 0), 0)
        ..extend(abs(em, 0), 1);
      expect(t.text(), 'a日', reason: 'the leading half takes the whole');
    });

    test('a combining mark and an emoji sequence are one glyph', () {
      final em = emulator()..feedText('éx 👨‍👩‍👧 y');
      final s = CellSelection(em)
        ..start(abs(em, 0), 0)
        ..extend(abs(em, 0), 6);
      expect(s.text(), 'éx 👨‍👩‍👧 y');
    });

    test('soft-wrapped lines are joined, hard breaks kept', () {
      final em = emulator(width: 10)
        ..feedText('abcdefghijklmnopqrstuvwxy\r\nnext');
      // rows: abcdefghij / klmnopqrst / uvwxy / next
      final s = CellSelection(em)
        ..start(abs(em, 0), 5)
        ..extend(abs(em, 3), 1);
      expect(s.text(), 'fghijklmnopqrstuvwxy\nne');
    });

    test('a wrapped line keeps the blanks that are text', () {
      final em = emulator(width: 5)..feedText('ab   cd');
      final s = CellSelection(em)
        ..start(abs(em, 0), 0)
        ..extend(abs(em, 1), 1);
      expect(s.text(), 'ab   cd');
    });

    test('the blank before a wide glyph that did not fit is not text', () {
      final em = emulator(width: 5)..feedText('abcd日x');
      // abcd + a blank (the 日 did not fit), then 日x on the next row
      final s = CellSelection(em)
        ..start(abs(em, 0), 0)
        ..extend(abs(em, 1), 2);
      expect(s.text(), 'abcd日x');
    });

    test('a rectangle takes its columns of each row', () {
      final em = emulator()..feedText('abcdef\r\nghijkl\r\nmnopqr');
      final s = CellSelection(em)
        ..start(abs(em, 0), 1, mode: SelectionMode.rectangle)
        ..extend(abs(em, 2), 3);
      expect(s.text(), 'bcd\nhij\nnop');
      expect(s.spans(abs(em, 0), 5, 20), [
        (y: 0, x0: 1, x1: 4),
        (y: 1, x0: 1, x1: 4),
        (y: 2, x0: 1, x1: 4),
      ]);
    });

    test('a rectangle across a wide glyph takes it whole', () {
      final em = emulator()..feedText('a日b\r\nxxxx');
      final s = CellSelection(em)
        ..start(abs(em, 0), 2, mode: SelectionMode.rectangle)
        ..extend(abs(em, 1), 2);
      expect(s.text(), '日\nxx', reason: 'columns 1 and 2, the glyph whole');
    });
  });

  group('words and lines', () {
    test('a double click takes the word, its separators end it', () {
      final em = emulator()..feedText('foo (bar_baz) qux');
      final s = CellSelection(em)
        ..start(abs(em, 0), 7, mode: SelectionMode.word);
      expect(s.text(), 'bar_baz');
      final b = CellSelection(em)
        ..start(abs(em, 0), 3, mode: SelectionMode.word);
      expect(b.text(), ' ', reason: 'a blank is a run of blanks');
    });

    test('dragging after a double click grows by words', () {
      final em = emulator()..feedText('one two three');
      final s = CellSelection(em)
        ..start(abs(em, 0), 5, mode: SelectionMode.word)
        ..extend(abs(em, 0), 9);
      expect(s.text(), 'two three');
      s.extend(abs(em, 0), 0);
      expect(s.text(), 'one two');
    });

    test('a word follows a soft wrap', () {
      final em = emulator(width: 8)..feedText('say abcdefghijkl ok');
      // say abcd / efghijkl / ok -> the word runs over the break
      final s = CellSelection(em)
        ..start(abs(em, 0), 5, mode: SelectionMode.word);
      expect(s.text(), 'abcdefghijkl');
    });

    test('a wide glyph is a word character', () {
      final em = emulator()..feedText('a 日本語 b');
      final s = CellSelection(em)
        ..start(abs(em, 0), 3, mode: SelectionMode.word);
      expect(s.text(), '日本語');
    });

    test('a triple click takes the whole line, wrapped rows with it', () {
      final em = emulator(width: 6)..feedText('abcdefghijklmn\r\nsecond');
      final s = CellSelection(em)
        ..start(abs(em, 1), 2, mode: SelectionMode.line);
      expect(s.text(), 'abcdefghijklmn');
      expect(s.spans(abs(em, 0), 5, 6), [
        (y: 0, x0: 0, x1: 6),
        (y: 1, x0: 0, x1: 6),
        (y: 2, x0: 0, x1: 6),
      ]);
    });

    test('select all takes the scrollback and the screen', () {
      final em = emulator(height: 3)..feedText('1\r\n2\r\n3\r\n4\r\n5');
      final s = CellSelection(em)..selectAll();
      expect(s.text(), '1\n2\n3\n4\n5');
    });
  });

  group('over time', () {
    test('rows keep their number while output scrolls them away', () {
      final em = emulator(height: 3)..feedText('one\r\ntwo\r\nthree');
      final s = CellSelection(em)
        ..start(abs(em, 0), 0)
        ..extend(abs(em, 1), 2);
      expect(s.text(), 'one\ntwo');
      em.feedText('\r\nfour\r\nfive');
      expect(em.scrollbackLength, 2);
      expect(s.validate(), isFalse, reason: 'scrolled, not written over');
      expect(s.text(), 'one\ntwo');
      // the viewport shows it further up
      expect(s.spans(em.firstAbsoluteRow, 5, 20), [
        (y: 0, x0: 0, x1: 20),
        (y: 1, x0: 0, x1: 3),
      ]);
    });

    test('output that changes a selected cell clears it', () {
      final em = emulator()..feedText('one\r\ntwo\r\nthree');
      final s = CellSelection(em)
        ..start(abs(em, 0), 0)
        ..extend(abs(em, 1), 2);
      em.feedText('\x1b[4;1Hbelow');
      expect(s.validate(), isFalse, reason: 'another row');
      em.feedText('\x1b[2;1HX');
      expect(s.validate(), isTrue);
      expect(s.active, isFalse);
      expect(s.text(), '');
    });

    test('a resize and the other screen clear it', () {
      final em = emulator()..feedText('one\r\ntwo');
      final s = CellSelection(em)
        ..start(abs(em, 0), 0)
        ..extend(abs(em, 1), 2);
      em.resize(10, 5);
      expect(s.validate(), isTrue);
      final t = CellSelection(em)
        ..start(abs(em, 0), 0)
        ..extend(abs(em, 0), 2);
      em.feedText('\x1b[?1049h');
      expect(t.validate(), isTrue);
    });

    test('a selection of lines the scrollback dropped is cleared', () {
      final em = emulator(height: 2, limit: 2)..feedText('a\r\nb\r\nc');
      final s = CellSelection(em)
        ..start(em.firstAbsoluteRow, 0)
        ..extend(em.screenAbsoluteRow, 0);
      em.feedText('\r\nd\r\ne\r\nf');
      expect(s.validate(), isTrue);
    });

    test('the cursor and blink alone do not clear it', () {
      final em = emulator()..feedText('one\r\ntwo');
      final s = CellSelection(em)
        ..start(abs(em, 0), 0)
        ..extend(abs(em, 0), 2);
      em.feedText('\x1b[1;1H\x1b[?25l');
      expect(s.validate(), isFalse);
      expect(s.active, isTrue);
    });
  });

  test('spans of a drag over rows', () {
    final em = emulator()..feedText('abc\r\ndef\r\nghi');
    final s = CellSelection(em)
      ..start(abs(em, 0), 1)
      ..extend(abs(em, 2), 1);
    expect(s.spans(abs(em, 0), 5, 20), [
      (y: 0, x0: 1, x1: 20),
      (y: 1, x0: 0, x1: 20),
      (y: 2, x0: 0, x1: 2),
    ]);
    // the viewport scrolled one row up
    expect(s.spans(abs(em, -1), 5, 20).first.y, 1);
  });
}
