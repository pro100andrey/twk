/// A font as it is drawn: the host's choice measured at a device pixel ratio.
library;

import 'metrics.dart';

/// A [TerminalFont] with what measuring it gave: the cell grid's [metrics],
/// the unrounded advance of a glyph and the baseline's place in the cell,
/// everything a renderer needs to put a glyph in a cell.
///
/// Measuring needs a browser (a canvas's `measureText`), so the adapter
/// makes one; the renderers and their tests take it as a value.
final class ResolvedFont {
  /// A font of [font]'s family, weights and size at [metrics]'s ratio, whose
  /// glyphs advance [advance] device pixels and whose baseline is [baseline]
  /// device pixels below the top of a cell.
  const ResolvedFont({
    required this.font,
    required this.metrics,
    required this.advance,
    required this.baseline,
  });

  /// What the host asked for.
  final TerminalFont font;

  /// The cell grid's geometry at the ratio measured.
  final Metrics metrics;

  /// A glyph's advance in device pixels, as the font has it (a cell is that
  /// rounded, plus the letter spacing).
  final double advance;

  /// The baseline's distance from the cell's top, in device pixels.
  final double baseline;

  /// The CSS `font` of a run in this font at the ratio: the size in device
  /// pixels, so that the atlas and the 2D canvas draw at the canvas's own
  /// resolution.
  String css({bool bold = false, bool italic = false}) {
    final weight = bold ? font.boldWeight : font.weight;
    return '${italic ? 'italic ' : ''}$weight '
        '${font.size * metrics.dpr}px ${font.family}';
  }

  /// The extra distance between glyphs, in device pixels, that makes a run of
  /// them advance exactly a cell a glyph (negative where the cell is
  /// narrower than the font's advance).
  double get letterSpacing => metrics.cellWidth - advance;
}
