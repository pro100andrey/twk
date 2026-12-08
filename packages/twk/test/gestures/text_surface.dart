// A render object of a test that is a SelectableSurface of one text: what
// the tests' painted logs, grids and words are, so that the area is tried on
// objects whose text and cells are plain.
import 'dart:math' show min;

import 'package:twk/twk.dart';

/// A surface whose places are offsets into [selectableText]; what a
/// subclass adds is where a cell is ([selectableRangeAt]) and how it paints.
abstract class RenderTextSurface extends RenderObject with SelectableSurface {
  /// Its text, one string for all its rows, a line break between two rows.
  String get selectableText;

  /// The range of [selectableText] the cell [x], [y] stands for, as
  /// `RenderParagraph.textRangeAt` gives it.
  (int, int) selectableRangeAt(int x, int y);

  /// Scrolls its rows by [rows]; whether they moved.
  bool scrollRows(int rows) => false;

  /// Scrolls its columns by [columns]; whether they moved.
  bool scrollColumns(int columns) => false;

  (int, int)? _selection;
  var _pen = const Pen();

  /// The range of [selectableText] selected; null when none of it is.
  (int, int)? get selection => _selection;

  /// [style], merged with the selection's when [offset] is selected.
  Style selectionStyleAt(int offset, Style style) {
    final s = _selection;
    return s != null && offset >= s.$1 && offset < s.$2
        ? style.merge(
            Style(
              fg: _pen.fg,
              bg: _pen.bg,
              fgAlpha: _pen.fgAlpha,
              bgAlpha: _pen.bgAlpha,
              attrs: _pen.attrs,
              underlineColor: _pen.underlineColor == Color.defaultColor
                  ? null
                  : _pen.underlineColor,
            ),
          )
        : style;
  }

  @override
  bool get hasSelectableContent => selectableText.isNotEmpty;

  @override
  SelectionAnchor? get firstSelectionAnchor => const TextAnchor(0);

  @override
  SelectionAnchor? get lastSelectionAnchor => TextAnchor(selectableText.length);

  @override
  SurfaceHit? hitTestSelection(
    int x,
    int y, {
    SelectionGranularity granularity = SelectionGranularity.grapheme,
    int? paneLock,
    WordRange? words,
  }) {
    final text = selectableText;
    var (start, end) = selectableRangeAt(x, y);
    switch (granularity) {
      case SelectionGranularity.word when start < end && words != null:
        (start, end) = words(text, start, end);
      case SelectionGranularity.line:
        final last = height - 1;
        final (s, _) = selectableRangeAt(-1, y < 0 ? 0 : min(y, last));
        (start, end) = selectionLineAt(text, s);
      case _:
    }
    return (start: TextAnchor(start), end: TextAnchor(end), paneId: null);
  }

  @override
  void applySelection(SurfaceSelection? selection, Pen pen) {
    final range = selection == null
        ? null
        : (
            (selection.start as TextAnchor).offset,
            (selection.end as TextAnchor).offset,
          );
    if (range == _selection && pen == _pen) {
      return;
    }
    _selection = range;
    _pen = pen;
    markNeedsPaint();
  }

  @override
  void writeSelectedText(
    SurfaceSelection selection,
    StringSink out, {
    required bool trimTrailingBlanks,
    int? maxBytes,
  }) => writeSelectedTextRange(
    selectableText,
    (selection.start as TextAnchor).offset,
    (selection.end as TextAnchor).offset,
    out,
    trim: trimTrailingBlanks,
    maxBytes: maxBytes,
  );

  @override
  bool scrollSelectionBy(int rows, int columns) {
    final a = rows != 0 && scrollRows(rows);
    final b = columns != 0 && scrollColumns(columns);
    return a || b;
  }
}
