import 'dart:typed_data';

import 'package:twk/twk.dart' show Marker;

import 'bitmap.dart';
import 'scale.dart';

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
/// for the colour of what is under the cell.
final class BlockCell {
  /// A cell showing [glyph] in [fg] on [bg].
  const BlockCell(this.glyph, {this.fg, this.bg});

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

  @override
  bool operator ==(Object other) =>
      other is BlockCell &&
      other.glyph == glyph &&
      other.fg == fg &&
      other.bg == bg;

  @override
  int get hashCode => Object.hash(glyph, fg, bg);

  @override
  String toString() {
    String hex(int? c) =>
        c == null ? '-' : '#${c.toRadixString(16).padLeft(6, '0')}';
    return 'BlockCell($glyph ${hex(fg)} on ${hex(bg)})';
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
/// See also:
///
///  * `Image`, the widget, which draws one of these where the terminal
///    shows no images.
final class BlockImage {
  /// [image] fitted to a box of [columns] × [rows] cells of [cell]'s size,
  /// as [fit] says (`CellFit`), each cell drawing [mode]'s pixels of it.
  ///
  /// A pixel whose alpha is below 128 is not drawn, one above it drawn as
  /// it is; where [background] (`0xRRGGBB`) is given, every pixel is
  /// blended over it and drawn.
  factory BlockImage(
    Bitmap image, {
    required int columns,
    required int rows,
    CellSize cell = CellSize.fallback,
    ImageFit fit = ImageFit.contain,
    BlockMode mode = BlockMode.half,
    int? background,
  }) {
    final fitted = CellFit(
      image.width,
      image.height,
      columns: columns,
      rows: rows,
      cell: cell,
      fit: fit,
    );
    final across = mode.across;
    final down = mode.down;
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
    return BlockImage.fromPixels(pixels, mode: mode, background: background);
  }

  /// The cells of [pixels] as they are, a cell for each [BlockMode.across] ×
  /// [BlockMode.down] of them; those past its
  /// right or bottom edge are not drawn.
  ///
  /// [background] as for the default constructor.
  factory BlockImage.fromPixels(
    Bitmap pixels, {
    BlockMode mode = BlockMode.half,
    int? background,
  }) {
    final across = mode.across;
    final down = mode.down;
    final columns = (pixels.width + across - 1) ~/ across;
    final rows = (pixels.height + down - 1) ~/ down;
    // Each pixel as 0xRRGGBB, -1 where it is not drawn.
    int at(int x, int y) {
      if (x >= pixels.width || y >= pixels.height) {
        return -1;
      }
      final argb = pixels.pixel(x, y);
      final a = argb >>> 24;
      if (background == null) {
        return a < 128 ? -1 : argb & 0xFFFFFF;
      }
      var rgb = 0;
      for (var shift = 16; shift >= 0; shift -= 8) {
        final v = argb >> shift & 0xFF;
        final b = background >> shift & 0xFF;
        rgb |= (v * a + b * (255 - a) + 127) ~/ 255 << shift;
      }
      return rgb;
    }

    final threshold = mode == BlockMode.braille
        ? _inkThreshold(pixels, at)
        : _brailleThreshold;
    final cells = List<BlockCell>.filled(columns * rows, BlockCell.empty);
    final cellPixels = Int32List(across * down);
    var cellIndex = 0;
    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < columns; column++) {
        final x = column * across;
        final y = row * down;
        var k = 0;
        for (var dy = 0; dy < down; dy++) {
          for (var dx = 0; dx < across; dx++) {
            cellPixels[k++] = at(x + dx, y + dy);
          }
        }
        cells[cellIndex++] = _blockCell(
          mode,
          cellPixels,
          threshold: threshold,
        );
      }
    }
    return BlockImage._(columns, rows, List.unmodifiable(cells));
  }

  BlockImage._(this.columns, this.rows, this.cells)
    : glyphs = _glyphCodes(cells);

  static List<int> _glyphCodes(List<BlockCell> cells) {
    final codes = Uint32List(cells.length);
    for (var i = 0; i < cells.length; i++) {
      final glyph = cells[i].glyph;
      codes[i] = glyph.length == 1 ? glyph.codeUnitAt(0) : glyph.runes.first;
    }
    return codes.asUnmodifiableView();
  }

  /// The cells it takes across.
  final int columns;

  /// The cells it takes down.
  final int rows;

  /// The cells, row by row.
  final List<BlockCell> cells;

  /// The code point of each cell's [BlockCell.glyph], row by row: what a
  /// paint draws, without taking it from the string each time.
  final List<int> glyphs;

  /// The cell at [column] and [row], from the top left.
  BlockCell cellAt(int column, int row) => cells[row * columns + column];

  /// The rows of cells as text with SGR colours (24-bit), each ending with
  /// the colours reset, to write to a terminal as they are.
  List<String> toAnsi() => [
    for (var row = 0; row < rows; row++) _ansiRow(row),
  ];

  String _ansiRow(int row) {
    final out = StringBuffer();
    int? fg;
    int? bg;
    var styled = false;
    for (var column = 0; column < columns; column++) {
      final cell = cellAt(column, row);
      if (cell.glyph != ' ' && cell.fg != fg) {
        fg = cell.fg;
        out.write(_sgr(38, fg));
        styled = true;
      }
      if (cell.bg != bg) {
        bg = cell.bg;
        out.write(_sgr(48, bg));
        styled = true;
      }
      out.write(cell.glyph);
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

BlockCell _half(int top, int bottom) {
  if (top < 0) {
    return bottom < 0 ? BlockCell.empty : BlockCell('▄', fg: bottom);
  }
  return BlockCell('▀', fg: top, bg: bottom < 0 ? null : bottom);
}

/// The glyph strings of each of [marker]'s patterns.
List<String> _glyphs(Marker marker) => List.unmodifiable([
  for (var p = 0; p < marker.patterns; p++)
    String.fromCharCode(marker.glyphOf(p)),
]);

final List<String> _quadrantGlyphs = _glyphs(Marker.quadrant);
final List<String> _sextantGlyphs = _glyphs(Marker.sextant);
final List<String> _octantGlyphs = _glyphs(Marker.octant);
final List<String> _brailleGlyphs = _glyphs(Marker.braille);

/// The glyphs a cell of [mode] shows by the pixels in its ink: bit `k` the
/// pixel `k`, row by row from the top left.
List<String> _glyphsOf(BlockMode mode) => switch (mode) {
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

/// The luma (of 255) from which a pixel of [pixels] is ink in braille: the
/// one that parts its lumas best in two (Otsu's method: the most variance
/// between the two parts), a pixel not drawn ([at] negative) counted as
/// black, as the terminal's background under a dot is taken to be; one
/// luma alone parts nothing, and takes [_brailleThreshold]. A fixed half of
/// white left a colour darker than it out, the purple of a picture on a
/// dark background, which is no less there.
int _inkThreshold(Bitmap pixels, int Function(int x, int y) at) {
  final counts = Int32List(256);
  for (var y = 0; y < pixels.height; y++) {
    for (var x = 0; x < pixels.width; x++) {
      final c = at(x, y);
      counts[c < 0 ? 0 : _luma(c)]++;
    }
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
/// of its colours in two.
final class _Sums {
  _Sums(int pixels)
    : n = Int32List(1 << pixels),
      r = Int32List(1 << pixels),
      g = Int32List(1 << pixels),
      b = Int32List(1 << pixels),
      squares = Int32List(1 << pixels);

  final Int32List n;
  final Int32List r;
  final Int32List g;
  final Int32List b;
  final Int32List squares;

  /// The sums of every subset of [pixels]; one not drawn (negative) counts
  /// as black.
  void fill(List<int> pixels) {
    final count = pixels.length;
    for (var i = 0; i < count; i++) {
      final p = pixels[i];
      final c = p < 0 ? 0 : p;
      final cr = c >> 16;
      final cg = c >> 8 & 0xFF;
      final cb = c & 0xFF;
      final sq = cr * cr + cg * cg + cb * cb;
      final bit = 1 << i;
      for (var rest = 0; rest < bit; rest++) {
        final mask = bit | rest;
        n[mask] = n[rest] + 1;
        r[mask] = r[rest] + cr;
        g[mask] = g[rest] + cg;
        b[mask] = b[rest] + cb;
        squares[mask] = squares[rest] + sq;
      }
    }
  }

  /// The mean colour of the pixels in [mask].
  int mean(int mask) {
    final count = n[mask];
    final half = count >> 1;
    return (r[mask] + half) ~/ count << 16 |
        (g[mask] + half) ~/ count << 8 |
        (b[mask] + half) ~/ count;
  }

  /// The sum of the squared distances of the pixels in [mask] from their
  /// mean.
  double error(int mask) {
    if (mask == 0) {
      return 0;
    }
    final count = n[mask];
    return squares[mask] -
        (r[mask] * r[mask] + g[mask] * g[mask] + b[mask] * b[mask]) / count;
  }
}

final _sums4 = _Sums(4);
final _sums6 = _Sums(6);
final _sums8 = _Sums(8);

/// The cell of [mode] showing [pixels] (row by row, -1 for one not drawn);
/// in braille a pixel of at least [threshold] luma is a dot.
BlockCell _blockCell(
  BlockMode mode,
  List<int> pixels, {
  int threshold = _brailleThreshold,
}) {
  switch (mode) {
    case BlockMode.half:
      return _half(pixels[0], pixels[1]);
    case BlockMode.ascii:
      final c = pixels[0];
      return c < 0
          ? BlockCell.empty
          : BlockCell(_ramp[_luma(c) * _ramp.length ~/ 256], fg: c);
    case BlockMode.braille:
      var lit = 0;
      var count = 0;
      var r = 0;
      var g = 0;
      var b = 0;
      for (var i = 0; i < pixels.length; i++) {
        final c = pixels[i];
        if (c >= 0 && _luma(c) >= threshold) {
          lit |= 1 << i;
          count++;
          r += c >> 16;
          g += c >> 8 & 0xFF;
          b += c & 0xFF;
        }
      }
      if (lit == 0) {
        return BlockCell.empty;
      }
      final half = count >> 1;
      final fg =
          (r + half) ~/ count << 16 |
          (g + half) ~/ count << 8 |
          (b + half) ~/ count;
      return BlockCell(_brailleGlyphs[lit], fg: fg);
    case BlockMode.quadrant || BlockMode.sextant || BlockMode.octant:
      break;
  }
  final n = pixels.length;
  final full = (1 << n) - 1;
  final glyphs = _glyphsOf(mode);
  final first = pixels[0];
  var same = first >= 0;
  var drawn = 0;
  var count = 0;
  var r = 0;
  var g = 0;
  var b = 0;
  for (var i = 0; i < n; i++) {
    final c = pixels[i];
    if (c >= 0) {
      drawn |= 1 << i;
      count++;
      r += c >> 16;
      g += c >> 8 & 0xFF;
      b += c & 0xFF;
      if (c != first) {
        same = false;
      }
    } else {
      same = false;
    }
  }
  if (drawn == 0) {
    return BlockCell.empty;
  }
  if (drawn != full) {
    final half = count >> 1;
    final fg =
        (r + half) ~/ count << 16 |
        (g + half) ~/ count << 8 |
        (b + half) ~/ count;
    return BlockCell(glyphs[drawn], fg: fg);
  }
  if (same) {
    return BlockCell('▀', fg: first, bg: first);
  }
  final sums = switch (n) {
    4 => _sums4,
    6 => _sums6,
    _ => _sums8,
  }..fill(pixels);
  final splits = switch (n) {
    4 => _quadrantSplits,
    6 => _splits6,
    _ => _splits8,
  };
  var best = full;
  var bestError = double.infinity;
  for (final split in splits) {
    final error = sums.error(split) + sums.error(full ^ split);
    if (error < bestError) {
      best = split;
      bestError = error;
    }
  }
  if (best == full) {
    final c = sums.mean(full);
    return BlockCell('▀', fg: c, bg: c);
  }
  return BlockCell(
    glyphs[best],
    fg: sums.mean(best),
    bg: sums.mean(full ^ best),
  );
}
