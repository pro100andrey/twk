/// The scrollbar over the terminal's right edge: a track and a thumb of the
/// scrollback's position, dragged or clicked to scroll.
library;

import 'dart:async';

import 'package:web/web.dart' as web;

import '../input/pointer_input.dart' show ScrollbarGeometry;

const _mouseMove = web.EventStreamProvider<web.MouseEvent>('mousemove');
const _mouseUp = web.EventStreamProvider<web.MouseEvent>('mouseup');

/// A scrollbar in [host], over the terminal (which keeps its columns: it is
/// an overlay), shown while the scrollback holds lines.
///
/// [onScrollTo] is told the offset a drag or click asks for (lines back
/// from the bottom); the host moves the viewport and calls [update] with the
/// result.
final class ScrollbarOverlay {
  /// A scrollbar appended to [host], which must be positioned.
  ScrollbarOverlay(this.host, this.onScrollTo)
    : track = web.HTMLDivElement(),
      thumb = web.HTMLDivElement() {
    track.style.cssText =
        'position:absolute;top:0;left:0;width:$width'
        'px;display:none;z-index:2';
    thumb.style.cssText =
        'position:absolute;left:2px;right:2px;top:0;border-radius:3px;'
        'background:rgba(121,121,121,0.45);cursor:default';
    track.append(thumb);
    host.append(track);
    _subscriptions.addAll([
      thumb.onMouseDown.listen(_grab),
      track.onMouseDown.listen(_page),
      thumb.onMouseEnter.listen((_) => _paint(true)),
      thumb.onMouseLeave.listen((_) => _paint(false)),
    ]);
  }

  /// The track's width in CSS pixels.
  static const width = 10;

  /// The element the scrollbar is in.
  final web.HTMLElement host;

  /// Told the offset the user asks for.
  final void Function(int offset) onScrollTo;

  /// The track.
  final web.HTMLDivElement track;

  /// The thumb.
  final web.HTMLDivElement thumb;

  final _subscriptions = <StreamSubscription<void>>[];
  StreamSubscription<void>? _moves;
  StreamSubscription<void>? _ups;
  ScrollbarGeometry? _geometry;
  var _dragging = false;
  var _grabY = 0.0;

  /// Whether the track is shown.
  bool get visible => _geometry?.visible ?? false;

  /// Whether the thumb is being dragged.
  bool get dragging => _dragging;

  var _left = 0.0;
  var _top = 0.0;

  /// Puts the track on the terminal's right edge, [right] CSS pixels from the
  /// host's padding box's left, its top at [top]: the canvas's, which a
  /// padded host moves off the corner.
  void place(double right, double top) {
    final left = right - width;
    if (left == _left && top == _top) {
      return;
    }
    _left = left;
    _top = top;
    track.style
      ..left = '${left}px'
      ..top = '${top}px';
  }

  /// Shows the thumb where [geometry] says (hides the track where there is
  /// nothing to scroll).
  void update(ScrollbarGeometry geometry) {
    _geometry = geometry;
    track.style.display = geometry.visible ? 'block' : 'none';
    if (!geometry.visible) {
      return;
    }
    track.style.height = '${geometry.trackHeight}px';
    thumb.style
      ..height = '${geometry.thumbHeight}px'
      ..top = '${geometry.thumbTop}px';
  }

  void _paint(bool strong) {
    thumb.style.background = strong || _dragging
        ? 'rgba(121,121,121,0.7)'
        : 'rgba(121,121,121,0.45)';
  }

  void _grab(web.MouseEvent e) {
    final g = _geometry;
    if (g == null || e.button != 0) {
      return;
    }
    e
      ..preventDefault()
      ..stopPropagation();
    _dragging = true;
    _grabY = e.clientY - thumb.getBoundingClientRect().top;
    _paint(true);
    _moves = _mouseMove.forTarget(web.document).listen(_drag);
    _ups = _mouseUp.forTarget(web.document).listen((_) => _release());
  }

  void _drag(web.MouseEvent e) {
    final g = _geometry;
    if (g == null) {
      return;
    }
    final top = e.clientY - track.getBoundingClientRect().top - _grabY;
    onScrollTo(g.offsetFor(top));
  }

  void _release() {
    _dragging = false;
    unawaited(_moves?.cancel());
    unawaited(_ups?.cancel());
    _moves = _ups = null;
    _paint(false);
  }

  // a click on the track jumps the thumb's middle there
  void _page(web.MouseEvent e) {
    final g = _geometry;
    if (g == null || e.button != 0 || e.target == thumb) {
      return;
    }
    e
      ..preventDefault()
      ..stopPropagation();
    final y = e.clientY - track.getBoundingClientRect().top;
    onScrollTo(g.offsetFor(y - g.thumbHeight / 2));
  }

  /// Removes the scrollbar and stops listening.
  void dispose() {
    _release();
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    _subscriptions.clear();
    track.remove();
  }
}
