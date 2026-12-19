// A cell is one word of Surface.words: the glyph and flags low, the style high.
import 'package:test/test.dart';
import 'package:twk_core/src/cell_words.dart';
import 'package:twk_core/src/surface.dart';

void main() {
  test('a cell word holds the glyph and flags in the low half, the style in '
      'the high half', () {
    final s = Surface(4, 2)
      ..setGlyphAt(5, 0x4E2D | kWide)
      ..setStyleAt(5, 0x1234);
    expect(s.words[5], 0x1234 << 32 | 0x4E2D | kWide);
    expect(s.glyphAt(5), 0x4E2D | kWide);
    expect(s.styleAt(5), 0x1234);
    expect(packCell(0x4E2D | kWide, 0x1234), s.words[5]);
  });

  test('setting the glyph keeps the style and setting the style keeps the '
      'glyph, and a flag never reaches the style', () {
    final s = Surface(3, 1)
      ..setStyleAt(1, 7)
      ..setGlyphAt(1, 0x41 | kUncertain | kSkip);
    expect(s.styleAt(1), 7);
    s.setStyleAt(1, 9);
    expect(s.glyphAt(1), 0x41 | kUncertain | kSkip);
    s.setGlyphAt(1, kBlank);
    expect(s.styleAt(1), 9);
    expect(s.styleAt(0), 0);
    expect(s.glyphAt(0), kBlank);
  });

  test('fillS refuses a range outside the list', () {
    final w = Surface(4, 1).words;
    expect(() => w.fillS(2, 5, 1), throwsRangeError);
    expect(() => w.fillS(3, 2, 1), throwsRangeError);
    expect(w.s(3), 0);
  });

  test('fillS sets the styles of a range and nothing else', () {
    final s = Surface(8, 1);
    for (var i = 0; i < 8; i++) {
      s.setGlyphAt(i, 0x41 + i);
    }
    s.words.fillS(2, 6, 0xFFFFFFFF);
    for (var i = 0; i < 8; i++) {
      expect(s.glyphAt(i), 0x41 + i, reason: 'glyph $i');
      expect(
        s.styleAt(i),
        i >= 2 && i < 6 ? 0xFFFFFFFF : 0,
        reason: 'style $i',
      );
    }
  });

  test(
    'a scroll and a blit move the glyph and the style of a cell together',
    () {
      final s = Surface(3, 3);
      for (var i = 0; i < 9; i++) {
        s.words[i] = packCell(0x61 + i, 10 + i);
      }
      final copy = Surface(3, 3)..words.setAll(0, s.words);
      s.scrollRows(0, 3, 1);
      for (var i = 0; i < 6; i++) {
        expect(s.glyphAt(i), copy.glyphAt(i + 3));
        expect(s.styleAt(i), copy.styleAt(i + 3));
      }
      final t = Surface(3, 3)..blit(copy, 0, 0, 3, 1, 0, 2);
      for (var x = 0; x < 3; x++) {
        expect(t.glyphAt(6 + x), copy.glyphAt(x));
        expect(t.styleAt(6 + x), copy.styleAt(x));
      }
    },
  );
}
