// A terminal line keeps each cell in one 64-bit word, the glyph word in the
// low half and the style id in the high half: the accessors, the edits that
// must keep the style half, the rewrapping of lines and the painting of a
// line in runs of one style.
import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_term/src/emulator/buffer.dart' show reflow;
import 'package:twk_term/twk_term.dart';

void main() {
  final styles = StyleTable();
  final red = styles.style(fg: Color.red);
  final blue = styles.style(fg: Color.blue);

  test('a cell is its glyph word below and its style id above', () {
    final w = cellWord(0x41 | kWide, 0x1234);
    expect(w & kGlyphWord, 0x41 | kWide);
    expect(w & kStyleWord, 0x1234 << 32);
    expect(w >>> 32, 0x1234);
    // a style id of the top bit still reads back unsigned
    expect(cellWord(kBlank, 0x7FFFFFFF) >>> 32, 0x7FFFFFFF);
    final line = TerminalLine(3, red);
    expect(line.words[0], cellWord(kBlank, red.value));
    expect(line.glyphAt(1), kBlank);
    expect(line.styleAt(2), red.value);
    line.words[1] = cellWord(0x42, blue.value);
    line.setGlyph(1, 0x43);
    expect((line.glyphAt(1), line.styleAt(1)), (0x43, blue.value));
    expect(line.styleAt(0), red.value, reason: 'the others untouched');
  });

  test('a blank in the default style is the word kBlank', () {
    final line = TerminalLine(4);
    expect(line.words, everyElement(kBlank));
    expect(line.contentWidth, 0);
    line.words[2] = cellWord(kBlank, blue.value);
    expect(line.contentWidth, 3, reason: 'a styled blank is content');
    line.erase(0, 4, StyleId.base);
    expect(line.words, everyElement(kBlank));
  });

  test('erase, resize and breakWide keep and give the style half', () {
    final line = TerminalLine(6, red);
    line.words[1] = cellWord(0x4E2D | kWide, blue.value);
    line.words[2] = cellWord(kCont, blue.value);
    line.breakWide(2);
    expect(line.glyphAt(1), kBlank);
    expect(line.glyphAt(2), kBlank);
    expect((line.styleAt(1), line.styleAt(2)), (blue.value, blue.value));
    line.erase(0, 2, red);
    expect(
      [for (var x = 0; x < 2; x++) line.styleAt(x)],
      [red.value, red.value],
    );
    line.resize(8, blue);
    expect(
      [for (var x = 6; x < 8; x++) line.styleAt(x)],
      [
        blue.value,
        blue.value,
      ],
    );
    expect(line.styleAt(0), red.value);
    // cutting through a wide glyph blanks its left half
    line.words[4] = cellWord(0x4E2D | kWide, blue.value);
    line.words[5] = cellWord(kCont, blue.value);
    line.resize(5, blue);
    expect(line.glyphAt(4), kBlank);
    expect(line.styleAt(4), blue.value);
    expect(line.width, 5);
  });

  test('rewrapping keeps each cell its style, a wide glyph both halves', () {
    final a = TerminalLine(4)..wrapped = true;
    final b = TerminalLine(4);
    for (var x = 0; x < 4; x++) {
      a.words[x] = cellWord(0x61 + x, x.isEven ? red.value : blue.value);
    }
    b.words[0] = cellWord(0x4E2D | kWide, red.value);
    b.words[1] = cellWord(kCont, red.value);
    b.words[2] = cellWord(0x7A, blue.value);
    final (out, _, _) = reflow([a, b], 3, 0, 0);
    final cells = [
      for (final l in out)
        for (var x = 0; x < l.width; x++) (l.glyphAt(x), l.styleAt(x)),
    ];
    // abc | d中 | z
    expect(out.length, 3);
    expect(cells.sublist(0, 3), [
      (0x61, red.value),
      (0x62, blue.value),
      (0x63, red.value),
    ]);
    final wide = out[1];
    expect((wide.glyphAt(0), wide.styleAt(0)), (0x64, blue.value));
    expect(wide.glyphAt(1), 0x4E2D | kWide);
    expect(wide.glyphAt(2), kCont);
    expect((wide.styleAt(1), wide.styleAt(2)), (red.value, red.value));
    expect((out[2].glyphAt(0), out[2].styleAt(0)), (0x7A, blue.value));
  });

  test('a line is painted in runs split on the style half alone', () {
    final t = TerminalEmulator(width: 8, height: 1)
      // the same glyph word under three styles, one of them a blank
      ..feedText('\x1b[31mab\x1b[34mcd\x1b[0m  \x1b[31mef');
    final canvas = Canvas(Surface(8, 1), StyleTable(), GlyphTable());
    t.paint(canvas);
    final s = canvas.surface;
    final ids = [for (var x = 0; x < 8; x++) s.styleAt(x)];
    expect(ids[0], ids[1]);
    expect(ids[2], ids[3]);
    expect(ids[1], isNot(ids[2]));
    expect(ids[4], ids[5]);
    expect(ids[6], ids[7]);
    expect(ids[6], ids[0], reason: 'the same pen, the same id');
    expect(canvas.styles.fgOf(StyleId(ids[0])), Color.red);
    expect(canvas.styles.fgOf(StyleId(ids[2])), Color.blue);
    expect(canvas.styles.fgOf(StyleId(ids[4])), Color.defaultColor);
  });
}
