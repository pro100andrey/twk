// TextPainter's paint-only overlays, its clip-aware draw and its row
// ranges: an overlay restyles cells without a layout, composes over a
// translucent background, keeps a wide glyph whole, and rows outside the
// clip are not drawn.
import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';

const plain = Pen(fg: Color.rgb(1, 2, 3), bg: Color.rgb(10, 20, 30));
const mark = Pen(bg: Color.rgb(255, 255, 0), bgAlpha: 128);
final segmenter = TextSegmenter();

Canvas canvasOf(int w, int h) =>
    Canvas(Surface(w, h), StyleTable(), GlyphTable());

Color bgAt(Canvas c, int x, int y) =>
    c.styles.bgOf(StyleId(c.surface.styleAt(y * c.surface.width + x)));

TextPainter painterOf(String text, {int width = 10, int height = 6}) =>
    TextPainter([(text, plain)])..layout(
      BoxConstraints(maxWidth: width, maxHeight: height),
      segmenter: segmenter,
    );

void paintWith(TextPainter p, Canvas c, List<TextStyleOverlay> overlays) {
  p
    ..overlays = overlays
    ..paint(c, 0, 0);
}

void main() {
  group('overlays', () {
    test('compose a translucent background over the base one', () {
      final p = painterOf('abcdef')..takeInvalidation();
      final c = canvasOf(10, 1);
      p.paint(c, 0, 0);
      final base = bgAt(c, 2, 0);
      expect(bgAt(c, 3, 0), base);
      paintWith(p, c, [const TextStyleOverlay(2, 4, mark)]);
      expect(p.takeInvalidation(), TextInvalidation.paint);
      p.paint(c, 0, 0);
      expect(bgAt(c, 1, 0), base);
      expect(bgAt(c, 2, 0), isNot(base));
      expect(bgAt(c, 3, 0), bgAt(c, 2, 0));
      expect(bgAt(c, 4, 0), base);
      // blended, neither the base nor the overlay's own
      expect(bgAt(c, 2, 0), isNot(const Color.rgb(255, 255, 0)));
      // the glyphs stay
      expect(c.surface.glyphAt(2) & kGlyphMask, 'c'.codeUnitAt(0));
    });

    test('a higher priority goes over a lower, whatever the order given', () {
      const high = Pen(bg: Color.rgb(0, 255, 0));
      final p = painterOf('abcdef');
      final c = canvasOf(10, 1);
      paintWith(p, c, [
        const TextStyleOverlay(0, 4, high, priority: 5),
        const TextStyleOverlay(0, 6, mark),
      ]);
      expect(bgAt(c, 1, 0), const Color.rgb(0, 255, 0));
      expect(bgAt(c, 5, 0), isNot(const Color.rgb(0, 255, 0)));
    });

    test('a half of a wide glyph takes the whole glyph in', () {
      final p = painterOf('a中b');
      final c = canvasOf(10, 1);
      // the range covers the glyph at columns 1 and 2
      paintWith(p, c, [const TextStyleOverlay(1, 2, mark)]);
      expect(bgAt(c, 1, 0), bgAt(c, 2, 0));
      expect(bgAt(c, 0, 0), isNot(bgAt(c, 1, 0)));
      expect(bgAt(c, 3, 0), isNot(bgAt(c, 1, 0)));
    });

    test('Canvas.composeStyleRange widens over a wide glyph', () {
      final c = canvasOf(6, 1);
      final base = c.styles.pen(plain);
      c.text(0, 0, 'a中b', base);
      // columns 2, 3 cut the glyph at 1-2 and the b at 3? only the wide one
      c.composeStyleRange(2, 0, 1, c.styles.pen(mark));
      expect(bgAt(c, 1, 0), bgAt(c, 2, 0));
      expect(bgAt(c, 0, 0), isNot(bgAt(c, 2, 0)));
      expect(bgAt(c, 3, 0), isNot(bgAt(c, 2, 0)));
    });

    test('rows count as damaged by the old and the new overlay', () {
      final p = painterOf('aa\nbb\ncc\ndd', width: 5)..tracksDamage = true;
      final c = canvasOf(10, 5);
      p.paint(c, 0, 0);
      paintWith(p, c, [const TextStyleOverlay(3, 5, mark)]);
      expect(p.changedRows, (1, 2));
      paintWith(p, c, [const TextStyleOverlay(6, 8, mark)]);
      expect(p.changedRows, (1, 3));
      p.paint(c, 0, 0);
      expect(p.changedRows, (0, 0));
    });

    test('a bidi row is restyled at the cells that draw the range', () {
      final p = TextPainter([('ab אבג', plain)])
        ..layout(
          const BoxConstraints(maxWidth: 10, maxHeight: 2),
          segmenter: segmenter,
          order: TextOrder.visual,
        );
      final c = canvasOf(10, 1);
      p.paint(c, 0, 0);
      final base = bgAt(c, 0, 0);
      paintWith(p, c, [const TextStyleOverlay(3, 4, mark)]);
      final (from, to) = p.columnsOf(3, 4, 0)!;
      for (var x = 0; x < 6; x++) {
        expect(
          bgAt(c, x, 0) == base,
          !(x >= from && x < to),
          reason: 'column $x',
        );
      }
    });
  });

  group('the selection slot', () {
    const high = Pen(bg: Color.rgb(0, 255, 0));

    test('draws as an overlay of the same range, pen and priority does', () {
      final a = painterOf('abcdef');
      final b = painterOf('abcdef');
      final ca = canvasOf(10, 1);
      final cb = canvasOf(10, 1);
      paintWith(a, ca, [
        const TextStyleOverlay(0, 4, high, priority: 5),
        const TextStyleOverlay(1, 5, mark, priority: 9),
      ]);
      b
        ..overlays = [const TextStyleOverlay(0, 4, high, priority: 5)]
        ..setSelection(1, 5, mark, priority: 9)
        ..paint(cb, 0, 0);
      expect(b.takeInvalidation(), isNot(TextInvalidation.none));
      for (var x = 0; x < 6; x++) {
        expect(bgAt(cb, x, 0), bgAt(ca, x, 0), reason: 'column $x');
      }
    });

    test(
      'goes under an overlay of a higher priority, over one of the same',
      () {
        final p = painterOf('abcdef');
        final c = canvasOf(10, 1);
        p
          ..overlays = [
            const TextStyleOverlay(0, 2, high, priority: 7),
            const TextStyleOverlay(4, 6, high, priority: 3),
          ]
          ..setSelection(0, 6, mark, priority: 3)
          ..paint(c, 0, 0);
        // under the higher one at 0-2: the overlay's colour is on top
        expect(bgAt(c, 0, 0), isNot(bgAt(c, 3, 0)));
        final blended = bgAt(c, 3, 0);
        // over one of its own priority given before it: the mark composed
        // over green is not the mark composed over the base
        expect(bgAt(c, 4, 0), isNot(blended));
      },
    );

    test('is taken away by clearSelection and by an empty range, and a '
        'change only repaints', () {
      final p = painterOf('abcdef')..takeInvalidation();
      final c = canvasOf(10, 1);
      p.paint(c, 0, 0);
      final base = bgAt(c, 2, 0);
      p.setSelection(2, 4, mark);
      expect(p.takeInvalidation(), TextInvalidation.paint);
      p.paint(c, 0, 0);
      expect(bgAt(c, 2, 0), isNot(base));
      expect((p.selectionStart, p.selectionEnd), (2, 4));
      p.setSelection(2, 4, mark);
      expect(p.takeInvalidation(), TextInvalidation.none, reason: 'the same');
      p.clearSelection();
      expect(p.takeInvalidation(), TextInvalidation.paint);
      p.paint(c, 0, 0);
      expect(bgAt(c, 2, 0), base);
      p.setSelection(3, 3, mark);
      expect(p.takeInvalidation(), TextInvalidation.none);
    });

    test('rows count as damaged by the old and the new range', () {
      final p = painterOf('aa\nbb\ncc\ndd', width: 5)..tracksDamage = true;
      final c = canvasOf(10, 5);
      p
        ..paint(c, 0, 0)
        ..setSelection(3, 5, mark)
        ..paint(c, 0, 0);
      expect(p.changedRows, (1, 2));
      p
        ..setSelection(6, 8, mark)
        ..paint(c, 0, 0);
      expect(p.changedRows, (1, 3));
      p.paint(c, 0, 0);
      expect(p.changedRows, (0, 0));
      p
        ..clearSelection()
        ..paint(c, 0, 0);
      expect(p.changedRows, (2, 3));
    });
  });

  group('clip', () {
    test('rows outside the clip are not drawn, those inside are', () {
      final lines = [for (var i = 0; i < 40; i++) 'row$i'].join('\n');
      final p = painterOf(lines, height: 40);
      final c = canvasOf(10, 5)
        ..translate(0, 0)
        ..save()
        ..clipRect(0, 1, 10, 2);
      p.paint(c, 0, -10);
      // the surface rows 1 and 2 hold text rows 11 and 12
      expect(c.surface.glyphAt(10) & kGlyphMask, 'r'.codeUnitAt(0));
      expect(c.surface.glyphAt(13) & kGlyphMask, '1'.codeUnitAt(0));
      expect(c.surface.glyphAt(14) & kGlyphMask, '1'.codeUnitAt(0));
      expect(c.surface.glyphAt(0) & kGlyphMask, kBlank);
      expect(c.surface.glyphAt(30) & kGlyphMask, kBlank);
    });
  });

  group('rows', () {
    test('lineCount and lineTextRange tile the text', () {
      final p = painterOf('one two\nthree four five', width: 8);
      expect(p.lineCount, 4);
      var at = 0;
      for (var r = 0; r < p.lineCount; r++) {
        final (s, e) = p.lineTextRange(r);
        expect(s, at);
        expect(e, greaterThan(s));
        at = e;
      }
      expect(at, 'one two\nthree four five'.length);
      expect(p.lineTextRange(7), (at, at));
    });
  });

  group('allocation-free queries', () {
    test('locateText finds what textRangeAt does, for every cell', () {
      final p = painterOf('one two\nthree four five', width: 8);
      for (var y = -1; y < 6; y++) {
        for (var x = -2; x < 12; x++) {
          final (s, e) = p.textRangeAt(x, y);
          p.locateText(x, y);
          expect((p.locatedStart, p.locatedEnd), (s, e), reason: '$x,$y');
        }
      }
    });

    test('overlays changed again and again draw as the last ones say', () {
      const high = Pen(bg: Color.rgb(0, 255, 0));
      final p = painterOf('abcdef');
      final c = canvasOf(10, 1);
      paintWith(p, c, [
        const TextStyleOverlay(0, 4, high, priority: 5),
        const TextStyleOverlay(0, 6, mark),
      ]);
      expect(bgAt(c, 1, 0), const Color.rgb(0, 255, 0));
      paintWith(p, c, [
        const TextStyleOverlay(2, 6, high, priority: 5),
        const TextStyleOverlay(0, 3, mark),
      ]);
      expect(bgAt(c, 1, 0), isNot(const Color.rgb(0, 255, 0)));
      expect(bgAt(c, 4, 0), const Color.rgb(0, 255, 0));
      paintWith(p, c, [const TextStyleOverlay(5, 6, high)]);
      expect(bgAt(c, 5, 0), const Color.rgb(0, 255, 0));
      expect(bgAt(c, 4, 0), isNot(const Color.rgb(0, 255, 0)));
    });
  });
}
