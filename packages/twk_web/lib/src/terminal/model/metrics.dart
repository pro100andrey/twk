/// The size of a cell in device pixels and what follows from it: the one
/// place the font's measures become whole pixels.
library;

/// The font of the terminal, as the host configures it.
final class TerminalFont {
  /// A font of [family] at [size] CSS pixels.
  const TerminalFont({
    required this.family,
    required this.size,
    this.lineHeight = 1.0,
    this.letterSpacing = 0,
    this.weight = 400,
    this.boldWeight = 700,
  });

  /// The CSS font family list.
  final String family;

  /// The size in CSS pixels.
  final double size;

  /// A multiple of the font's own line height (1 is the font's).
  final double lineHeight;

  /// Extra CSS pixels between cells.
  final double letterSpacing;

  /// The CSS weight of normal text.
  final int weight;

  /// The CSS weight of bold text.
  final int boldWeight;

  @override
  bool operator ==(Object other) =>
      other is TerminalFont &&
      other.family == family &&
      other.size == size &&
      other.lineHeight == lineHeight &&
      other.letterSpacing == letterSpacing &&
      other.weight == weight &&
      other.boldWeight == boldWeight;

  @override
  int get hashCode =>
      Object.hash(family, size, lineHeight, letterSpacing, weight, boldWeight);
}

/// The cell grid's geometry at a device pixel ratio.
///
/// The cell's width and height are the font's measures times the ratio,
/// rounded once to whole device pixels (at least 1), so cells tile with no
/// seam at any ratio; the CSS size is that over the ratio. The cell size
/// the program is told (`CSI 16 t`) and the pick's geometry come from here.
final class Metrics {
  /// The grid of cells whose font advance is [advance] and line height is
  /// [lineHeight], both in CSS pixels (as measured, unrounded), at [dpr].
  factory Metrics({
    required double advance,
    required double lineHeight,
    double dpr = 1,
  }) {
    if (!(advance > 0) || !(lineHeight > 0) || !(dpr > 0)) {
      throw ArgumentError('advance, lineHeight and dpr must be positive');
    }
    return Metrics._(_whole(advance * dpr), _whole(lineHeight * dpr), dpr);
  }

  const Metrics._(this.cellWidth, this.cellHeight, this.dpr);

  static int _whole(double v) {
    final r = v.round();
    return r < 1 ? 1 : r;
  }

  /// A cell's width in device pixels.
  final int cellWidth;

  /// A cell's height in device pixels.
  final int cellHeight;

  /// Device pixels per CSS pixel.
  final double dpr;

  /// A cell's width in CSS pixels.
  double get cssCellWidth => cellWidth / dpr;

  /// A cell's height in CSS pixels.
  double get cssCellHeight => cellHeight / dpr;

  /// How many columns fit [cssWidth] CSS pixels, at least 1.
  int columnsFor(double cssWidth) => _fit(cssWidth * dpr, cellWidth);

  /// How many rows fit [cssHeight] CSS pixels, at least 1.
  int rowsFor(double cssHeight) => _fit(cssHeight * dpr, cellHeight);

  /// The width in device pixels of [columns] columns.
  int pixelWidth(int columns) => columns * cellWidth;

  /// The height in device pixels of [rows] rows.
  int pixelHeight(int rows) => rows * cellHeight;

  static int _fit(double pixels, int cell) {
    final n = (pixels / cell).floor();
    return n < 1 ? 1 : n;
  }

  @override
  bool operator ==(Object other) =>
      other is Metrics &&
      other.cellWidth == cellWidth &&
      other.cellHeight == cellHeight &&
      other.dpr == dpr;

  @override
  int get hashCode => Object.hash(cellWidth, cellHeight, dpr);
}
