/// Gestures in the presses of the mouse: a [GestureDetector] tells taps,
/// double taps, long presses and drags, the deepest of those hit by a
/// press that recognises a gesture getting it.
library;

import 'dart:async';

import 'package:meta/meta.dart';
import 'package:twk_core/twk_core.dart' show HitTestBehavior, PointerShape;

import '../binding/app_binding.dart' show AppBinding;
import '../foundation/change_notifier.dart' show VoidCallback;
import '../framework/framework.dart';
import '../style/theme.dart' show ThemeData;
import 'hand.dart';
import 'mouse.dart';

/// A position, or a move, in cells: the columns `dx` and the rows `dy`, as
/// Flutter's `Offset` names them, whole.
typedef CellOffset = ({int dx, int dy});

/// A press of the left button as a [GestureDetector] tells it going down, as
/// Flutter's `TapDownDetails`: where it is, in cells.
///
/// Left out of Flutter's: `kind`, which a terminal does not report. Two
/// details are equal when their events are.
@immutable
final class TapDownDetails {
  /// A press at [event].
  const TapDownDetails(this.event);

  /// The press, the cell in the coordinates of the detector: its modifiers
  /// are the tap's.
  final PointerEvent event;

  /// The cell of the press from the top left of the detector.
  CellOffset get localPosition => (dx: event.x, dy: event.y);

  /// The cell of the press from the top left of the screen.
  CellOffset get globalPosition => (dx: event.screenX, dy: event.screenY);

  @override
  bool operator ==(Object other) =>
      other is TapDownDetails && other.event == event;

  @override
  int get hashCode => event.hashCode;

  @override
  String toString() => 'TapDownDetails($event)';
}

/// The release that ends a tap as a [GestureDetector] tells it, as Flutter's
/// `TapUpDetails`: where it is, in cells.
///
/// Left out of Flutter's: `kind`, which a terminal does not report. Two
/// details are equal when their events are.
@immutable
final class TapUpDetails {
  /// A release at [event].
  const TapUpDetails(this.event);

  /// The release, the cell in the coordinates of the detector: its button
  /// says which of the detector's `buttons` tapped.
  final PointerEvent event;

  /// The cell of the release from the top left of the detector.
  CellOffset get localPosition => (dx: event.x, dy: event.y);

  /// The cell of the release from the top left of the screen.
  CellOffset get globalPosition => (dx: event.screenX, dy: event.screenY);

  @override
  bool operator ==(Object other) =>
      other is TapUpDetails && other.event == event;

  @override
  int get hashCode => event.hashCode;

  @override
  String toString() => 'TapUpDetails($event)';
}

/// What a [GestureDetector] tells the press of a tap with.
typedef GestureTapDownCallback = void Function(TapDownDetails details);

/// What a [GestureDetector] tells the release of a tap with.
typedef GestureTapUpCallback = void Function(TapUpDetails details);

/// The start of a drag as a [GestureDetector] tells it, as Flutter's
/// `DragStartDetails`: where the press was, in cells.
///
/// Left out of Flutter's: `sourceTimeStamp` and `kind`, which a terminal
/// does not report. Two details are equal when their events are.
@immutable
final class DragStartDetails {
  /// A drag that starts at the press [event].
  const DragStartDetails(this.event);

  /// The press, the cell in the coordinates of the detector: its button and
  /// modifiers are the drag's.
  final PointerEvent event;

  /// The cell of the press from the top left of the detector.
  CellOffset get localPosition => (dx: event.x, dy: event.y);

  /// The cell of the press from the top left of the screen.
  CellOffset get globalPosition => (dx: event.screenX, dy: event.screenY);

  @override
  bool operator ==(Object other) =>
      other is DragStartDetails && other.event == event;

  @override
  int get hashCode => event.hashCode;

  @override
  String toString() => 'DragStartDetails($event)';
}

/// A move in a drag as a [GestureDetector] tells it, as Flutter's
/// `DragUpdateDetails`: where the mouse is, in cells, and the cells it
/// moved since the drag was told last.
///
/// Left out of Flutter's: `sourceTimeStamp`, `kind` and `primaryDelta`
/// (null for a pan, as it is there). Two details are equal when their events
/// and deltas are.
@immutable
final class DragUpdateDetails {
  /// A drag that moved [delta] to [event].
  const DragUpdateDetails(this.event, {this.delta = (dx: 0, dy: 0)});

  /// The drag, the cell in the coordinates of the detector.
  final PointerEvent event;

  /// The columns and rows the mouse moved since the drag was told last.
  final CellOffset delta;

  /// The cell of the mouse from the top left of the detector.
  CellOffset get localPosition => (dx: event.x, dy: event.y);

  /// The cell of the mouse from the top left of the screen.
  CellOffset get globalPosition => (dx: event.screenX, dy: event.screenY);

  @override
  bool operator ==(Object other) =>
      other is DragUpdateDetails &&
      other.event == event &&
      other.delta == delta;

  @override
  int get hashCode => Object.hash(event, delta);

  @override
  String toString() => 'DragUpdateDetails($event, ${delta.dx},${delta.dy})';
}

/// The end of a drag as a [GestureDetector] tells it, as Flutter's
/// `DragEndDetails`: where the mouse was released, in cells.
///
/// Left out of Flutter's: `velocity` and `primaryVelocity`, which are in
/// pixels per second, where a terminal has cells and reports no time. Two
/// details are equal when their events are.
@immutable
final class DragEndDetails {
  /// A drag that ends at the release [event].
  const DragEndDetails(this.event);

  /// The release (the last cell reported, where the terminal reported none),
  /// the cell in the coordinates of the detector.
  final PointerEvent event;

  /// The cell of the release from the top left of the detector.
  CellOffset get localPosition => (dx: event.x, dy: event.y);

  /// The cell of the release from the top left of the screen.
  CellOffset get globalPosition => (dx: event.screenX, dy: event.screenY);

  @override
  bool operator ==(Object other) =>
      other is DragEndDetails && other.event == event;

  @override
  int get hashCode => event.hashCode;

  @override
  String toString() => 'DragEndDetails($event)';
}

/// What a [GestureDetector] tells the start of a drag with.
typedef GestureDragStartCallback = void Function(DragStartDetails details);

/// What a [GestureDetector] tells a move in a drag with.
typedef GestureDragUpdateCallback = void Function(DragUpdateDetails details);

/// What a [GestureDetector] tells the end of a drag with.
typedef GestureDragEndCallback = void Function(DragEndDetails details);

/// Tells the gestures of the presses over [child]: taps, double taps, long
/// presses and drags.
///
/// It takes the presses of [buttons] (the left one by default), and tells
/// each gesture: a tap ([onTap]; where and with which button, [onTapDown] and
/// [onTapUp] say, with the cell in the coordinates of this widget), a double
/// tap ([onDoubleTap]), a long press ([onLongPress], [onLongPressEnd]) and a
/// drag ([onPanStart], [onPanUpdate], [onPanEnd], with the cell too). It is a
/// [Listener] underneath, hit as [behavior] says: by default where its child
/// is.
///
/// A press is a drag once the mouse moves to another cell with the button
/// held; a long press once it is held for [longPressDuration] with the
/// mouse over this widget; a tap when it is released over this widget, if
/// neither, wherever the mouse went in between. With an [onDoubleTap], a
/// tap waits [doubleTapInterval] for the next press: a tap of the same
/// button there is a double tap, else [onTap] is told of the first one,
/// before any gesture that follows it.
///
/// Detectors hit by one press, one inside another, compete for it: each
/// gesture goes to the deepest of them that recognises it (has a callback
/// for it and, for a tap or a long press, the mouse over it), and a press
/// is one gesture: once it is a drag, a long press or a tap, the others
/// get nothing of it. A press of a button one does not take goes to those
/// around it that do. A `Draggable` hit by the press competes as a
/// detector that drags. A drag or a long press whose release the terminal
/// did not report ends where the mouse was last when the next press over
/// a detector comes.
///
/// A press is declared here once, and the pointer follows from it. Where a
/// tap of the left button is told ([onTap], [onTapDown]), the pointer is the
/// hand, by [ThemeData.pointerMode], and there is no hand to remember. A
/// double tap alone, or a press of another button alone, shows none.
/// [cursor] puts a shape of its own in the hand's place, and over all of it
/// where no tap is told, so that a drag has a pointer too. [tapAt] is for
/// targets inside one row: it says which cells a tap is on, for the hand
/// and for the tap at once.
///
/// [onTapDown] is told as the left button goes down, for what answers at
/// once (a tab, a menu's title). It is told apart from the competition: a
/// tap, drag or long press of that press goes on as without it, here and
/// in the detectors inside and around it. So every detector under the
/// press is told, where only one is told [onTap]: one around another that
/// answers on its own cells gives [tapAt] to leave them out.
///
/// The intervals are timers of the app's zone, which a test's fake clock
/// moves. While it has a callback, the terminal reports presses and
/// releases, and motion with a button held for a long press or a drag (see
/// [Listener]); like a Listener, it takes the presses of every button
/// over it from the app's `InputListener`s.
///
/// A card opened by a double click and moved by a drag:
///
/// ```dart
/// var left = 0;
/// var top = 0;
/// final card = GestureDetector(
///   onDoubleTap: () => print('open'),
///   onPanUpdate: (drag) {
///     left += drag.delta.dx;
///     top += drag.delta.dy;
///   },
///   child: const Box(
///     border: Border.all(type: BorderType.rounded),
///     child: Text('card'),
///   ),
/// );
/// ```
///
/// Steps in one row, a click on those that can be reached, the hand over
/// the same cells:
///
/// ```dart
/// late int Function(int x) stepAt;
/// final steps = GestureDetector(
///   tapAt: (x, y) => stepAt(x) >= 0,
///   onTapUp: (tap) => print('step ${stepAt(tap.localPosition.dx)}'),
///   child: const Text('one  two  three'),
/// );
/// ```
///
/// See also:
///
///  * [Listener], the events of the mouse themselves.
///  * `Draggable` and `DragTarget`, a drag that carries data.
final class GestureDetector extends StatefulWidget {
  /// Tells the callbacks given of the gestures over [child].
  const GestureDetector({
    super.key,
    this.onTap,
    this.onTapDown,
    this.onTapUp,
    this.tapAt,
    this.cursor,
    this.onDoubleTap,
    this.onLongPress,
    this.onLongPressEnd,
    this.onPanStart,
    this.onPanUpdate,
    this.onPanEnd,
    this.buttons = const {0},
    this.doubleTapInterval = const Duration(milliseconds: 300),
    this.longPressDuration = const Duration(milliseconds: 500),
    this.behavior = HitTestBehavior.deferToChild,
    this.child,
  });

  /// A tap: the release, told after [onTapUp]. Which button tapped, and
  /// where, [onTapUp] says.
  final VoidCallback? onTap;

  /// The left button pressed, on a cell of a tap. Every detector under the
  /// press is told, where one is told [onTap], and no tap need follow: for
  /// what answers at once. One around another gives [tapAt] to leave out the
  /// cells of the one inside.
  final GestureTapDownCallback? onTapDown;

  /// A tap's release, on a cell of a tap, with where it is and the button:
  /// told with [onTap], before it.
  final GestureTapUpCallback? onTapUp;

  /// Whether the cell at `x`, `y` of it is a tap's: where false, the hand
  /// does not show, and a press there is told neither [onTap] nor
  /// [onTapDown], a detector around it getting it. A tap is pressed and
  /// released on such cells, so [onTap] may rely on it for the cell it is
  /// told. Null for all of it.
  final bool Function(int x, int y)? tapAt;

  /// The pointer's shape in place of the hand, whatever
  /// [ThemeData.pointerMode] says, over the cells of a tap, or over all of
  /// it with neither [onTap] nor [onTapDown]; null for the hand.
  /// `PointerShape.arrow`, for a click that presses nothing (the ground
  /// around a dialog), has the terminal report no motion for it; another
  /// shape does, as [MouseRegion.cursor].
  final PointerShape? cursor;

  /// A second tap within [doubleTapInterval] of a tap: its release.
  final VoidCallback? onDoubleTap;

  /// A press held for [longPressDuration].
  final VoidCallback? onLongPress;

  /// The release of a long press, wherever the mouse is.
  final PointerEventListener? onLongPressEnd;

  /// The start of a drag: the press, where the drag starts from.
  final GestureDragStartCallback? onPanStart;

  /// The mouse moved to another cell in a drag, wherever it is.
  final GestureDragUpdateCallback? onPanUpdate;

  /// The release that ends a drag, wherever the mouse is.
  final GestureDragEndCallback? onPanEnd;

  /// The buttons whose presses it takes: 0 left, 1 middle, 2 right, 8 to
  /// 11 the side buttons.
  final Set<int> buttons;

  /// How long after a tap's release the next press makes a double tap. It
  /// is a timer of the app: the detector needs one above it (`runApp`, or a
  /// `Cli`), see [AppBinding.startTimer].
  final Duration doubleTapInterval;

  /// How long a press is held to be a long press. It is a timer of the
  /// app: the detector needs one above it (`runApp`, or a `Cli`), see
  /// [AppBinding.startTimer].
  final Duration longPressDuration;

  /// Where it is hit.
  final HitTestBehavior behavior;

  /// What the presses are over.
  final Widget? child;

  @override
  State<GestureDetector> createState() => _GestureDetectorState();
}

/// What takes part in the presses of an app's gesture arena for a widget
/// that tells taps, long presses or drags: the state of a [GestureDetector],
/// or of a control that taps itself (`Pressable`), without a detector between.
/// What it tells is what its getters say.
mixin GestureArena<W extends StatefulWidget> on State<W> {
  /// See [GestureDetector.onTap].
  VoidCallback? get onTap => null;

  /// See [GestureDetector.onTapDown].
  GestureTapDownCallback? get onTapDown => null;

  /// See [GestureDetector.onTapUp].
  GestureTapUpCallback? get onTapUp => null;

  /// See [GestureDetector.tapAt].
  bool Function(int x, int y)? get tapAt => null;

  /// See [GestureDetector.onDoubleTap].
  VoidCallback? get onDoubleTap => null;

  /// See [GestureDetector.onLongPress].
  VoidCallback? get onLongPress => null;

  /// See [GestureDetector.onLongPressEnd].
  PointerEventListener? get onLongPressEnd => null;

  /// See [GestureDetector.onPanStart].
  GestureDragStartCallback? get onPanStart => null;

  /// See [GestureDetector.onPanUpdate].
  GestureDragUpdateCallback? get onPanUpdate => null;

  /// See [GestureDetector.onPanEnd].
  GestureDragEndCallback? get onPanEnd => null;

  /// See [GestureDetector.buttons].
  Set<int> get buttons => const {0};

  /// See [GestureDetector.doubleTapInterval].
  Duration get doubleTapInterval => const Duration(milliseconds: 300);

  /// See [GestureDetector.longPressDuration].
  Duration get longPressDuration => const Duration(milliseconds: 500);

  // the arena of the app it got a press in
  _Arena? _arena;

  // the press under way as it got it, while it competes for it: where it
  // was pressed and where the mouse was reported last
  PointerEvent? _pressed;
  PointerEvent? _last;

  // when the press is held long enough
  Timer? _longPress;

  bool get _taps => onTap != null || onTapUp != null || onDoubleTap != null;

  // whether the press under way is on a cell of a tap
  var _tapHere = true;

  /// Whether [event], a release, ends a tap: over this widget, pressed and
  /// released on cells of [GestureDetector.tapAt].
  bool _tapsAt(PointerEvent event) =>
      _taps &&
      _tapHere &&
      _contains(event) &&
      (tapAt?.call(event.x, event.y) ?? true);

  /// Whether a tap of the left button is told.
  /// Whether a tap is told, as a hand over it shows.
  bool get showsTap =>
      (onTap != null || onTapDown != null || onTapUp != null) &&
      buttons.contains(0);

  /// Whether a long press is told.
  bool get longPresses => onLongPress != null || onLongPressEnd != null;

  /// Whether a drag is told.
  bool get drags =>
      onPanStart != null || onPanUpdate != null || onPanEnd != null;

  /// Whether [event] is over this widget.
  bool _contains(PointerEvent event) {
    final box = context.findRenderObject()!;
    return event.x >= 0 &&
        event.y >= 0 &&
        event.x < box.width &&
        event.y < box.height;
  }

  /// Calls [callback] with [argument], unless it is null, as a callback of
  /// this widget's.
  void _tell<T>(void Function(T)? callback, T argument) {
    if (callback != null) {
      _arena!.tracker.guardWith(
        context.findRenderObject()!,
        callback,
        argument,
      );
    }
  }

  /// Calls [callback], unless it is null, as [_tell] does.
  void _call(VoidCallback? callback) {
    if (callback != null) {
      _arena!.tracker.guard(context.findRenderObject()!, callback);
    }
  }

  /// Tells a tap that ended with [event]: [GestureDetector.onTapUp], then
  /// [GestureDetector.onTap].
  void _tapped(PointerEvent event) {
    _tell(onTapUp, TapUpDetails(event));
    _call(onTap);
  }

  void _down(PointerEvent event) {
    _tapHere = tapAt?.call(event.x, event.y) ?? true;
    if (MouseTracker.of(context) case final tracker?) {
      final joined = (_arena = _Arena.of(tracker)).down(this, event);
      if (joined && _tapHere && event.button == 0) {
        _tell(onTapDown, TapDownDetails(event));
      }
    }
  }

  void _drag(PointerEvent event) => _arena?.drag(this, event);

  void _up(PointerEvent event) => _arena?.up(this, event);

  /// A press, as the arena takes it, told by the state that listens.
  void pressInArena(PointerEvent event) => _down(event);

  /// A release, as the arena takes it, told by the state that listens.
  void releaseInArena(PointerEvent event) => _up(event);

  /// A press, as the arena takes it; made once, not at each build: a list
  /// builds a detector a row.
  late final void Function(PointerEvent event) onGestureDown = _down;

  /// A release, as the arena takes it.
  late final void Function(PointerEvent event) onGestureUp = _up;

  /// A move of the mouse while held, as the arena takes it.
  late final void Function(PointerEvent event) onGestureDrag = _drag;

  /// Whether anything it tells needs the press.
  bool get listens => _taps || onTapDown != null || longPresses || drags;

  @override
  void dispose() {
    _arena?.leave(this);
    super.dispose();
  }
}

final class _GestureDetectorState extends State<GestureDetector>
    with GestureArena<GestureDetector> {
  @override
  VoidCallback? get onTap => widget.onTap;
  @override
  GestureTapDownCallback? get onTapDown => widget.onTapDown;
  @override
  GestureTapUpCallback? get onTapUp => widget.onTapUp;
  @override
  bool Function(int x, int y)? get tapAt => widget.tapAt;
  @override
  VoidCallback? get onDoubleTap => widget.onDoubleTap;
  @override
  VoidCallback? get onLongPress => widget.onLongPress;
  @override
  PointerEventListener? get onLongPressEnd => widget.onLongPressEnd;
  @override
  GestureDragStartCallback? get onPanStart => widget.onPanStart;
  @override
  GestureDragUpdateCallback? get onPanUpdate => widget.onPanUpdate;
  @override
  GestureDragEndCallback? get onPanEnd => widget.onPanEnd;
  @override
  Set<int> get buttons => widget.buttons;
  @override
  Duration get doubleTapInterval => widget.doubleTapInterval;
  @override
  Duration get longPressDuration => widget.longPressDuration;

  @override
  Widget build(BuildContext context) {
    final taps = showsTap;
    return handTarget(
      context,
      active: taps || widget.cursor != null,
      where: taps ? widget.tapAt : null,
      shape: widget.cursor,
      onPointerDown: listens ? onGestureDown : null,
      onPointerUp: listens ? onGestureUp : null,
      onPointerMove: longPresses || drags ? onGestureDrag : null,
      behavior: widget.behavior,
      child: widget.child,
    );
  }
}

/// Takes the press of [button] under way in [tracker]'s app as a drag of
/// a widget that is not a [GestureDetector] (a `Draggable`), unless a
/// detector hit by it took it already: the detectors get nothing more of
/// it, after the tap that waits for a second one is told. Returns whether
/// it took it. Hidden from the library's exports.
bool takeDrag(MouseTracker tracker, int button) =>
    _Arena.of(tracker).takeDrag(button);

/// What a press is once a detector took it.
enum _Gesture { tap, longPress, drag }

/// The presses of an app's mouse as its [GestureDetector]s compete for
/// them, and the tap that waits for a second one.
final class _Arena {
  /// The arena of [tracker]'s app.
  factory _Arena.of(MouseTracker tracker) =>
      _arenas[tracker] ??= _Arena._(tracker);

  _Arena._(this.tracker);

  static final _arenas = Expando<_Arena>();

  final MouseTracker tracker;

  // the press under way: its number (MouseTracker.presses) and button, the
  // detectors it was hit in that take the button, the deepest first, and
  // which took it as what
  var _press = 0;
  var _button = 0;
  final _members = <GestureArena<StatefulWidget>>[];
  _Gesture? _gesture;
  GestureArena<StatefulWidget>? _owner;

  // a tap that waits for a second one: whose, its release, and the number
  // of the press that came within the interval, if one did
  GestureArena<StatefulWidget>? _first;
  PointerEvent? _firstUp;
  Timer? _interval;
  int? _again;

  /// Whether [detector] takes part in the press.
  bool down(GestureArena<StatefulWidget> detector, PointerEvent event) {
    if (tracker.presses != _press) {
      _begin(event.button);
    } else if (event.button != _button) {
      // another button while the press's is held
      return false;
    }
    if (!detector.buttons.contains(event.button)) {
      return false;
    }
    _members.add(detector);
    detector
      .._pressed = event
      .._last = event;
    if (identical(_first, detector) && _firstUp!.button == event.button) {
      _interval!.cancel();
      _again = _press;
    }
    if (detector.longPresses) {
      detector._longPress = AppBinding.of(detector.context).startTimer(
        detector.longPressDuration,
        () => _heldLong(detector),
      );
    }
    return true;
  }

  void drag(GestureArena<StatefulWidget> detector, PointerEvent event) {
    final pressed = detector._pressed;
    if (pressed == null) {
      return;
    }
    final last = detector._last!;
    detector._last = event;
    switch (_gesture) {
      case null
          when detector.drags && (event.x != pressed.x || event.y != pressed.y):
        _take(detector, _Gesture.drag);
        detector
          .._tell(detector.onPanStart, DragStartDetails(pressed))
          .._tell(
            detector.onPanUpdate,
            DragUpdateDetails(
              event,
              delta: (dx: event.x - pressed.x, dy: event.y - pressed.y),
            ),
          );
      case _Gesture.drag
          when identical(_owner, detector) &&
              (event.x != last.x || event.y != last.y):
        detector._tell(
          detector.onPanUpdate,
          DragUpdateDetails(
            event,
            delta: (dx: event.x - last.x, dy: event.y - last.y),
          ),
        );
      case _:
    }
  }

  /// See [takeDrag].
  bool takeDrag(int button) {
    if (tracker.presses != _press) {
      _begin(button);
    } else if (_gesture != null || button != _button) {
      return false;
    }
    _take(null, _Gesture.drag);
    return true;
  }

  void up(GestureArena<StatefulWidget> detector, PointerEvent event) {
    final last = detector._last;
    if (last == null || event.button != _button) {
      return;
    }
    _leavePress(detector);
    switch (_gesture) {
      case null when detector._tapsAt(event):
        _gesture = _Gesture.tap;
        _owner = detector;
        if (identical(_first, detector) && _again == _press) {
          _first = _firstUp = _again = null;
          detector._call(detector.onDoubleTap);
        } else {
          _flush();
          if (detector.onDoubleTap == null) {
            detector._tapped(event);
          } else {
            _first = detector;
            _firstUp = event;
            _interval = AppBinding.of(
              detector.context,
            ).startTimer(detector.doubleTapInterval, _flush);
          }
        }
      case _Gesture.drag when identical(_owner, detector):
        detector._tell(detector.onPanEnd, DragEndDetails(event));
      case _Gesture.longPress when identical(_owner, detector):
        detector._tell(detector.onLongPressEnd, event);
      case _:
    }
    if (identical(_first, detector) && _again == _press) {
      // pressed again, and no double tap
      _flush();
    }
  }

  /// The press of [detector] held long enough.
  void _heldLong(GestureArena<StatefulWidget> detector) {
    detector._longPress = null;
    final last = detector._last;
    if (_gesture != null || last == null || !detector._contains(last)) {
      return;
    }
    _take(detector, _Gesture.longPress);
    detector._call(detector.onLongPress);
  }

  /// [detector] takes the press as [gesture], or a widget that is not a
  /// detector when null: the others get nothing more of it, after the tap
  /// that waits for a second one is told.
  void _take(GestureArena<StatefulWidget>? detector, _Gesture gesture) {
    _gesture = gesture;
    _owner = detector;
    for (final member in _members) {
      member._longPress?.cancel();
      member._longPress = null;
    }
    _flush();
  }

  /// Tells the tap that waits for a second one, if one does.
  void _flush() {
    final first = _first;
    final up = _firstUp;
    _first = _firstUp = _again = null;
    _interval?.cancel();
    _interval = null;
    if (first != null) {
      first._tapped(up!);
    }
  }

  /// Starts a new press of [button]; the one before ends, its drag or long
  /// press told of the end where the mouse was last, as its release was not
  /// reported.
  void _begin(int button) {
    final owner = _owner;
    final last = owner?._last;
    if (owner != null && last != null) {
      switch (_gesture) {
        case _Gesture.drag:
          owner._tell(owner.onPanEnd, DragEndDetails(last));
        case _Gesture.longPress:
          owner._tell(owner.onLongPressEnd, last);
        case _:
      }
    }
    for (final member in _members) {
      _leavePress(member);
    }
    if (_again != null) {
      _flush();
    }
    _members.clear();
    _gesture = null;
    _owner = null;
    _press = tracker.presses;
    _button = button;
  }

  /// [detector] is done with the press under way.
  void _leavePress(GestureArena<StatefulWidget> detector) {
    detector
      .._pressed = null
      .._last = null
      .._longPress?.cancel()
      .._longPress = null;
  }

  /// [detector] leaves the tree: it competes no more, and its tap that
  /// waits for a second one is not told.
  void leave(GestureArena<StatefulWidget> detector) {
    _leavePress(detector);
    _members.remove(detector);
    if (identical(_owner, detector)) {
      _owner = null;
    }
    if (identical(_first, detector)) {
      _first = _firstUp = _again = null;
      _interval?.cancel();
      _interval = null;
    }
  }
}
