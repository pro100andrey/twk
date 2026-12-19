/// Glyphs the renderer draws itself, as rectangles and polygons in the
/// cell's own device pixels: box drawing, blocks, braille, the Powerline
/// separators, and the lines of text decoration (underline styles, strike,
/// overline).
///
/// A font's box drawing leaves seams at some sizes and ratios and a block
/// glyph is rarely the cell's exact box; here every edge is a whole pixel of
/// the cell, so adjacent cells join at any font and any device pixel ratio.
/// Both renderers draw these shapes (the atlas holds them as generated
/// glyphs, the 2D canvas fills them), so one test of the geometry holds for
/// both.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// What is drawn of a generated glyph: `rects` of `x, y, width, height,
/// alpha` (five integers each; alpha 255 is opaque, a shade is less) and
/// `polygons` of `x0, y0, x1, y1, ...`, all in pixels of the cell with the
/// origin at its top left.
final class GlyphShape {
  /// A shape of [rects] and [polygons].
  const GlyphShape(this.rects, [this.polygons = const []]);

  /// The rectangles, five integers each.
  final Int32List rects;

  /// The filled polygons, each a list of x, y pairs.
  final List<Float64List> polygons;

  /// How many rectangles there are.
  int get rectCount => rects.length ~/ 5;
}

/// Which code points are drawn as shapes and what their shapes are.
// A namespace: the shapes of one glyph set, by code point and by key.
// ignore: avoid_classes_with_only_static_members
abstract final class GlyphShapes {
  /// Whether [codePoint] is drawn as a shape rather than taken from a font.
  static bool covers(int codePoint) =>
      (codePoint >= 0x2500 && codePoint <= 0x259F) ||
      (codePoint >= 0x2800 && codePoint <= 0x28FF) ||
      (codePoint >= 0xE0B0 && codePoint <= 0xE0B3);

  /// The shape of [codePoint] in a cell of [width] by [height] device pixels
  /// whose thin line is [thin] pixels, null where [covers] says no.
  static GlyphShape? of(int codePoint, int width, int height, int thin) {
    final b = _Builder(width, height);
    if (codePoint >= 0x2500 && codePoint <= 0x257F) {
      _boxDrawing(b, codePoint, thin);
    } else if (codePoint >= 0x2580 && codePoint <= 0x259F) {
      _block(b, codePoint);
    } else if (codePoint >= 0x2800 && codePoint <= 0x28FF) {
      _braille(b, codePoint - 0x2800);
    } else if (codePoint >= 0xE0B0 && codePoint <= 0xE0B3) {
      _powerline(b, codePoint, thin);
    } else {
      return null;
    }
    return b.build();
  }

  // ---------------------------------------------------------- decoration --

  /// The bits of a decoration key: the underline style (`Attr` bits 3 to 5
  /// shifted down: 0 none, 1 single, 2 double, 3 curly, 4 dotted, 5 dashed),
  /// then [strikeBit] and [overlineBit].
  static const underlineBits = 7;

  /// The decoration key's strike-through bit.
  static const strikeBit = 8;

  /// The decoration key's overline bit.
  static const overlineBit = 16;

  /// The lines of a decoration [key] in a cell of [width] by [height] device
  /// pixels, [thin] pixels thick: drawn in the underline color (or the text
  /// color where the style has none).
  static GlyphShape decoration(int key, int width, int height, int thin) {
    final b = _Builder(width, height);
    final t = thin;
    final style = key & underlineBits;
    // the underline sits two lines above the cell's bottom, which is
    // inside the descender of any font whose line height is its own
    final base = height - 2 * t;
    switch (style) {
      case 1:
        b.rect(0, base, width, t);
      case 2:
        b
          ..rect(0, base, width, t)
          ..rect(0, base - 2 * t, width, t);
      case 3:
        // a triangle wave of one period a cell, a column at a time, so
        // that neighbours join
        final amp = math.max(1, t);
        final top = base - amp;
        for (var x = 0; x < width; x++) {
          final phase = (x + 0.5) / width;
          final wave = phase < 0.5 ? phase * 4 - 1 : 3 - phase * 4;
          b.rect(x, top + ((wave + 1) * amp / 1).round(), 1, t);
        }
      case 4:
        for (var x = 0; x < width; x += 2 * t) {
          b.rect(x, base, math.min(t, width - x), t);
        }
      case 5:
        // a dash and a gap to a cell: the half cell a dash is
        b.rect(0, base, (width + 1) ~/ 2, t);
    }
    if ((key & strikeBit) != 0) {
      b.rect(0, (height - t) ~/ 2, width, t);
    }
    if ((key & overlineBit) != 0) {
      b.rect(0, 0, width, t);
    }
    return b.build();
  }

  // ---------------------------------------------------------------- box --

  // left, right, up, down, two bits each (0 none, 1 light, 2 heavy, 3
  // double), indexed by the code point less U+2500; -1 where the glyph is
  // not made of lines meeting at the cell's center
  static final Int16List _box = () {
    // [l, r, u, d]
    const l = 1;
    const h = 2;
    const d = 3;
    int e(int le, int ri, int up, int dn) =>
        le | (ri << 2) | (up << 4) | (dn << 6);
    final t = Int16List(0x80)..fillRange(0, 0x80, -1);
    void set(int cp, int le, int ri, int up, int dn) =>
        t[cp - 0x2500] = e(le, ri, up, dn);
    set(0x2500, l, l, 0, 0);
    set(0x2501, h, h, 0, 0);
    set(0x2502, 0, 0, l, l);
    set(0x2503, 0, 0, h, h);
    // corners: right/left by down/up, light and heavy mixed
    const corners = [
      // cp, l, r, u, d
      [0x250C, 0, l, 0, l], [0x250D, 0, h, 0, l], [0x250E, 0, l, 0, h],
      [0x250F, 0, h, 0, h], [0x2510, l, 0, 0, l], [0x2511, h, 0, 0, l],
      [0x2512, l, 0, 0, h], [0x2513, h, 0, 0, h], [0x2514, 0, l, l, 0],
      [0x2515, 0, h, l, 0], [0x2516, 0, l, h, 0], [0x2517, 0, h, h, 0],
      [0x2518, l, 0, l, 0], [0x2519, h, 0, l, 0], [0x251A, l, 0, h, 0],
      [0x251B, h, 0, h, 0],
      // tees
      [0x251C, 0, l, l, l], [0x251D, 0, h, l, l], [0x251E, 0, l, h, l],
      [0x251F, 0, l, l, h], [0x2520, 0, l, h, h], [0x2521, 0, h, h, l],
      [0x2522, 0, h, l, h], [0x2523, 0, h, h, h], [0x2524, l, 0, l, l],
      [0x2525, h, 0, l, l], [0x2526, l, 0, h, l], [0x2527, l, 0, l, h],
      [0x2528, l, 0, h, h], [0x2529, h, 0, h, l], [0x252A, h, 0, l, h],
      [0x252B, h, 0, h, h], [0x252C, l, l, 0, l], [0x252D, h, l, 0, l],
      [0x252E, l, h, 0, l], [0x252F, h, h, 0, l], [0x2530, l, l, 0, h],
      [0x2531, h, l, 0, h], [0x2532, l, h, 0, h], [0x2533, h, h, 0, h],
      [0x2534, l, l, l, 0], [0x2535, h, l, l, 0], [0x2536, l, h, l, 0],
      [0x2537, h, h, l, 0], [0x2538, l, l, h, 0], [0x2539, h, l, h, 0],
      [0x253A, l, h, h, 0], [0x253B, h, h, h, 0],
      // crosses
      [0x253C, l, l, l, l], [0x253D, h, l, l, l], [0x253E, l, h, l, l],
      [0x253F, h, h, l, l], [0x2540, l, l, h, l], [0x2541, l, l, l, h],
      [0x2542, l, l, h, h], [0x2543, h, l, h, l], [0x2544, l, h, h, l],
      [0x2545, h, l, l, h], [0x2546, l, h, l, h], [0x2547, h, h, h, l],
      [0x2548, h, h, l, h], [0x2549, h, l, h, h], [0x254A, l, h, h, h],
      [0x254B, h, h, h, h],
      // doubles
      [0x2550, d, d, 0, 0], [0x2551, 0, 0, d, d], [0x2552, 0, d, 0, l],
      [0x2553, 0, l, 0, d], [0x2554, 0, d, 0, d], [0x2555, d, 0, 0, l],
      [0x2556, l, 0, 0, d], [0x2557, d, 0, 0, d], [0x2558, 0, d, l, 0],
      [0x2559, 0, l, d, 0], [0x255A, 0, d, d, 0], [0x255B, d, 0, l, 0],
      [0x255C, l, 0, d, 0], [0x255D, d, 0, d, 0], [0x255E, 0, d, l, l],
      [0x255F, 0, l, d, d], [0x2560, 0, d, d, d], [0x2561, d, 0, l, l],
      [0x2562, l, 0, d, d], [0x2563, d, 0, d, d], [0x2564, d, d, 0, l],
      [0x2565, l, l, 0, d], [0x2566, d, d, 0, d], [0x2567, d, d, l, 0],
      [0x2568, l, l, d, 0], [0x2569, d, d, d, 0], [0x256A, d, d, l, l],
      [0x256B, l, l, d, d], [0x256C, d, d, d, d],
      // stubs
      [0x2574, l, 0, 0, 0], [0x2575, 0, 0, l, 0], [0x2576, 0, l, 0, 0],
      [0x2577, 0, 0, 0, l], [0x2578, h, 0, 0, 0], [0x2579, 0, 0, h, 0],
      [0x257A, 0, h, 0, 0], [0x257B, 0, 0, 0, h], [0x257C, l, h, 0, 0],
      [0x257D, 0, 0, l, h], [0x257E, h, l, 0, 0], [0x257F, 0, 0, h, l],
    ];
    for (final c in corners) {
      set(c[0], c[1], c[2], c[3], c[4]);
    }
    return t;
  }();

  static void _boxDrawing(_Builder b, int cp, int thin) {
    final w = b.width;
    final h = b.height;
    // dashed lines: 2504 to 250B and 254C to 254F
    if ((cp >= 0x2504 && cp <= 0x250B) || (cp >= 0x254C && cp <= 0x254F)) {
      final long = cp < 0x254C;
      final i = long ? cp - 0x2504 : cp - 0x254C;
      final heavy = (i & 1) == 1;
      final vertical = long ? (i & 2) != 0 : i >= 2;
      final n = long ? (i < 4 ? 3 : 4) : 2;
      final th = heavy ? thin * 2 : thin;
      final across = vertical ? w : h;
      final along = vertical ? h : w;
      final c0 = (across - th) ~/ 2;
      final seg = along / n;
      final gap = math.max(1, (seg / 3).round());
      for (var i = 0; i < n; i++) {
        final a0 = (i * seg + gap / 2).round();
        final a1 = ((i + 1) * seg - gap / 2).round();
        if (vertical) {
          b.rect(c0, a0, th, a1 - a0);
        } else {
          b.rect(a0, c0, a1 - a0, th);
        }
      }
      return;
    }
    if (cp >= 0x256D && cp <= 0x2570) {
      _rounded(b, cp, thin);
      return;
    }
    if (cp >= 0x2571 && cp <= 0x2573) {
      final tx = thin * 1.5;
      if (cp != 0x2572) {
        b.polygon([w - tx, 0, w + 0.0, 0, tx, h + 0.0, 0, h + 0.0]);
      }
      if (cp != 0x2571) {
        b.polygon([0, 0, tx, 0, w + 0.0, h + 0.0, w - tx, h + 0.0]);
      }
      return;
    }
    final e = _box[cp - 0x2500];
    if (e < 0) {
      return;
    }
    _lines(b, e & 3, (e >> 2) & 3, (e >> 4) & 3, (e >> 6) & 3, thin);
  }

  // ╭ ╮ ╯ ╰: a light line turning a quarter circle of radius half the cell's
  // narrower side, about the corner of the two arms it joins; the arms are
  // rectangles to the cell's edges, the turn a ring segment (a polygon of
  // `_arcSteps` edges a side)
  static const _arcSteps = 12;

  static void _rounded(_Builder b, int cp, int t) {
    final w = b.width;
    final h = b.height;
    // 256D right and down, 256E left and down, 256F left and up, 2570 right
    // and up
    final sx = (cp == 0x256D || cp == 0x2570) ? 1 : -1;
    final sy = (cp == 0x256D || cp == 0x256E) ? 1 : -1;
    final x0 = (w - t) ~/ 2;
    final y0 = (h - t) ~/ 2;
    final cx = x0 + t / 2;
    final cy = y0 + t / 2;
    final r = math.max(t.toDouble(), math.min(w, h) / 2);
    // the arc's ends on the centre lines; the arms start a pixel's part
    // short of where it ends, so that no seam is left between
    final armY = (sy > 0 ? (cy + r).floor() : (cy - r).ceil());
    final armX = (sx > 0 ? (cx + r).floor() : (cx - r).ceil());
    if (sy > 0) {
      b.rect(x0, armY, t, h - armY);
    } else {
      b.rect(x0, 0, t, armY);
    }
    if (sx > 0) {
      b.rect(armX, y0, w - armX, t);
    } else {
      b.rect(0, y0, armX, t);
    }
    final ccx = cx + sx * r;
    final ccy = cy + sy * r;
    final outer = r + t / 2;
    final inner = r - t / 2;
    final points = <double>[];
    for (var i = 0; i <= _arcSteps; i++) {
      final a = math.pi / 2 * i / _arcSteps;
      points
        ..add(ccx - sx * outer * math.cos(a))
        ..add(ccy - sy * outer * math.sin(a));
    }
    for (var i = _arcSteps; i >= 0; i--) {
      final a = math.pi / 2 * i / _arcSteps;
      points
        ..add(ccx - sx * inner * math.cos(a))
        ..add(ccy - sy * inner * math.sin(a));
    }
    b.polygon(points);
  }

  // the strokes of a segment of value [v] across a cell [size] wide: one
  // for light and heavy, two for double, as [lo, hi) pairs
  static List<int> _stack(int v, int size, int t) {
    switch (v) {
      case 1:
        final lo = (size - t) ~/ 2;
        return [lo, lo + t];
      case 2:
        final th = t * 2;
        final lo = (size - th) ~/ 2;
        return [lo, lo + th];
      case 3:
        final lo = (size - 3 * t) ~/ 2;
        return [lo, lo + t, lo + 2 * t, lo + 3 * t];
      default:
        return const [];
    }
  }

  static void _lines(_Builder b, int l, int r, int u, int d, int t) {
    final w = b.width;
    final h = b.height;
    // each of the four segments, as strokes from the cell's edge towards
    // its center; where it meets the segments across it, a stroke of a
    // double line ends at the near edge of the stroke it turns into (the
    // inner one, on its own side) or runs across to the far edge (the
    // outer one), and a single stroke covers them all
    void segment({
      required bool horizontal,
      required bool negative,
      required int value,
      required int negPerp,
      required int posPerp,
    }) {
      if (value == 0) {
        return;
      }
      final along = horizontal ? w : h;
      final across = horizontal ? h : w;
      final strokes = _stack(value, across, t);
      final negStack = _stack(negPerp, along, t);
      final posStack = _stack(posPerp, along, t);
      final n = strokes.length ~/ 2;
      for (var i = 0; i < n; i++) {
        final c0 = strokes[2 * i];
        final c1 = strokes[2 * i + 1];
        List<int> stack;
        var inner = false;
        if (n == 2) {
          final own = i == 0 ? negStack : posStack;
          final other = i == 0 ? posStack : negStack;
          stack = own.isNotEmpty ? own : other;
          inner = own.isNotEmpty;
        } else {
          stack = [...negStack, ...posStack];
        }
        int a0;
        int a1;
        if (negative) {
          a0 = 0;
          if (stack.isEmpty) {
            a1 = _stubHi(value, along, t);
          } else if (inner) {
            a1 = stack[1];
          } else {
            a1 = _max(stack, 1);
          }
        } else {
          a1 = along;
          if (stack.isEmpty) {
            a0 = _stubLo(value, along, t);
          } else if (inner) {
            a0 = stack[stack.length - 2];
          } else {
            a0 = _min(stack, 0);
          }
        }
        if (horizontal) {
          b.rect(a0, c0, a1 - a0, c1 - c0);
        } else {
          b.rect(c0, a0, c1 - c0, a1 - a0);
        }
      }
    }

    segment(
      horizontal: true,
      negative: true,
      value: l,
      negPerp: u,
      posPerp: d,
    );
    segment(
      horizontal: true,
      negative: false,
      value: r,
      negPerp: u,
      posPerp: d,
    );
    segment(
      horizontal: false,
      negative: true,
      value: u,
      negPerp: l,
      posPerp: r,
    );
    segment(
      horizontal: false,
      negative: false,
      value: d,
      negPerp: l,
      posPerp: r,
    );
  }

  static int _stubHi(int value, int along, int t) {
    final s = _stack(value, along, t);
    return s.last;
  }

  static int _stubLo(int value, int along, int t) {
    final s = _stack(value, along, t);
    return s.first;
  }

  static int _max(List<int> s, int from) {
    var m = s[from];
    for (var i = from; i < s.length; i += 2) {
      m = math.max(m, s[i]);
    }
    return m;
  }

  static int _min(List<int> s, int from) {
    var m = s[from];
    for (var i = from; i < s.length; i += 2) {
      m = math.min(m, s[i]);
    }
    return m;
  }

  // ------------------------------------------------------------- blocks --

  static void _block(_Builder b, int cp) {
    final w = b.width;
    final h = b.height;
    // the lower half is what the upper half leaves, so they tile
    int hf(int n) => n == 4 ? h ~/ 2 : (h * n / 8).round();
    int wf(int n) => (w * n / 8).round();
    final halfW = w ~/ 2;
    final halfH = (h + 1) ~/ 2;
    if (cp == 0x2580) {
      b.rect(0, 0, w, halfH);
    } else if (cp >= 0x2581 && cp <= 0x2588) {
      final n = hf(cp - 0x2580);
      b.rect(0, h - n, w, n);
    } else if (cp >= 0x2589 && cp <= 0x258F) {
      b.rect(0, 0, wf(0x2590 - cp), h);
    } else if (cp == 0x2590) {
      b.rect(w - halfW, 0, halfW, h);
    } else if (cp >= 0x2591 && cp <= 0x2593) {
      b.rect(0, 0, w, h, const [64, 128, 192][cp - 0x2591]);
    } else if (cp == 0x2594) {
      b.rect(0, 0, w, hf(1));
    } else if (cp == 0x2595) {
      b.rect(w - wf(1), 0, wf(1), h);
    } else if (cp >= 0x2596 && cp <= 0x259F) {
      // quadrants: bit 1 upper left, 2 upper right, 4 lower left, 8 lower right
      const q = [4, 8, 1, 13, 9, 7, 11, 2, 6, 14];
      final m = q[cp - 0x2596];
      final lw = (w + 1) ~/ 2;
      final lh = (h + 1) ~/ 2;
      if (m & 1 != 0) {
        b.rect(0, 0, lw, lh);
      }
      if (m & 2 != 0) {
        b.rect(lw, 0, w - lw, lh);
      }
      if (m & 4 != 0) {
        b.rect(0, lh, lw, h - lh);
      }
      if (m & 8 != 0) {
        b.rect(lw, lh, w - lw, h - lh);
      }
    }
  }

  static void _braille(_Builder b, int bits) {
    // two columns of four dots: bit 0 to 2 the left column's top three,
    // 3 to 5 the right's, 6 and 7 the bottom pair
    const cols = [0, 0, 0, 1, 1, 1, 0, 1];
    const rows = [0, 1, 2, 0, 1, 2, 3, 3];
    final w = b.width;
    final h = b.height;
    final d = math.max(1, math.min(w ~/ 3, h ~/ 5));
    for (var i = 0; i < 8; i++) {
      if (bits & (1 << i) == 0) {
        continue;
      }
      final cx0 = cols[i] * w ~/ 2;
      final cx1 = (cols[i] + 1) * w ~/ 2;
      final ry0 = rows[i] * h ~/ 4;
      final ry1 = (rows[i] + 1) * h ~/ 4;
      b.rect(cx0 + (cx1 - cx0 - d) ~/ 2, ry0 + (ry1 - ry0 - d) ~/ 2, d, d);
    }
  }

  static void _powerline(_Builder b, int cp, int thin) {
    final w = b.width.toDouble();
    final h = b.height.toDouble();
    final dt = thin * 1.5;
    switch (cp) {
      case 0xE0B0:
        b.polygon([0, 0, w, h / 2, 0, h]);
      case 0xE0B2:
        b.polygon([w, 0, 0, h / 2, w, h]);
      case 0xE0B1:
        b
          ..polygon([0, 0, w, h / 2, w - dt, h / 2, 0, dt])
          ..polygon([0, h, w, h / 2, w - dt, h / 2, 0, h - dt]);
      case 0xE0B3:
        b
          ..polygon([w, 0, 0, h / 2, dt, h / 2, w, dt])
          ..polygon([w, h, 0, h / 2, dt, h / 2, w, h - dt]);
    }
  }
}

final class _Builder {
  _Builder(this.width, this.height);

  final int width;
  final int height;
  final _rects = <int>[];
  final _polys = <Float64List>[];

  /// Adds a rectangle, clipped to the cell; nothing where nothing is left.
  void rect(int x, int y, int w, int h, [int alpha = 255]) {
    final x0 = math.max(0, x);
    final y0 = math.max(0, y);
    final x1 = math.min(width, x + w);
    final y1 = math.min(height, y + h);
    if (x1 > x0 && y1 > y0) {
      _rects
        ..add(x0)
        ..add(y0)
        ..add(x1 - x0)
        ..add(y1 - y0)
        ..add(alpha);
    }
  }

  void polygon(List<num> points) =>
      _polys.add(Float64List.fromList([for (final p in points) p.toDouble()]));

  GlyphShape build() => GlyphShape(Int32List.fromList(_rects), _polys);
}
