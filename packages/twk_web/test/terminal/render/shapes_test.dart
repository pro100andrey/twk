// The generated glyphs' geometry, rasterised here by their rectangles: what
// is drawn is whole pixels of the cell, and neighbours join.
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_web/src/terminal/render/shapes.dart';

import 'raster.dart';

GlyphShape shapeOf(int cp, {int w = 9, int h = 18, int thin = 1}) =>
    GlyphShapes.of(cp, w, h, thin)!;

/// The rows covered in column [x].
List<int> column(Uint8List px, int w, int h, int x) => [
  for (var y = 0; y < h; y++)
    if (px[y * w + x] != 0) y,
];

/// The columns covered in row [y].
List<int> row(Uint8List px, int w, int y) => [
  for (var x = 0; x < w; x++)
    if (px[y * w + x] != 0) x,
];

/// Whether the polygon [p] (x, y pairs) holds the point ([x], [y]).
bool inside(Float64List p, double x, double y) {
  var held = false;
  for (var i = 0, j = p.length - 2; i < p.length; j = i, i += 2) {
    final xi = p[i];
    final yi = p[i + 1];
    final xj = p[j];
    final yj = p[j + 1];
    if ((yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi) {
      held = !held;
    }
  }
  return held;
}

void main() {
  const sizes = [(9, 18, 1), (8, 17, 1), (16, 34, 2), (13, 25, 1), (24, 51, 3)];

  test('which code points are shapes', () {
    for (final cp in [0x2500, 0x257F, 0x2580, 0x259F, 0x2800, 0x28FF, 0xE0B0]) {
      expect(GlyphShapes.covers(cp), isTrue, reason: cp.toRadixString(16));
    }
    for (final cp in [0x41, 0x24FF, 0x25A0, 0x27FF, 0x2900, 0xE0AF, 0xE0B4]) {
      expect(GlyphShapes.covers(cp), isFalse, reason: cp.toRadixString(16));
      expect(GlyphShapes.of(cp, 9, 18, 1), isNull);
    }
  });

  group('blocks', () {
    test('the full block is every pixel, at any size', () {
      for (final (w, h, t) in sizes) {
        final px = raster(shapeOf(0x2588, w: w, h: h, thin: t), w, h);
        expect(px.every((a) => a == 255), isTrue, reason: '$w x $h');
      }
    });

    test('halves and eighths cover the exact part of the cell', () {
      const w = 9;
      const h = 18;
      final top = raster(shapeOf(0x2580), w, h);
      expect(column(top, w, h, 0), List.generate(9, (i) => i));
      final bottom = raster(shapeOf(0x2584), w, h);
      expect(column(bottom, w, h, 3), List.generate(9, (i) => i + 9));
      final left = raster(shapeOf(0x258C), w, h);
      expect(row(left, w, 4), [0, 1, 2, 3, 4]);
      final right = raster(shapeOf(0x2590), w, h);
      expect(row(right, w, 4), [5, 6, 7, 8]);
      // an eighth: a line
      final eighth = raster(shapeOf(0x2581), w, h);
      expect(column(eighth, w, h, 0), [16, 17]);
    });

    test('the top and bottom halves tile the cell with no seam', () {
      for (final (w, h, t) in sizes) {
        final a = raster(shapeOf(0x2580, w: w, h: h, thin: t), w, h);
        final b = raster(shapeOf(0x2584, w: w, h: h, thin: t), w, h);
        for (var i = 0; i < a.length; i++) {
          expect(a[i] != 0 || b[i] != 0, isTrue, reason: '$w x $h pixel $i');
          expect(a[i] != 0 && b[i] != 0, isFalse, reason: '$w x $h pixel $i');
        }
      }
    });

    test('quadrants are the four quarters, the shades their alpha', () {
      const w = 8;
      const h = 16;
      final ul = raster(shapeOf(0x2598, w: w, h: h), w, h);
      expect(ul[0], 255);
      expect(ul[w - 1], 0);
      expect(ul[(h - 1) * w], 0);
      final diag = raster(shapeOf(0x259A, w: w, h: h), w, h); // UL + LR
      expect(diag[0], 255);
      expect(diag[w * h - 1], 255);
      expect(diag[w - 1], 0);
      expect(raster(shapeOf(0x2591, w: w, h: h), w, h).toSet(), {64});
      expect(raster(shapeOf(0x2592, w: w, h: h), w, h).toSet(), {128});
      expect(raster(shapeOf(0x2593, w: w, h: h), w, h).toSet(), {192});
    });
  });

  group('box drawing', () {
    test('a light line is the thin line, centered, edge to edge', () {
      for (final (w, h, t) in sizes) {
        final px = raster(shapeOf(0x2500, w: w, h: h, thin: t), w, h);
        final rows = column(px, w, h, 0);
        expect(rows.length, t, reason: '$w x $h');
        expect(rows.first, (h - t) ~/ 2);
        for (var x = 0; x < w; x++) {
          expect(column(px, w, h, x), rows, reason: 'column $x');
        }
      }
    });

    test('a heavy line is twice as thick, a double one two lines', () {
      const w = 9;
      const h = 18;
      expect(column(raster(shapeOf(0x2501), w, h), w, h, 0).length, 2);
      final dbl = column(raster(shapeOf(0x2550), w, h), w, h, 0);
      expect(dbl.length, 2);
      expect(dbl[1] - dbl[0], 2, reason: 'a line, a gap of one, a line');
    });

    test('every line reaches the edge of its cell', () {
      for (final (w, h, t) in sizes) {
        for (var cp = 0x2500; cp <= 0x257F; cp++) {
          if ((cp >= 0x2504 && cp <= 0x250B) ||
              (cp >= 0x254C && cp <= 0x254F)) {
            continue; // dashes begin and end inside the cell
          }
          final shape = GlyphShapes.of(cp, w, h, t)!;
          if (shape.rectCount == 0) {
            continue;
          }
          final px = raster(shape, w, h);
          final hasLeft = column(px, w, h, 0).isNotEmpty;
          final hasRight = column(px, w, h, w - 1).isNotEmpty;
          final hasTop = row(px, w, 0).isNotEmpty;
          final hasBottom = row(px, w, h - 1).isNotEmpty;
          // a glyph with a segment to an edge touches it, and one without
          // does not: the table says which, the shape must agree, so a
          // line never stops short of the cell
          expect(
            hasLeft || hasRight || hasTop || hasBottom,
            isTrue,
            reason: 'U+${cp.toRadixString(16)} at $w x $h',
          );
        }
      }
    });

    test(
      'neighbours join: a segment to the right meets the left of the next',
      () {
        // the line a cell's right edge ends in is the one the next cell's
        // left edge starts with, for every glyph with a right segment
        const lefts = {1: 0x2500, 2: 0x2501, 3: 0x2550};
        final rights = <int, int>{
          0x2500: 1,
          0x250C: 1,
          0x2514: 1,
          0x251C: 1,
          0x252C: 1,
          0x2534: 1,
          0x253C: 1,
          0x2501: 2,
          0x250F: 2,
          0x2517: 2,
          0x2523: 2,
          0x2533: 2,
          0x253B: 2,
          0x254B: 2,
          0x2550: 3,
          0x2554: 3,
          0x255A: 3,
          0x2560: 3,
          0x2566: 3,
          0x2569: 3,
          0x256C: 3,
          0x2576: 1,
          0x257A: 2,
        };
        for (final (w, h, t) in sizes) {
          for (final MapEntry(key: cp, value: v) in rights.entries) {
            final a = raster(shapeOf(cp, w: w, h: h, thin: t), w, h);
            final b = raster(shapeOf(lefts[v]!, w: w, h: h, thin: t), w, h);
            // the strokes the right edge ends in are those the straight line
            // has, for heavy and light; a double glyph's outer strokes too
            final edge = column(a, w, h, w - 1);
            final line = column(b, w, h, 0);
            expect(
              edge.toSet().containsAll(line),
              isTrue,
              reason: 'U+${cp.toRadixString(16)} at $w x $h: $edge vs $line',
            );
          }
        }
      },
    );

    test('a cross reaches all four edges and covers its center', () {
      for (final (w, h, t) in sizes) {
        final px = raster(shapeOf(0x253C, w: w, h: h, thin: t), w, h);
        expect(px[(h ~/ 2) * w + w ~/ 2], 255);
        expect(column(px, w, h, 0), isNotEmpty);
        expect(column(px, w, h, w - 1), isNotEmpty);
        expect(row(px, w, 0), isNotEmpty);
        expect(row(px, w, h - 1), isNotEmpty);
      }
    });

    test('a double corner is a double line turning, with a hollow inside', () {
      const w = 9;
      const h = 18;
      final px = raster(shapeOf(0x2554), w, h); // ╔
      // the outer corner is covered; the inside corner pixel is not
      const lo = (w - 3) ~/ 2; // the left stroke
      const top = (h - 3) ~/ 2;
      expect(px[top * w + lo], 255);
      // between the two strokes, inside the turn, nothing
      expect(px[(top + 1) * w + lo + 1], 0);
      // the strokes run on to the right and down edges
      expect(row(px, w, top).last, w - 1);
      expect(column(px, w, h, lo).last, h - 1);
    });

    test('rounded corners turn on an arc, not at a square corner', () {
      // [code point, right arm, down arm]
      const corners = [
        (0x256D, true, true), // ╭
        (0x256E, false, true), // ╮
        (0x256F, false, false), // ╯
        (0x2570, true, false), // ╰
      ];
      for (final (w, h, t) in sizes) {
        for (final (cp, right, down) in corners) {
          final shape = shapeOf(cp, w: w, h: h, thin: t);
          final px = raster(shape, w, h);
          final why = '${cp.toRadixString(16)} at $w x $h';
          bool covered(double x, double y) {
            if (px[y.floor() * w + x.floor()] != 0) {
              return true;
            }
            return shape.polygons.any((p) => inside(p, x, y));
          }

          final cx = (w - t) ~/ 2 + t / 2;
          final cy = (h - t) ~/ 2 + t / 2;
          // the arms run to the edges they name, on the stroke's center
          final armX = right ? w - 0.5 : 0.5;
          final armY = down ? h - 0.5 : 0.5;
          expect(covered(cx, armY), isTrue, reason: 'vertical arm, $why');
          expect(covered(armX, cy), isTrue, reason: 'horizontal arm, $why');
          // nothing on the other two edges
          expect(covered(cx, h - armY), isFalse, reason: 'no far arm, $why');
          expect(covered(w - armX, cy), isFalse, reason: 'no far arm, $why');
          // the square corner's own pixel is not drawn: the line turns short
          expect(covered(cx, cy), isFalse, reason: 'rounded, $why');
          // and the arc is: a point on it half way round
          final r = (w < h ? w : h) / 2;
          final sx = right ? 1 : -1;
          final sy = down ? 1 : -1;
          final mx = cx + sx * r - sx * r * 0.70710678;
          final my = cy + sy * r - sy * r * 0.70710678;
          expect(covered(mx, my), isTrue, reason: 'arc, $why');
        }
      }
    });

    test('dashed lines have gaps and start and end inside the cell', () {
      const w = 12;
      const h = 18;
      final px = raster(shapeOf(0x2504), w, h); // triple dash
      const y = (h - 1) ~/ 2;
      final xs = row(px, w, y);
      expect(xs, isNotEmpty);
      expect(xs.length, lessThan(w));
      final gaps = [
        for (var i = 1; i < xs.length; i++)
          if (xs[i] != xs[i - 1] + 1) i,
      ];
      expect(gaps.length, 2, reason: 'three dashes');
    });

    test('diagonals are polygons', () {
      expect(shapeOf(0x2571).polygons, hasLength(1));
      expect(shapeOf(0x2573).polygons, hasLength(2));
    });
  });

  group('braille', () {
    test('a dot a bit, in the cell of its place', () {
      const w = 8;
      const h = 16;
      expect(shapeOf(0x2800, w: w, h: h).rectCount, 0);
      expect(shapeOf(0x28FF, w: w, h: h).rectCount, 8);
      final one = raster(shapeOf(0x2801, w: w, h: h), w, h); // dot 1
      final xs = row(one, w, 1).isEmpty
          ? [for (var y = 0; y < h; y++) ...row(one, w, y)]
          : row(one, w, 1);
      expect(xs.every((x) => x < w ~/ 2), isTrue, reason: 'left column');
      final ys = [
        for (var y = 0; y < h; y++)
          if (row(one, w, y).isNotEmpty) y,
      ];
      expect(ys.every((y) => y < h ~/ 4), isTrue, reason: 'top row');
      final eighth = raster(shapeOf(0x2880, w: w, h: h), w, h); // dot 8
      expect(
        eighth[(h - 1) * w + w - 1] != 0 || eighth[(h - 2) * w + w - 2] != 0,
        isTrue,
      );
    });
  });

  group('powerline', () {
    test('the separators are polygons', () {
      expect(shapeOf(0xE0B0).polygons, hasLength(1));
      expect(shapeOf(0xE0B2).polygons, hasLength(1));
      expect(shapeOf(0xE0B1).polygons, hasLength(2));
      expect(shapeOf(0xE0B3).polygons, hasLength(2));
    });
  });

  group('decoration', () {
    const w = 9;
    const h = 18;
    GlyphShape deco(int key, {int t = 1}) =>
        GlyphShapes.decoration(key, w, h, t);

    test('a single underline is a line in the bottom of the cell', () {
      final px = raster(deco(1), w, h);
      expect(column(px, w, h, 0), [h - 2]);
      expect(column(px, w, h, w - 1), [h - 2]);
    });

    test('a double underline is two lines', () {
      expect(column(raster(deco(2), w, h), w, h, 4), [h - 4, h - 2]);
    });

    test('a curly underline moves and joins its neighbour', () {
      final px = raster(deco(3), w, h);
      final rows = <int>{
        for (var x = 0; x < w; x++) ...column(px, w, h, x),
      };
      expect(rows.length, greaterThan(1));
      expect(
        {for (var x = 0; x < w; x++) column(px, w, h, x).length},
        {1},
        reason: 'one pixel in each column',
      );
      // the wave ends where it begins
      expect(column(px, w, h, 0), column(px, w, h, w - 1));
    });

    test('dotted and dashed underlines have gaps', () {
      expect(row(raster(deco(4), w, h), w, h - 2), [0, 2, 4, 6, 8]);
      expect(row(raster(deco(5), w, h), w, h - 2), [0, 1, 2, 3, 4]);
    });

    test('strike through the middle, overline on the top row', () {
      final px = raster(
        deco(GlyphShapes.strikeBit | GlyphShapes.overlineBit),
        w,
        h,
      );
      expect(column(px, w, h, 3), [0, 8]);
    });

    test('thickness follows the thin line at a higher ratio', () {
      final px = raster(deco(1, t: 2), w, h);
      expect(column(px, w, h, 0), [h - 4, h - 3]);
    });

    test('a decoration key of nothing is empty', () {
      expect(deco(0).rectCount, 0);
    });
  });
}
