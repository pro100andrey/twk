import 'dart:typed_data';

import 'package:twk/twk.dart' show ColorMode, Marker;

import 'bitmap.dart';
import 'scale.dart';
import 'vector_fit.dart';
import 'vector_picture.dart';

// Examples can assume:
// import 'dart:io';

/// How the cells of a [BlockImage] draw its pixels.
///
/// The glyphs of [quadrant], [sextant], [octant] and [braille] are the ones
/// of `Marker` (twk's charts), which says which Unicode they need.
enum BlockMode {
  /// Two pixels a cell, one above the other: `▀` in the upper's colour on
  /// the lower's.
  half(1, 2),

  /// Four pixels a cell, two by two: the quadrant block that splits them
  /// best in two colours, in the mean of one part on the mean of the other.
  /// Finer than [half], its colours less exact.
  quadrant(2, 2),

  /// Six pixels a cell, two across and three down, drawn as the sextant
  /// that splits them best in two colours, as [quadrant] does. Unicode 13:
  /// a font without it shows a gap or a box.
  sextant(2, 3),

  /// Eight pixels a cell, two across and four down, drawn as the octant
  /// that splits them best in two colours, as [quadrant] does. Unicode 16:
  /// fewer fonts have it than the sextants.
  octant(2, 4),

  /// Eight pixels a cell, two across and four down, drawn as braille dots
  /// in one colour on what is under the cell: a pixel brighter than the
  /// luma that parts the image's in two best (Otsu's method, a transparent
  /// pixel counted as black) is a dot, in the mean of the colours of the
  /// dots. The finest, and the one most fonts have, but one colour a cell.
  braille(2, 4),

  /// One pixel a cell, drawn as the character of ` .:-=+*#%@` that is as
  /// dense as the pixel is bright, in the pixel's colour. For a terminal
  /// of plain ASCII.
  ascii(1, 1);

  const BlockMode(this.across, this.down);

  /// The pixels a cell holds across.
  final int across;

  /// The pixels a cell holds down.
  final int down;
}

/// The block mode an `Image` draws in where it is given none, and the
/// terminal shows no images: the one `TWK_IMAGE_BLOCKS` in [environment]
/// names (a [BlockMode]'s name, `half`, `quadrant`, `sextant`, `octant`,
/// `braille` or `ascii`; any other value, `auto` among them, is none),
/// else [BlockMode.sextant] where the terminal is known to draw sextants
/// itself ([sextants], `TerminalInfo.sextants`), else [BlockMode.half].
///
/// A terminal that is not known to is not guessed from its font, which
/// twk cannot see: its user sets `TWK_IMAGE_BLOCKS=sextant`, or an app
/// `Image.blockMode`.
BlockMode defaultBlockMode({
  bool sextants = false,
  Map<String, String> environment = const {},
}) {
  final named = environment['TWK_IMAGE_BLOCKS'] ?? '';
  for (final mode in BlockMode.values) {
    if (mode.name == named) {
      return mode;
    }
  }
  return sextants ? BlockMode.sextant : BlockMode.half;
}

/// A cell of a [BlockImage]: [glyph] in [fg] on [bg], `0xRRGGBB` each, null
/// for the colour of what is under the cell, each with the alpha it is
/// drawn with.
final class BlockCell {
  /// A cell showing [glyph] in [fg] on [bg], with [fgAlpha] and [bgAlpha]
  /// (0 to 255, 255 where it is not given); a colour that is null has
  /// alpha 0.
  const BlockCell(this.glyph, {this.fg, this.bg, int? fgAlpha, int? bgAlpha})
    : fgAlpha = fg == null ? 0 : fgAlpha ?? 255,
      bgAlpha = bg == null ? 0 : bgAlpha ?? 255;

  /// A cell no pixel of the image is drawn in.
  static const empty = BlockCell(' ');

  /// The character the cell shows: `▀`, `▄`, a block, sextant, octant or
  /// braille character, an ASCII one, or a space.
  final String glyph;

  /// The colour of [glyph]'s ink, `0xRRGGBB`; null for what is under the
  /// cell.
  final int? fg;

  /// The colour of the rest of the cell, `0xRRGGBB`; null for what is under
  /// the cell.
  final int? bg;

  /// How much of [fg] covers what is under the cell, 0 (none, null [fg])
  /// to 255.
  final int fgAlpha;

  /// How much of [bg] covers what is under the cell, 0 (none, null [bg])
  /// to 255.
  final int bgAlpha;

  @override
  bool operator ==(Object other) =>
      other is BlockCell &&
      other.glyph == glyph &&
      other.fg == fg &&
      other.bg == bg &&
      other.fgAlpha == fgAlpha &&
      other.bgAlpha == bgAlpha;

  @override
  int get hashCode => Object.hash(glyph, fg, bg, fgAlpha, bgAlpha);

  @override
  String toString() {
    String hex(int? c, int a) => c == null
        ? '-'
        : '#${c.toRadixString(16).padLeft(6, '0')}'
              '${a == 255 ? '' : '/$a'}';
    return 'BlockCell($glyph ${hex(fg, fgAlpha)} on ${hex(bg, bgAlpha)})';
  }
}

/// An image drawn with block characters in coloured cells, for a terminal
/// that shows no images: the half-block (or quadrant) fallback.
///
/// A photo printed 40 cells wide, without an app:
///
/// ```dart
/// final photo = decodeImage(File('photo.jpg').readAsBytesSync());
/// BlockImage(photo, columns: 40, rows: 20).toAnsi().forEach(print);
/// ```
///
/// The cells are held in three packed arrays, [glyphs], [fgRgba] and
/// [bgRgba], 12 bytes a cell, as `Canvas.blitBlocks` takes them.
///
/// See also:
///
///  * `Image`, the widget, which draws one of these where the terminal
///    shows no images.
final class BlockImage {
  /// [image] fitted to a box of [columns] × [rows] cells of [cell]'s size,
  /// as [fit] says (`CellFit`), each cell drawing [mode]'s pixels of it.
  ///
  /// A pixel keeps its alpha: a transparent one is not drawn, one between
  /// is drawn over what is under its cell, and a cell that two colours
  /// split keeps them both, each with the mean alpha of its pixels. Where
  /// [background] (`0xRRGGBB`) is given, every pixel is blended over it
  /// first and drawn opaque.
  ///
  /// [colorMode] is the terminal's: with [ColorMode.ansi256] and
  /// [ColorMode.ansi16] the pixels are dithered (ordered, 4 × 4 Bayer) into
  /// the palette before the cell is split, and the colours of the cell
  /// are then the palette's nearest, so what the terminal shows keeps the
  /// contrast of the cell's two halves; [palette] is the terminal's 16
  /// ANSI colours (`0xRRGGBB`, xterm's where null), which [ColorMode.ansi16]
  /// draws in. With [ColorMode.none] [mode] degrades to [BlockMode.braille],
  /// or stays [BlockMode.ascii]: shapes alone are what is left.
  factory BlockImage(
    Bitmap image, {
    required int columns,
    required int rows,
    CellSize cell = CellSize.fallback,
    ImageFit fit = ImageFit.contain,
    BlockMode mode = BlockMode.half,
    int? background,
    ColorMode colorMode = ColorMode.trueColor,
    List<int>? palette,
  }) {
    final shown = _degraded(mode, colorMode);
    final fitted = CellFit(
      image.width,
      image.height,
      columns: columns,
      rows: rows,
      cell: cell,
      fit: fit,
    );
    final across = shown.across;
    final down = shown.down;
    var width = (fitted.width * across / cell.width).round();
    var height = (fitted.height * down / cell.height).round();
    width = width < 1
        ? 1
        : (width > columns * across ? columns * across : width);
    height = height < 1 ? 1 : (height > rows * down ? rows * down : height);
    final pixels = resize(
      image,
      width,
      height,
      cropX: fitted.cropX,
      cropY: fitted.cropY,
      cropWidth: fitted.cropWidth,
      cropHeight: fitted.cropHeight,
    );
    return BlockImage.fromPixels(
      pixels,
      mode: shown,
      background: background,
      colorMode: colorMode,
      palette: palette,
    );
  }

  /// [picture] drawn for a box of [columns] × [rows] cells of [cell]'s
  /// size, as [fit] says, at [mode]'s density: the picture is made for the
  /// pixels the cells hold (one across and two down in a cell of
  /// [BlockMode.half]), not scaled down from more, so it is as crisp as
  /// that many pixels can be. The other arguments are those of the default
  /// constructor.
  factory BlockImage.vector(
    VectorRenderer picture, {
    required int columns,
    required int rows,
    CellSize cell = CellSize.fallback,
    ImageFit fit = ImageFit.contain,
    BlockMode mode = BlockMode.half,
    int? background,
    ColorMode colorMode = ColorMode.trueColor,
    List<int>? palette,
  }) {
    final shown = _degraded(mode, colorMode);
    final (pixelWidth, pixelHeight) = vectorPixelSize(picture);
    final fitted = CellFit(
      pixelWidth,
      pixelHeight,
      columns: columns,
      rows: rows,
      cell: cell,
      fit: fit,
    );
    var width = (fitted.width * shown.across / cell.width).round();
    var height = (fitted.height * shown.down / cell.height).round();
    width = width < 1
        ? 1
        : (width > columns * shown.across ? columns * shown.across : width);
    height = height < 1
        ? 1
        : (height > rows * shown.down ? rows * shown.down : height);
    return BlockImage.fromPixels(
      rasterVector(picture, fitted, width, height),
      mode: shown,
      background: background,
      colorMode: colorMode,
      palette: palette,
    );
  }

  /// The cells of [pixels] as they are, a cell for each [BlockMode.across] ×
  /// [BlockMode.down] of them; those past its
  /// right or bottom edge are not drawn.
  ///
  /// [background], [colorMode] and [palette] as for the default
  /// constructor.
  factory BlockImage.fromPixels(
    Bitmap pixels, {
    BlockMode mode = BlockMode.half,
    int? background,
    ColorMode colorMode = ColorMode.trueColor,
    List<int>? palette,
  }) {
    final shown = _degraded(mode, colorMode);
    final across = shown.across;
    final down = shown.down;
    final columns = (pixels.width + across - 1) ~/ across;
    final rows = (pixels.height + down - 1) ~/ down;
    final snap = _snapTo(colorMode, palette);
    final grid = _grid(pixels, background, colorMode, snap);
    final threshold = shown == BlockMode.braille
        ? _inkThreshold(grid)
        : _brailleThreshold;
    final count = columns * rows;
    final glyphs = Uint32List(count);
    final fgs = Uint32List(count);
    final bgs = Uint32List(count);
    final w = pixels.width;
    final h = pixels.height;
    final cellPixels = Uint32List(across * down);
    // the sums are this call's own: nothing is shared between conversions
    final sums = switch (shown) {
      BlockMode.quadrant => _Sums(4),
      BlockMode.sextant => _Sums(6),
      BlockMode.octant => _Sums(8),
      _ => null,
    };
    var translucent = false;
    var cellIndex = 0;
    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < columns; column++, cellIndex++) {
        final x = column * across;
        final y = row * down;
        var k = 0;
        for (var dy = 0; dy < down; dy++) {
          for (var dx = 0; dx < across; dx++) {
            cellPixels[k++] = x + dx >= w || y + dy >= h
                ? 0
                : grid[(y + dy) * w + x + dx];
          }
        }
        _blockCell(
          shown,
          cellPixels,
          cellIndex,
          glyphs,
          fgs,
          bgs,
          threshold: threshold,
          sums: sums,
          snap: snap,
        );
        translucent =
            translucent ||
            glyphs[cellIndex] == 0 ||
            fgs[cellIndex] >>> 24 != 255 ||
            bgs[cellIndex] >>> 24 != 255;
      }
    }
    return BlockImage._(
      shown,
      columns,
      rows,
      glyphs.asUnmodifiableView(),
      fgs.asUnmodifiableView(),
      bgs.asUnmodifiableView(),
      translucent,
    );
  }

  BlockImage._(
    this.mode,
    this.columns,
    this.rows,
    this.glyphs,
    this.fgRgba,
    this.bgRgba,
    this.hasTranslucent,
  );

  /// The mode the cells are drawn in: the one asked for, or the one it
  /// degraded to ([ColorMode.none]).
  final BlockMode mode;

  /// The cells it takes across.
  final int columns;

  /// The cells it takes down.
  final int rows;

  /// The code point of each cell's glyph, row by row; 0 where no pixel of
  /// the cell is drawn.
  final Uint32List glyphs;

  /// The colour of each cell's ink, `0xAARRGGBB`, straight (not
  /// premultiplied); alpha 0 where it is none.
  final Uint32List fgRgba;

  /// The colour of the rest of each cell, `0xAARRGGBB`, straight; alpha 0
  /// where it is none.
  final Uint32List bgRgba;

  /// Whether some cell lets what is under it show: it is not drawn, or its
  /// ink or ground is not opaque.
  final bool hasTranslucent;

  /// What the cells hold, in bytes: 12 a cell.
  int get byteLength =>
      glyphs.lengthInBytes + fgRgba.lengthInBytes + bgRgba.lengthInBytes;

  /// The cells, row by row, each made anew: a copy for inspection, 40
  /// bytes a cell on top of the arrays; what draws reads [glyphs],
  /// [fgRgba] and [bgRgba].
  List<BlockCell> get cells => List.generate(
    columns * rows,
    (i) => cellAt(i % columns, i ~/ columns),
    growable: false,
  );

  /// The cell at [column] and [row], from the top left.
  BlockCell cellAt(int column, int row) {
    final i = row * columns + column;
    final glyph = glyphs[i];
    if (glyph == 0) {
      return BlockCell.empty;
    }
    final fg = fgRgba[i];
    final bg = bgRgba[i];
    return BlockCell(
      String.fromCharCode(glyph),
      fg: fg >>> 24 == 0 ? null : fg & 0xFFFFFF,
      bg: bg >>> 24 == 0 ? null : bg & 0xFFFFFF,
      fgAlpha: fg >>> 24,
      bgAlpha: bg >>> 24,
    );
  }

  /// The rows of cells as text with SGR colours (24-bit), each ending with
  /// the colours reset, to write to a terminal as they are. A terminal
  /// cannot blend: a colour of alpha under 128 is not written.
  List<String> toAnsi() => [
    for (var row = 0; row < rows; row++) _ansiRow(row),
  ];

  String _ansiRow(int row) {
    final out = StringBuffer();
    int? fg;
    int? bg;
    var styled = false;
    for (var column = 0; column < columns; column++) {
      final i = row * columns + column;
      final glyph = glyphs[i];
      final cfg = fgRgba[i];
      final cbg = bgRgba[i];
      final cellFg = cfg >>> 24 < 128 ? null : cfg & 0xFFFFFF;
      final cellBg = cbg >>> 24 < 128 ? null : cbg & 0xFFFFFF;
      if (glyph != 0 && glyph != 0x20 && cellFg != fg) {
        fg = cellFg;
        out.write(_sgr(38, fg));
        styled = true;
      }
      if (cellBg != bg) {
        bg = cellBg;
        out.write(_sgr(48, bg));
        styled = true;
      }
      out.writeCharCode(glyph == 0 ? 0x20 : glyph);
    }
    if (styled) {
      out.write('\x1b[0m');
    }
    return out.toString();
  }
}

String _sgr(int base, int? color) => color == null
    ? '\x1b[${base + 1}m'
    : '\x1b[$base;2;${color >> 16};${color >> 8 & 0xFF};${color & 0xFF}m';

/// The glyph code points of each of [marker]'s patterns.
Uint32List _glyphs(Marker marker) => Uint32List.fromList([
  for (var p = 0; p < marker.patterns; p++) marker.glyphOf(p),
]);

final Uint32List _quadrantGlyphs = _glyphs(Marker.quadrant);
final Uint32List _sextantGlyphs = _glyphs(Marker.sextant);
final Uint32List _octantGlyphs = _glyphs(Marker.octant);
final Uint32List _brailleGlyphs = _glyphs(Marker.braille);

/// The glyphs a cell of [mode] shows by the pixels in its ink: bit `k` the
/// pixel `k`, row by row from the top left.
Uint32List _glyphsOf(BlockMode mode) => switch (mode) {
  BlockMode.quadrant => _quadrantGlyphs,
  BlockMode.sextant => _sextantGlyphs,
  BlockMode.octant => _octantGlyphs,
  _ => _brailleGlyphs,
};

/// The splits of the quadrant's four pixels tried, by the pixels in the
/// foreground: all alike first, then halves, then the rest; each with the
/// top left in the foreground, the other way round being the same split.
const _quadrantSplits = [15, 3, 5, 1, 7, 9, 11, 13];

/// The splits of a cell of [n] pixels tried: all alike first, then every
/// other with the first pixel in the foreground.
List<int> _splitsOf(int n) => n == 4
    ? _quadrantSplits
    : [(1 << n) - 1, for (var m = 1; m < (1 << n) - 1; m += 2) m];

final List<int> _splits6 = _splitsOf(6);
final List<int> _splits8 = _splitsOf(8);

/// The ramp of the ascii mode, from the darkest to the brightest pixel.
const _ramp = ' .:-=+*#%@';

/// A pixel `0xRRGGBB` as bright as at least this (of 255) is ink in braille
/// where the image is of one luma alone ([_inkThreshold]).
const _brailleThreshold = 128;

/// What [mode] becomes where the terminal has no colour: braille, the
/// finest shapes; ascii and braille as they are.
BlockMode _degraded(BlockMode mode, ColorMode colorMode) =>
    colorMode == ColorMode.none &&
        mode != BlockMode.ascii &&
        mode != BlockMode.braille
    ? BlockMode.braille
    : mode;

/// xterm's 16 colours, `0xRRGGBB`, the palette of [ColorMode.ansi16] where
/// the terminal's own is not given.
const _xterm16 = [
  0x000000, 0xcd0000, 0x00cd00, 0xcdcd00, 0x0000ee, 0xcd00cd, 0x00cdcd, //
  0xe5e5e5, 0x7f7f7f, 0xff0000, 0x00ff00, 0xffff00, 0x5c5cff, 0xff00ff,
  0x00ffff, 0xffffff,
];

/// The 16 colours [ColorMode.ansi16] draws in: [palette], else xterm's.
Int32List? _palette(ColorMode colorMode, List<int>? palette) {
  if (colorMode != ColorMode.ansi16) {
    return null;
  }
  assert(palette == null || palette.length >= 16, 'a palette is 16 colours');
  return Int32List.fromList((palette ?? _xterm16).sublist(0, 16));
}

/// The step of the Bayer dither in [colorMode], in levels of a channel: the
/// distance between the palette's neighbours, about.
int _spread(ColorMode colorMode) => colorMode == ColorMode.ansi256 ? 40 : 96;

/// The 4 × 4 Bayer matrix, row by row.
const _bayer = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5];

const _levels = [0, 95, 135, 175, 215, 255];

/// The colour of the 256-palette's cube and grays nearest to `r g b`.
int _nearest256(int r, int g, int b) {
  int level(int v) {
    var best = 0;
    var bestDistance = 1 << 30;
    for (var i = 0; i < 6; i++) {
      final d = (v - _levels[i]).abs();
      if (d < bestDistance) {
        bestDistance = d;
        best = i;
      }
    }
    return _levels[best];
  }

  final cr = level(r);
  final cg = level(g);
  final cb = level(b);
  final cube = (cr - r) * (cr - r) + (cg - g) * (cg - g) + (cb - b) * (cb - b);
  final mean = (r + g + b) ~/ 3;
  var gray = (mean - 8 + 5) ~/ 10;
  gray = gray < 0 ? 0 : (gray > 23 ? 23 : gray);
  final v = 8 + 10 * gray;
  final grayDistance =
      (v - r) * (v - r) + (v - g) * (v - g) + (v - b) * (v - b);
  return grayDistance < cube ? v << 16 | v << 8 | v : cr << 16 | cg << 8 | cb;
}

/// The colour of [palette] nearest to `r g b`.
int _nearest16(Int32List palette, int r, int g, int b) {
  var best = 0;
  var bestDistance = 1 << 30;
  for (var i = 0; i < 16; i++) {
    final c = palette[i];
    final dr = (c >> 16) - r;
    final dg = (c >> 8 & 0xFF) - g;
    final db = (c & 0xFF) - b;
    final d = dr * dr + dg * dg + db * db;
    if (d < bestDistance) {
      bestDistance = d;
      best = c;
    }
  }
  return best;
}

/// The nearest colour of the palette [colorMode] draws in to a `0xRRGGBB`
/// colour, null where it is not limited.
int Function(int rgb)? _snapTo(ColorMode colorMode, List<int>? palette) {
  switch (colorMode) {
    case ColorMode.ansi256:
      return (rgb) => _nearest256(rgb >> 16, rgb >> 8 & 0xFF, rgb & 0xFF);
    case ColorMode.ansi16:
      final p = _palette(colorMode, palette)!;
      return (rgb) => _nearest16(p, rgb >> 16, rgb >> 8 & 0xFF, rgb & 0xFF);
    case ColorMode.trueColor || ColorMode.none:
      return null;
  }
}

/// Every pixel of [pixels] as `0xAARRGGBB`, straight; 0 where it is
/// transparent. Blended over [background] where it is given (alpha 255
/// then), and dithered into the palette ([snap]) where the colours are
/// limited: the pixel's own place in the Bayer matrix moves its channels
/// before they are rounded.
Uint32List _grid(
  Bitmap pixels,
  int? background,
  ColorMode colorMode,
  int Function(int rgb)? snap,
) {
  final w = pixels.width;
  final h = pixels.height;
  final source = pixels.pixels;
  final grid = Uint32List(w * h);
  final spread = _spread(colorMode);
  for (var y = 0, i = 0, p = 0; y < h; y++) {
    for (var x = 0; x < w; x++, i++, p += 4) {
      var a = source[p + 3];
      var r = source[p];
      var g = source[p + 1];
      var b = source[p + 2];
      if (background != null) {
        r = (r * a + (background >> 16 & 0xFF) * (255 - a) + 127) ~/ 255;
        g = (g * a + (background >> 8 & 0xFF) * (255 - a) + 127) ~/ 255;
        b = (b * a + (background & 0xFF) * (255 - a) + 127) ~/ 255;
        a = 255;
      } else if (a == 0) {
        continue;
      }
      if (snap != null) {
        final offset = (_bayer[(y & 3) * 4 + (x & 3)] * 2 - 15) * spread ~/ 32;
        r = _clamp(r + offset);
        g = _clamp(g + offset);
        b = _clamp(b + offset);
        final c = snap(r << 16 | g << 8 | b);
        r = c >> 16;
        g = c >> 8 & 0xFF;
        b = c & 0xFF;
      }
      grid[i] = a << 24 | r << 16 | g << 8 | b;
    }
  }
  return grid;
}

int _clamp(int v) => v < 0 ? 0 : (v > 255 ? 255 : v);

/// The luma (of 255) of a pixel `0xAARRGGBB` over black, as the terminal's
/// background under a dot is taken to be.
int _lumaOver(int argb) => _luma(argb & 0xFFFFFF) * (argb >>> 24) ~/ 255;

/// The luma (of 255) from which a pixel of [grid] is ink in braille: the
/// one that parts its lumas best in two (Otsu's method: the most variance
/// between the two parts), a pixel not drawn counted as black, as the
/// terminal's background under a dot is taken to be; one luma alone parts
/// nothing, and takes [_brailleThreshold]. A fixed half of white left a
/// colour darker than it out, the purple of a picture on a dark
/// background, which is no less there.
int _inkThreshold(Uint32List grid) {
  final counts = Int32List(256);
  for (var i = 0; i < grid.length; i++) {
    counts[_lumaOver(grid[i])]++;
  }
  var total = 0;
  var sum = 0;
  for (var l = 0; l < 256; l++) {
    total += counts[l];
    sum += l * counts[l];
  }
  var below = 0;
  var belowSum = 0;
  var best = 0.0;
  var threshold = -1;
  for (var l = 0; l < 255; l++) {
    below += counts[l];
    belowSum += l * counts[l];
    final above = total - below;
    if (below == 0 || above == 0) {
      continue;
    }
    final mean0 = belowSum / below;
    final mean1 = (sum - belowSum) / above;
    final between = below * above * (mean0 - mean1) * (mean0 - mean1);
    if (between > best) {
      best = between;
      threshold = l;
    }
  }
  // ink is above the part: from the luma after it
  return threshold < 0 ? _brailleThreshold : threshold + 1;
}

int _luma(int rgb) =>
    (299 * (rgb >> 16) + 587 * (rgb >> 8 & 0xFF) + 114 * (rgb & 0xFF)) ~/ 1000;

/// The sums over every subset of a cell's pixels, to tell the best split
/// of its colours in two. A pixel is the 4-vector
/// `(r * a, g * a, b * a, a * 255)`, premultiplied, so that a transparent
/// pixel is the origin and a half transparent one is half way to it; the
/// split that costs the least in squared distance from the means is the
/// one drawn.
///
/// One of these belongs to one conversion: nothing in it is shared.
final class _Sums {
  _Sums(int pixels)
    : n = Int32List(1 << pixels),
      r = Int32List(1 << pixels),
      g = Int32List(1 << pixels),
      b = Int32List(1 << pixels),
      a = Int32List(1 << pixels),
      squares = Int64List(1 << pixels);

  final Int32List n;
  final Int32List r;
  final Int32List g;
  final Int32List b;

  /// The sums of alpha (of 255).
  final Int32List a;
  final Int64List squares;

  /// The sums of every subset of [pixels] (`0xAARRGGBB`).
  void fill(Uint32List pixels) {
    final count = pixels.length;
    for (var i = 0; i < count; i++) {
      final p = pixels[i];
      final alpha = p >>> 24;
      final cr = (p >> 16 & 0xFF) * alpha;
      final cg = (p >> 8 & 0xFF) * alpha;
      final cb = (p & 0xFF) * alpha;
      final ca = alpha * 255;
      final sq = cr * cr + cg * cg + cb * cb + ca * ca;
      final bit = 1 << i;
      for (var rest = 0; rest < bit; rest++) {
        final mask = bit | rest;
        n[mask] = n[rest] + 1;
        r[mask] = r[rest] + cr;
        g[mask] = g[rest] + cg;
        b[mask] = b[rest] + cb;
        a[mask] = a[rest] + alpha;
        squares[mask] = squares[rest] + sq;
      }
    }
  }

  /// The mean colour of the pixels in [mask], `0xAARRGGBB` straight: the
  /// mean alpha, and the colour the mean of the pixels' weighted by their
  /// alphas; 0 where none is drawn.
  int mean(int mask) {
    final count = n[mask];
    final alphas = a[mask];
    final alpha = (alphas + (count >> 1)) ~/ count;
    if (alpha == 0) {
      return 0;
    }
    final half = alphas >> 1;
    return alpha << 24 |
        (r[mask] + half) ~/ alphas << 16 |
        (g[mask] + half) ~/ alphas << 8 |
        (b[mask] + half) ~/ alphas;
  }

  /// The sum of the squared distances of the pixels in [mask] from their
  /// mean.
  double error(int mask) {
    if (mask == 0) {
      return 0;
    }
    final count = n[mask];
    final alphas = a[mask] * 255;
    return squares[mask] -
        (r[mask] * r[mask] +
                g[mask] * g[mask] +
                b[mask] * b[mask] +
                alphas * alphas) /
            count;
  }
}

// [c] with its alpha, its rgb put in the palette [snap]; not a closure of
// _blockCell, which would be allocated for each cell
int _tint(int Function(int rgb)? snap, int c) {
  if (c >>> 24 == 0) {
    return 0;
  }
  return snap == null ? c : c & 0xFF000000 | snap(c & 0xFFFFFF);
}

/// Writes the cell of [mode] showing [pixels] (`0xAARRGGBB` row by row, 0
/// for one not drawn) to [i] of [glyphs], [fgs] and [bgs]; in braille a
/// pixel of at least [threshold] luma is a dot. [sums] are the ones of
/// the split modes, [snap] the palette the colours of the cell are put
/// in.
void _blockCell(
  BlockMode mode,
  Uint32List pixels,
  int i,
  Uint32List glyphs,
  Uint32List fgs,
  Uint32List bgs, {
  required int threshold,
  required _Sums? sums,
  required int Function(int rgb)? snap,
}) {
  switch (mode) {
    case BlockMode.half:
      final top = pixels[0];
      final bottom = pixels[1];
      if (top >>> 24 == 0) {
        if (bottom >>> 24 != 0) {
          glyphs[i] = 0x2584; // ▄
          fgs[i] = bottom;
        }
        return;
      }
      glyphs[i] = 0x2580; // ▀
      fgs[i] = top;
      bgs[i] = bottom >>> 24 == 0 ? 0 : bottom;
      return;
    case BlockMode.ascii:
      final c = pixels[0];
      if (c >>> 24 != 0) {
        glyphs[i] = _ramp.codeUnitAt(_luma(c & 0xFFFFFF) * _ramp.length ~/ 256);
        fgs[i] = c;
      }
      return;
    case BlockMode.braille:
      var lit = 0;
      var count = 0;
      var alphas = 0;
      var r = 0;
      var g = 0;
      var b = 0;
      for (var k = 0; k < pixels.length; k++) {
        final c = pixels[k];
        if (c >>> 24 != 0 && _lumaOver(c) >= threshold) {
          lit |= 1 << k;
          count++;
          final a = c >>> 24;
          alphas += a;
          r += (c >> 16 & 0xFF) * a;
          g += (c >> 8 & 0xFF) * a;
          b += (c & 0xFF) * a;
        }
      }
      if (lit != 0) {
        final half = alphas >> 1;
        glyphs[i] = _brailleGlyphs[lit];
        fgs[i] = _tint(
          snap,
          (alphas + (count >> 1)) ~/ count << 24 |
              (r + half) ~/ alphas << 16 |
              (g + half) ~/ alphas << 8 |
              (b + half) ~/ alphas,
        );
      }
      return;
    case BlockMode.quadrant || BlockMode.sextant || BlockMode.octant:
      break;
  }
  final n = pixels.length;
  final full = (1 << n) - 1;
  final glyphsOf = _glyphsOf(mode);
  final first = pixels[0];
  var same = true;
  var drawn = false;
  for (var k = 0; k < n; k++) {
    final c = pixels[k];
    if (c >>> 24 != 0) {
      drawn = true;
    }
    if (c != first) {
      same = false;
    }
  }
  if (!drawn) {
    return;
  }
  if (same) {
    glyphs[i] = 0x2580; // ▀
    fgs[i] = bgs[i] = _tint(snap, first);
    return;
  }
  final s = sums!..fill(pixels);
  final splits = switch (n) {
    4 => _quadrantSplits,
    6 => _splits6,
    _ => _splits8,
  };
  var best = full;
  var bestError = double.infinity;
  for (final split in splits) {
    final error = s.error(split) + s.error(full ^ split);
    if (error < bestError) {
      best = split;
      bestError = error;
    }
  }
  if (best == full) {
    glyphs[i] = 0x2580; // ▀
    fgs[i] = bgs[i] = _tint(snap, s.mean(full));
    return;
  }
  final ink = s.mean(best);
  final rest = s.mean(full ^ best);
  if (ink >>> 24 == 0) {
    // the part not drawn is the ground: its other part is the ink
    glyphs[i] = glyphsOf[full ^ best];
    fgs[i] = _tint(snap, rest);
    return;
  }
  glyphs[i] = glyphsOf[best];
  fgs[i] = _tint(snap, ink);
  bgs[i] = _tint(snap, rest);
}
