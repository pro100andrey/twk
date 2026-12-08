/// What the code view tests show widgets on: a screen of their own, built,
/// laid out and painted as a frame does, read cell by cell.
library;

import 'package:twk/twk.dart';
import 'package:twk_test/twk_test.dart';

/// A widget tree on a screen of width × height cells, whose canvas
/// takes ambiguous characters as `ambiguousWidth` columns..
final class Painted {
  Painted(Widget widget, int width, int height, {int ambiguousWidth = 1})
    : shot = Shot(widget, width, height, ambiguousWidth: ambiguousWidth);

  /// The screen and its emulator.
  final Shot shot;

  /// Shows [widget] in place of the one shown, and runs a frame.
  void pump(Widget widget) => shot.pump(widget);

  /// The rows of the screen, without the blanks that end them.
  List<String> get rows => shot.rows;

  /// The text color of the cell at [x], [y].
  Color fg(int x, int y) => shot.vt.cell(x, y).fgColor;

  /// The [Attr] bits of the cell at [x], [y].
  int attrs(int x, int y) => shot.vt.cell(x, y).attrs;

  /// The background of the cell at [x], [y], as the emulator keeps it.
  int bg(int x, int y) => shot.vt.cell(x, y).bg;
}
