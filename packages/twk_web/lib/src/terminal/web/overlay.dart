/// What is drawn over the cells: the selection, the matches of a find and
/// the underline of a link, on
/// a canvas of their own over the terminal's.
///
/// An overlay of its own because it changes with the pointer, not with the
/// rows: the renderers draw rows that changed, and a highlight that moves
/// would have to redraw every row it leaves and enters, for both adapters.
/// The cost is one more canvas, drawn when the highlights change.
library;

import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../input/selection.dart';
import '../model/metrics.dart';

/// The highlights of a frame, in the viewport's rows and columns.
final class Highlights {
  /// Highlights of the given runs and colors (`0xRRGGBB`).
  const Highlights({
    this.selection = const [],
    this.matches = const [],
    this.current = const [],
    this.link = const [],
    this.selectionColor = 0x3a5a8c,
    this.matchColor = 0xd7ba7d,
    this.currentColor = 0xf39c12,
    this.linkColor = 0x3794ff,
  });

  /// The selected cells.
  final List<CellSpan> selection;

  /// The cells of the matches of a find.
  final List<CellSpan> matches;

  /// The cells of the current match.
  final List<CellSpan> current;

  /// The cells of the link under the pointer, underlined.
  final List<CellSpan> link;

  /// The selection's color.
  final int selectionColor;

  /// The matches' color.
  final int matchColor;

  /// The current match's color.
  final int currentColor;

  /// The link underline's color.
  final int linkColor;

  /// Whether nothing is highlighted.
  bool get isEmpty =>
      selection.isEmpty && matches.isEmpty && current.isEmpty && link.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is Highlights &&
      other.selectionColor == selectionColor &&
      other.matchColor == matchColor &&
      other.currentColor == currentColor &&
      other.linkColor == linkColor &&
      _same(other.link, link) &&
      _same(other.selection, selection) &&
      _same(other.matches, matches) &&
      _same(other.current, current);

  @override
  int get hashCode =>
      Object.hash(selectionColor, matchColor, currentColor, matches.length);

  static bool _same(List<CellSpan> a, List<CellSpan> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }
}

/// A transparent canvas over the terminal's, which takes no pointer events.
final class HighlightOverlay {
  /// An overlay appended to [host], which must be positioned.
  HighlightOverlay(this.host) : canvas = web.HTMLCanvasElement(), _ctx = null {
    canvas.style.cssText =
        'position:absolute;left:0;top:0;pointer-events:none;display:block';
    host.append(canvas);
  }

  /// The element the overlay is in.
  final web.HTMLElement host;

  /// The overlay's canvas.
  final web.HTMLCanvasElement canvas;

  web.CanvasRenderingContext2D? _ctx;
  Metrics? _metrics;
  var _columns = 0;
  var _rows = 0;
  var _shown = const Highlights();

  var _left = 0.0;
  var _top = 0.0;

  /// Puts the overlay at [left], [top] CSS pixels from the host's padding
  /// box: where the terminal's canvas is, which a padded host moves off the
  /// corner.
  void place(double left, double top) {
    if (left == _left && top == _top) {
      return;
    }
    _left = left;
    _top = top;
    canvas.style
      ..left = '${left}px'
      ..top = '${top}px';
  }

  /// Sets the grid it is drawn over: the canvas has the terminal's pixel
  /// size.
  void resize(Metrics metrics, int columns, int rows) {
    if (_metrics == metrics && _columns == columns && _rows == rows) {
      return;
    }
    _metrics = metrics;
    _columns = columns;
    _rows = rows;
    canvas
      ..width = metrics.pixelWidth(columns)
      ..height = metrics.pixelHeight(rows);
    canvas.style
      ..width = '${metrics.pixelWidth(columns) / metrics.dpr}px'
      ..height = '${metrics.pixelHeight(rows) / metrics.dpr}px';
    _ctx = canvas.getContext('2d')! as web.CanvasRenderingContext2D;
    _shown = const Highlights(selectionColor: -1);
  }

  /// Draws [highlights], if they differ from what is drawn.
  void draw(Highlights highlights) {
    final m = _metrics;
    final ctx = _ctx;
    if (m == null || ctx == null || highlights == _shown) {
      return;
    }
    _shown = highlights;
    ctx.clearRect(0, 0, canvas.width.toDouble(), canvas.height.toDouble());
    _paint(ctx, m, highlights.matches, highlights.matchColor, 0.4);
    _paint(ctx, m, highlights.current, highlights.currentColor, 0.6);
    _paint(ctx, m, highlights.selection, highlights.selectionColor, 0.5);
    _underline(ctx, m, highlights.link, highlights.linkColor);
  }

  // a line of about 1 CSS pixel along the bottom of each cell run
  void _underline(
    web.CanvasRenderingContext2D ctx,
    Metrics m,
    List<CellSpan> spans,
    int color,
  ) {
    if (spans.isEmpty) {
      return;
    }
    ctx.fillStyle =
        'rgb(${color >> 16 & 255},${color >> 8 & 255},${color & 255})'.toJS;
    final thickness = m.dpr < 1 ? 1.0 : m.dpr.roundToDouble();
    for (final s in spans) {
      ctx.fillRect(
        (s.x0 * m.cellWidth).toDouble(),
        ((s.y + 1) * m.cellHeight) - thickness - 1,
        ((s.x1 - s.x0) * m.cellWidth).toDouble(),
        thickness,
      );
    }
  }

  void _paint(
    web.CanvasRenderingContext2D ctx,
    Metrics m,
    List<CellSpan> spans,
    int color,
    double alpha,
  ) {
    if (spans.isEmpty) {
      return;
    }
    ctx.fillStyle =
        'rgba(${color >> 16 & 255},${color >> 8 & 255},${color & 255},$alpha)'
            .toJS;
    for (final s in spans) {
      ctx.fillRect(
        (s.x0 * m.cellWidth).toDouble(),
        (s.y * m.cellHeight).toDouble(),
        ((s.x1 - s.x0) * m.cellWidth).toDouble(),
        m.cellHeight.toDouble(),
      );
    }
  }

  /// Removes the canvas.
  void dispose() => canvas.remove();
}
