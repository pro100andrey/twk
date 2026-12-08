// The Code tab's text as twk's SelectionArea selects in it
// (doc/design.md, "The mouse"): the lines of a view that paints them
// itself (highlighted tokens, line numbers, scrolled both ways), a
// SelectableSurface, so that the area selects in them as in a Text.
import 'package:twk/twk.dart';

import '../model/code_text.dart';
import '../paint.dart';

/// The lines of [code] as [onPaint] paints them, line [scroll] on the
/// first row, column [scrollX] at column [x0]: selected in by the
/// `SelectionArea` above it, which [onPaint] is told the selection of
/// (null while nothing is selected). Cells left of [x0] (the line
/// numbers) are not text. A drag past its top or bottom scrolls it by
/// [scrollBy], past its left or right edge by [scrollAcross], each saying
/// whether it moved.
final class CodeLines extends LeafRenderObjectWidget {
  const CodeLines({
    required this.code,
    required this.x0,
    required this.scroll,
    required this.scrollX,
    required this.scrollBy,
    required this.scrollAcross,
    required this.onPaint,
    super.key,
  });

  final CodeText code;
  final int x0;

  /// Read whenever a cell is turned into a line and a column: the view
  /// may scroll between two frames.
  final int Function() scroll;
  final int Function() scrollX;
  final bool Function(int rows) scrollBy;
  final bool Function(int columns) scrollAcross;
  final void Function(Painter p, (int, int)? selection) onPaint;

  @override
  RenderCodeLines createRenderObject(BuildContext context) =>
      RenderCodeLines(this);

  @override
  void updateRenderObject(BuildContext context, RenderCodeLines renderObject) {
    renderObject.update(this);
  }
}

/// What a [CodeLines] lays out and paints: as big as the constraints
/// allow.
final class RenderCodeLines extends RenderObject with SelectableSurface {
  RenderCodeLines(this._widget);

  CodeLines _widget;
  void update(CodeLines w) {
    _widget = w;
    markNeedsPaint();
  }

  (int, int)? _selection;

  @override
  bool get hasSelectableContent => _widget.code.source.isNotEmpty;

  @override
  SelectionAnchor? get firstSelectionAnchor => const TextAnchor(0);

  @override
  SelectionAnchor? get lastSelectionAnchor =>
      TextAnchor(_widget.code.source.length);

  /// The range of the source the cell [x], [y] stands for.
  (int, int) _rangeAt(int x, int y) {
    final w = _widget;
    final line = y + w.scroll();
    // the line numbers, and what the view scrolled off to the left of them
    if (x < w.x0 && line >= 0 && line < w.code.lineCount) {
      final (start, _) = w.code.line(line);
      return (start, start);
    }
    return w.code.rangeAt(line, x - w.x0 + w.scrollX());
  }

  @override
  SurfaceHit? hitTestSelection(
    int x,
    int y, {
    SelectionGranularity granularity = SelectionGranularity.grapheme,
    int? paneLock,
    WordRange? words,
  }) {
    final text = _widget.code.source;
    var (start, end) = _rangeAt(x, y);
    switch (granularity) {
      case SelectionGranularity.word when start < end && words != null:
        (start, end) = words(text, start, end);
      case SelectionGranularity.line:
        final (s, _) = _rangeAt(-1, y < 0 ? 0 : (y < height ? y : height - 1));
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
    if (range != _selection) {
      _selection = range;
      markNeedsPaint();
    }
  }

  @override
  void writeSelectedText(
    SurfaceSelection selection,
    StringSink out, {
    required bool trimTrailingBlanks,
    int? maxBytes,
  }) => writeSelectedTextRange(
    _widget.code.source,
    (selection.start as TextAnchor).offset,
    (selection.end as TextAnchor).offset,
    out,
    trim: trimTrailingBlanks,
    maxBytes: maxBytes,
  );

  @override
  bool scrollSelectionBy(int rows, int columns) {
    final a = rows != 0 && _widget.scrollBy(rows);
    final b = columns != 0 && _widget.scrollAcross(columns);
    return a || b;
  }

  @override
  bool hitTestSelf(int x, int y) => true;

  @override
  void performLayout(BoxConstraints c) {
    width = c.maxWidth < BoxConstraints.unbounded ? c.maxWidth : c.minWidth;
    height = c.maxHeight < BoxConstraints.unbounded ? c.maxHeight : c.minHeight;
  }

  @override
  void paint(PaintContext ctx) {
    final canvas = ctx.canvas
      ..save()
      ..clipRect(0, 0, width, height);
    _widget.onPaint(Painter(canvas, width, height), _selection);
    canvas.restore();
  }
}
