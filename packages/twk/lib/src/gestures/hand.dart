/// The pointer over what a click presses, by one rule for every tap target:
/// [HandOver].
library;

import 'package:twk_core/twk_core.dart' show HitTestBehavior, PointerShape;

import '../binding/terminal_status.dart';
import '../framework/framework.dart';
import '../style/theme.dart';
import 'mouse.dart';

/// The hand (`PointerShape.pointer`) over what a click presses, by the one
/// rule of [ThemeData.pointerMode], or [shape] in its place. A
/// `GestureDetector` shows it from its taps: this is for what presses
/// otherwise, a menu's press, drag and release.
///
/// Over [child] where [active], else over the cells [where] says yes to
/// (`x` and `y` in [child]'s own coordinates: a tab, not the bar around
/// it); the theme's [PointerMode.off] shows none, and the others ask for the
/// motion as [TerminalStatus.handAsksMotion] says. It is a [MouseRegion] in
/// every mode and every state, so that a theme or a state changing does not
/// rebuild [child] from nothing.
final class HandOver extends StatelessWidget {
  /// [child] with the hand over it while [active], or over the cells
  /// [where] gives.
  const HandOver({
    required this.child,
    super.key,
    this.active = true,
    this.where,
    this.shape,
    this.behavior = HitTestBehavior.deferToChild,
  });

  /// Whether [child] is pressed by a click; false for none.
  final bool active;

  /// Whether the cell at `x`, `y` of [child] is pressed by a click; null
  /// for all of it.
  final bool Function(int x, int y)? where;

  /// The shape in place of the hand, whatever the theme says;
  /// `PointerShape.arrow` asks for no motion, another does. Null for the
  /// hand.
  final PointerShape? shape;

  /// Where the mouse is in it.
  final HitTestBehavior behavior;

  /// What is pressed.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final hand = _Hand(context, active, where, shape);
    return MouseRegion(
      cursor: hand.cursor,
      cursorAt: hand.cursorAt,
      cursorAsksMotion: hand.asksMotion,
      behavior: behavior,
      child: child,
    );
  }
}

/// A [PointerTarget] over [child] that is what a [HandOver] with [active],
/// [where] and [shape] is around a [Listener] with the callbacks, in one
/// render object: the hand over what [where] says (all of it when null)
/// while [active].
PointerTarget handTarget(
  BuildContext context, {
  required Widget? child,
  bool active = true,
  bool Function(int x, int y)? where,
  PointerShape? shape,
  HitTestBehavior behavior = HitTestBehavior.deferToChild,
  PointerEventListener? onPointerDown,
  PointerEventListener? onPointerUp,
  PointerEventListener? onPointerMove,
  PointerEventListener? onEnter,
  PointerEventListener? onExit,
}) {
  final hand = _Hand(context, active, where, shape);
  return PointerTarget(
    onPointerDown: onPointerDown,
    onPointerUp: onPointerUp,
    onPointerMove: onPointerMove,
    onEnter: onEnter,
    onExit: onExit,
    cursor: hand.cursor,
    cursorAt: hand.cursorAt,
    cursorAsksMotion: hand.asksMotion,
    behavior: behavior,
    child: child,
  );
}

// what a hand over a region is, by the theme and the terminal
final class _Hand {
  _Hand(
    BuildContext context,
    bool active,
    bool Function(int x, int y)? where,
    PointerShape? own,
  ) {
    final mode = own == null && active ? Theme.of(context).pointerMode : null;
    final shown = active && mode != PointerMode.off
        ? own ?? PointerShape.pointer
        : null;
    cursor = where == null ? shown : null;
    cursorAt = shown != null && where != null ? _at(where, shown) : null;
    asksMotion = own == null
        ? mode != null &&
              (TerminalStatus.of(context)?.handAsksMotion(mode) ?? false)
        : own != PointerShape.arrow;
  }

  late final PointerShape? cursor;
  late final PointerShape? Function(int x, int y)? cursorAt;
  late final bool asksMotion;

  // apart from build, whose every call would else make the closure's context
  static PointerShape? Function(int x, int y) _at(
    bool Function(int x, int y) where,
    PointerShape shown,
  ) =>
      (x, y) => where(x, y) ? shown : null;
}
