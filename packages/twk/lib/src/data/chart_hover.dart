/// What tells a chart's mouse hover: [ChartHover].
library;

import 'package:twk_core/twk_core.dart' show RenderObject;

import '../framework/framework.dart';
import '../gestures/mouse.dart';

/// A [MouseRegion] around the chart [child], which calls [onHover] with what
/// [at] finds under the mouse in the chart's render object, each time that
/// changes; null when the mouse leaves it, or comes over no bar.
///
/// A leaf's widget cannot put a region around its own render object, so
/// the chart is built as a region over its leaf; the hit mapping is the
/// render object's own, next to its paint.
final class ChartHover extends StatefulWidget {
  /// Asks [at] for what is under the mouse in the render object of [child].
  const ChartHover({
    required this.at,
    required this.onHover,
    required this.child,
    super.key,
  });

  /// What is at the cell `x`, `y` of the chart's render object, null for
  /// nothing there: a value that is equal when it is the same bar.
  final Object? Function(RenderObject chart, int x, int y) at;

  /// Told what is under the mouse, as it changes.
  final void Function(Object? at) onHover;

  /// The chart.
  final Widget child;

  @override
  State<ChartHover> createState() => _ChartHoverState();
}

final class _ChartHoverState extends State<ChartHover> {
  Object? _last;

  void _move(PointerEvent event) {
    final region = context.findRenderObject();
    final chart = region is RenderMouseRegion ? region.child : null;
    _set(chart == null ? null : widget.at(chart, event.x, event.y));
  }

  void _set(Object? now) {
    if (now != _last) {
      _last = now;
      widget.onHover(now);
    }
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: _move,
    onHover: _move,
    onExit: (_) => _set(null),
    child: widget.child,
  );
}
