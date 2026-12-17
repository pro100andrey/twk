// Canvas.blitBlocks: block images drawn through styles a sweep can free.
import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/src/canvas.dart';
import 'package:twk_core/src/style.dart';
import 'package:twk_core/src/surface.dart';

void main() {
  late StyleTable styles;
  late Surface s;
  late Canvas cv;
  setUp(() {
    styles = StyleTable();
    s = Surface(10, 4);
    cv = Canvas(s, styles, GlyphTable());
  });

  Uint32List u32(List<int> v) => Uint32List.fromList(v);

  void sweepSurface() => styles.sweep((mark) {
    for (final v in s.words) {
      mark(StyleId(v >>> 32));
    }
  });

  test('the default background is unknown until set, which is not black', () {
    expect(styles.defaultBackgroundRgb, isNull);
    styles.defaultBackgroundRgb = 0;
    expect(styles.defaultBackgroundRgb, 0);
    styles.defaultBackgroundRgb = null;
    expect(styles.defaultBackgroundRgb, isNull);
  });

  test('a cell shows its glyph in its colors', () {
    cv.blitBlocks(
      1,
      1,
      2,
      1,
      u32([0x2580, 0x2584]),
      u32([0xFFFF0000, 0xFF00FF00]),
      u32([0xFF000010, 0xFF000020]),
    );
    const a = 1 * 10 + 1;
    expect(s.glyphAt(a) & 0x1FFFFF, 0x2580);
    expect(styles.fgOf(StyleId(s.styleAt(a))), const Color.rgb(255, 0, 0));
    expect(styles.bgOf(StyleId(s.styleAt(a))), const Color.rgb(0, 0, 16));
    expect(styles.fgOf(StyleId(s.styleAt(a + 1))), const Color.rgb(0, 255, 0));
    expect(styles.bgOf(StyleId(s.styleAt(a + 1))), const Color.rgb(0, 0, 32));
  });

  test("each color blends over the cell's own background on its own", () {
    // 50 % white ink and 50 % red ground, both over blue 0,0,200
    cv
      ..fill(0, 0, 4, 1, styles.pen(const Pen(bg: Color.rgb(0, 0, 200))))
      ..blitBlocks(
        0,
        0,
        1,
        1,
        u32([0x2580]),
        u32([0x80FFFFFF]),
        u32([0x80FF0000]),
      );
    final id = StyleId(s.styleAt(0));
    expect(styles.fgOf(id), const Color.rgb(128, 128, 228));
    expect(styles.bgOf(id), const Color.rgb(128, 0, 100));
  });

  test("transparent leaves the cell's colors; glyph 0 leaves the cell", () {
    cv.fill(0, 0, 2, 1, styles.pen(const Pen(fg: Color.red, bg: Color.blue)));
    final before = s.styleAt(0);
    cv.blitBlocks(
      0,
      0,
      2,
      1,
      u32([0x2580, 0]),
      u32([0, 0xFFFFFFFF]),
      u32([0, 0xFFFFFFFF]),
    );
    expect(s.glyphAt(0) & 0x1FFFFF, 0x2580);
    expect(s.styleAt(0), before);
    expect(s.glyphAt(1) & 0x1FFFFF, 0x20);
    expect(styles.bgOf(StyleId(s.styleAt(1))), Color.blue);
  });

  test('over the unknown default background it blends over the fallback', () {
    final g = u32([0x2580]);
    final fg = u32([0x80FFFFFF]);
    final bg = u32([0x80FFFFFF]);
    int bgAt(int x) => styles.bgOf(StyleId(s.styleAt(x))).value & 0xFFFFFF;
    cv
      ..blitBlocks(0, 0, 1, 1, g, fg, bg)
      ..blitBlocks(1, 0, 1, 1, g, fg, bg, fallbackBgRgb: 0xFFFFFF);
    expect(bgAt(0), 0x808080);
    expect(bgAt(1), 0xFFFFFF);
    styles.defaultBackgroundRgb = 0xFF0000;
    cv.blitBlocks(2, 0, 1, 1, g, fg, bg);
    expect(bgAt(2), 0xFF8080);
  });

  test(
    'clipped to the clip and the surface, rows read from the right place',
    () {
      final glyphs = u32(List.filled(6, 0x2580));
      final fgs = u32([for (var i = 0; i < 6; i++) 0xFF000000 | i]);
      final bgs = u32(List.filled(6, 0xFF000000));
      cv
        ..clipRect(0, 0, 9, 4)
        ..blitBlocks(8, 3, 3, 2, glyphs, fgs, bgs);
      // only (8,3) of the surface is inside: cell (0,0) of the blit
      expect(s.glyphAt(3 * 10 + 8) & 0x1FFFFF, 0x2580);
      expect(
        styles.fgOf(StyleId(s.styleAt(3 * 10 + 8))),
        const Color.rgb(0, 0, 0),
      );
      expect(s.glyphAt(3 * 10 + 9) & 0x1FFFFF, isNot(0x2580));
      cv.blitBlocks(-1, 0, 3, 2, glyphs, fgs, bgs);
      // surface (0,1) is blit cell (1,1): index 4
      expect(styles.fgOf(StyleId(s.styleAt(1 * 10))), const Color.rgb(0, 0, 4));
    },
  );

  test('a wide glyph the edge cuts is broken and its damage kept', () {
    cv.text(2, 0, '漢', styles.pen(const Pen()));
    s.clearDamage();
    cv.blitBlocks(
      3,
      0,
      1,
      1,
      u32([0x2580]),
      u32([0xFFFFFFFF]),
      u32([0xFF000000]),
    );
    expect(s.glyphAt(2) & 0x1FFFFF, 0x20);
    expect(s.glyphAt(3) & 0x1FFFFF, 0x2580);
  });

  group('the table is not grown for good', () {
    final random = Random(7);
    void frame(Canvas c, bool useBlit) {
      const cols = 8;
      const rows = 4;
      final fg = u32([
        for (var i = 0; i < cols * rows; i++)
          0xFF000000 | random.nextInt(1 << 24),
      ]);
      final bg = u32([
        for (var i = 0; i < cols * rows; i++)
          0xFF000000 | random.nextInt(1 << 24),
      ]);
      if (useBlit) {
        c.blitBlocks(
          0,
          0,
          cols,
          rows,
          u32(List.filled(cols * rows, 0x2580)),
          fg,
          bg,
        );
        return;
      }
      for (var i = 0; i < cols * rows; i++) {
        c.fill(
          i % cols,
          i ~/ cols,
          1,
          1,
          c.styles.pen(
            Pen(
              fg: Color.rgb(fg[i] >> 16 & 255, fg[i] >> 8 & 255, fg[i] & 255),
              bg: Color.rgb(bg[i] >> 16 & 255, bg[i] >> 8 & 255, bg[i] & 255),
            ),
          ),
          0x2580,
        );
      }
    }

    test('pens kept for good: the old path grows with every frame', () {
      for (var f = 0; f < 1000; f++) {
        frame(cv, false);
      }
      sweepSurface();
      expect(styles.live, greaterThan(30000));
    });

    test('blitBlocks: 1000 frames and a sweep leave no growth', () {
      for (var f = 0; f < 1000; f++) {
        frame(cv, true);
      }
      expect(styles.length, greaterThan(30000)); // grown before the sweep
      sweepSurface();
      expect(styles.live, lessThanOrEqualTo(2 * 8 * 4 + 1));
      final after = styles.length;
      for (var f = 0; f < 1000; f++) {
        frame(cv, true);
        if (f % 50 == 0) {
          sweepSurface();
        }
      }
      sweepSurface();
      expect(styles.live, lessThanOrEqualTo(2 * 8 * 4 + 1));
      expect(styles.length, lessThan(after + 2 * 8 * 4 * 60));
    });
  });

  group('a picture of many colors', () {
    // [n] cells of an own color each (0, i * 5 is distinct), one call
    Canvas wide(int n) {
      final big = Surface(100, 100);
      return Canvas(big, styles, GlyphTable());
    }

    test('past the budget the colors of the cells after are rounded, so '
        'the table grows by less', () {
      const n = 8000;
      final cv = wide(n);
      final fg = Uint32List.fromList([
        for (var i = 0; i < n; i++) 0xFF000000 | i * 5,
      ]);
      cv.blitBlocks(
        0,
        0,
        100,
        80,
        u32(List.filled(n, 0x2580)),
        fg,
        u32(List.filled(n, 0xFF000000)),
      );
      final s = cv.surface;
      // the first cells are as they are
      expect(styles.fgOf(StyleId(s.styleAt(0))), const Color.rgb(0, 0, 0));
      expect(
        styles.fgOf(StyleId(s.styleAt(4000))),
        const Color.rgb(0, 78, 32),
      );
      styles.sweep((mark) {
        for (final v in s.words) {
          mark(StyleId(v >>> 32));
        }
      });
      expect(styles.live, lessThan(Canvas.blitBlocksColorBudget + 1500));
      // after the budget: rounded, white of the channel stays 255
      final late = styles.fgOf(StyleId(s.styleAt(7999)));
      expect(late.value & 0x030303, isNot(0), reason: 'low bits are filled');
    });
  });
}
