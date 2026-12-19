/// Reading cells out of the emulator, the one place the oracle runners do:
/// when `TerminalLine`'s layout changes, only this file does.
library;

import 'package:twk_core/twk_core.dart' show Color, StyleId, kCont, kWide;
import 'package:twk_term/twk_term.dart';

import '../scene.dart';

/// One cell as the runners compare it.
final class Cell {
  /// A cell.
  const Cell({
    required this.text,
    required this.fg,
    required this.bg,
    required this.ul,
    required this.attrs,
    required this.link,
    required this.wide,
    required this.cont,
  });

  /// The cell's text (empty for the second half of a wide glyph; a blank is
  /// a space).
  final String text;

  /// Foreground, as `Color.value`.
  final int fg;

  /// Background, as `Color.value`.
  final int bg;

  /// Underline color, as `Color.value`.
  final int ul;

  /// `Attr` bits.
  final int attrs;

  /// The hyperlink target.
  final String? link;

  /// The first half of a two-column glyph.
  final bool wide;

  /// The second half of one.
  final bool cont;
}

Cell _cell(TerminalEmulator t, int glyph, int style) {
  final id = StyleId(style);
  final s = t.styles;
  return Cell(
    text: (glyph & kCont) != 0 ? '' : t.glyphs.stringOf(glyph),
    fg: s.fgOf(id).value,
    bg: s.bgOf(id).value,
    ul: s.underlineColorOf(id).value,
    attrs: s.attrsOf(id),
    link: s.linkOf(id),
    wide: (glyph & kWide) != 0,
    cont: (glyph & kCont) != 0,
  );
}

/// The cells of the screen's row [y].
List<Cell> screenCells(Scene s, int y) {
  final line = s.t.line(y);
  return [
    for (var x = 0; x < s.width; x++)
      _cell(s.t, line.glyphAt(x), line.styleAt(x)),
  ];
}

/// Whether screen row [y] ended wrapped onto the next.
bool screenWrapped(Scene s, int y) => s.t.line(y).wrapped;

/// How many rows the scrollback holds.
int scrollbackLength(Scene s) => s.t.scrollbackLength;

/// The cells of scrollback row [i], 0 the oldest.
List<Cell> scrollbackCells(Scene s, int i) {
  final line = s.t.scrollbackLine(i);
  return [
    for (var x = 0; x < line.width; x++)
      _cell(s.t, line.glyphAt(x), line.styleAt(x)),
  ];
}

/// Whether scrollback row [i] ended wrapped.
bool scrollbackWrapped(Scene s, int i) => s.t.scrollbackLine(i).wrapped;

/// The color a palette entry, or the default, is as `Color.value`.
int indexedValue(int i) => Color.indexed(i).value;

/// An RGB color as `Color.value`.
int rgbValue(int r, int g, int b) => Color.rgb(r, g, b).value;

/// The value of the default color.
int get defaultValue => Color.defaultColor.value;
