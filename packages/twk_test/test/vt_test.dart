// The emulator's screen, cursor and SGR as the bytes fed to it leave them,
// and the errors it reports for what a terminal would show wrong.
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart' show Attr, Color;
import 'package:twk_test/vt.dart';

void main() {
  test('printed text goes into the cells with the style SGR set, and CUP '
      'moves the cursor', () {
    final vt = Vt(20, 2)
      ..feed(utf8.encode('\x1b[1;31mhi\x1b[0m\x1b[2;3Hthere'));
    expect(vt.lines, ['hi', '  there']);
    expect(vt.cell(0, 0).attrs, Attr.bold);
    expect(vt.cell(0, 0).fg, Color.red.value);
    expect(vt.cell(2, 0).fg, 0);
    expect((vt.cx, vt.cy), (7, 1));
    expect(vt.dump(), '${'hi'.padRight(20)}\n${'  there'.padRight(20)}');
  });

  test("a cell's colors as Color: the default, an entry of the palette, "
      "one of 24 bits, and the underline's", () {
    final vt = Vt(3, 1)
      ..feed(utf8.encode('a\x1b[31;48;2;1;2;3;58:5:200mb\x1b[0m'));
    final plain = vt.cell(0, 0);
    expect(plain.fgColor, Color.defaultColor);
    expect(plain.bgColor, Color.defaultColor);
    expect(plain.ulColor, Color.defaultColor);
    final styled = vt.cell(1, 0);
    expect(styled.fgColor, Color.red);
    expect(styled.bgColor, const Color.rgb(1, 2, 3));
    expect(styled.ulColor, const Color.indexed(200));
  });

  test('a sequence cut off at the end of what is fed waits for the rest', () {
    final vt = Vt(10, 1)
      ..feed(utf8.encode('a\x1b[3'))
      ..feed(utf8.encode('1mb'));
    expect(vt.lines, ['ab']);
    expect(vt.cell(1, 0).fg, Color.red.value);
    expect(vt.errors, isEmpty);
  });

  test('a UTF-8 character cut off at the end of what is fed waits for the '
      'rest, with strict off as well', () {
    final bytes = utf8.encode('é€😀');
    for (final strict in [true, false]) {
      final vt = Vt(10, 1, strict: strict);
      for (final b in bytes) {
        vt.feed([b]);
      }
      expect(vt.lines, ['é€😀']);
      expect(vt.errors, isEmpty);
    }
  });

  test('a byte no UTF-8 character starts with is an error at once, not '
      'held for the next feed', () {
    final vt = Vt(10, 1, strict: false)..feed([0x61, 0xFF]);
    expect(vt.lines.single, startsWith('a\uFFFD'));
    expect(vt.errors, [startsWith('invalid UTF-8')]);
    expect(() => Vt(10, 1).feed([0x61, 0xC0]), throwsStateError);
  });

  test('a private mode set of several modes sets each; foreign input is '
      'dropped into errors with strict off, never thrown', () {
    final vt = Vt(10, 1, strict: false)
      ..feed(utf8.encode('\x1b[?1000;1006h\x1b[?1016h\x1b[?25;7l'))
      ..feed(utf8.encode('\x1b[38;2;1mx\x1b[38;5mx\x1b[?x;1000hy\x1b[?1;;h'));
    expect(vt.cursorVisible, isFalse);
    expect(vt.autowrap, isFalse);
    expect(vt.errors, hasLength(greaterThanOrEqualTo(4)));
    expect(vt.errors, isNot(contains('unsupported private mode 1000')));
    expect(vt.errors, isNot(contains('unsupported private mode 1016')));
    expect(() => Vt(10, 1).feed(utf8.encode('\x1b[38;5m')), throwsStateError);
  });

  test('a raw control byte is an error, thrown when strict', () {
    expect(() => Vt(10, 1).feed([0x61, 0x07]), throwsStateError);
    final vt = Vt(10, 1, strict: false)..feed([0x61, 0x07, 0x62]);
    expect(vt.errors, ['raw control byte 0x7']);
    expect(vt.lines, ['ab']);
  });

  test('LF moves the cursor down, keeping its column; an error where not '
      'allowed', () {
    final lf = Vt(10, 2)..feed(utf8.encode('a\nb'));
    expect(lf.lines, ['a', ' b']);
    final vt = Vt(10, 2, strict: false, allowLineFeed: false)
      ..feed(utf8.encode('a\nb'));
    expect(vt.errors, ['raw control byte 0xa']);
  });

  test('allowScrollingLineFeed off: an LF that scrolls, or stays on the '
      'last row below the margins, is an error and is carried out', () {
    final vt = Vt(10, 2, strict: false, allowScrollingLineFeed: false)
      ..feed(utf8.encode('a\nb\nc'));
    expect(vt.errors, ['line feed scrolled']);
    expect(vt.lines, [' b', '  c']);
    final below = Vt(10, 3, strict: false, allowScrollingLineFeed: false)
      ..feed(utf8.encode('\x1b[1;2r\x1b[3;1Ha\n'));
    expect(below.errors, ['line feed at the last row']);
    final down = Vt(10, 2, allowScrollingLineFeed: false)
      ..feed(utf8.encode('a\nb'));
    expect(down.errors, isEmpty);
  });

  test('onlcr: an LF returns to the first column, on the alternate screen '
      'too', () {
    final vt = Vt(10, 3, onlcr: true)..feed(utf8.encode('\x1b[?1049ha\nb'));
    expect(vt.lines, ['a', 'b', '']);
    expect(vt.errors, isEmpty);
  });

  test('a print past the last column wraps, which is an error', () {
    final vt = Vt(3, 2, strict: false)..feed(utf8.encode('abcd'));
    expect(vt.errors, ['print after last column wrapped']);
    expect(vt.printWraps, 1);
    expect(vt.lines, ['abc', 'd']);
  });
}
