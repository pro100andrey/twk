import 'package:twk_core/twk_core.dart' show Clock;

import '../framework/framework.dart';
import 'mouse.dart' show PointerEvent;

// Examples can assume:
// late PointerEvent event;
// late Clock clock;

/// Counts the presses of a double or triple click: one more than the press
/// before it when it comes on the same cell of the screen within [interval]
/// of that one's release, up to three, after which the count starts again.
///
/// It reads the app's [Clock] (`AppBinding.twkApp.clock`, a fake one in a
/// test) and starts no timer, so a test that clicks leaves none pending.
///
/// What a double or triple click does (selects a word or a line, as
/// `SelectionArea` and the text fields do) is for the first press's
/// action to leave alone: a link opens on the first click only, so a
/// double click selects its word and does not open it twice.
///
/// ```dart
/// final clicks = MultiClick();
/// final n = clicks.press(event, clock); // on a press: 1, 2 or 3
/// clicks.release(clock); // on its release
/// ```
final class MultiClick {
  /// A counter whose clicks follow each other within [interval], the
  /// default of `SelectionArea.multiClickInterval`.
  MultiClick({this.interval = const Duration(milliseconds: 300)});

  /// How long after a release the next press is one more click.
  final Duration interval;

  var _count = 0;
  (int, int)? _at;
  int? _releasedAt;

  /// The count of the press [event]: 1 for a first click, 2 for a double
  /// one, 3 for a triple one.
  int press(PointerEvent event, Clock clock) {
    final at = (event.screenX, event.screenY);
    final released = _releasedAt;
    final again =
        released != null &&
        _at == at &&
        clock.elapsedMicroseconds - released < interval.inMicroseconds;
    _releasedAt = null;
    _at = at;
    return _count = again ? _count % 3 + 1 : 1;
  }

  /// Starts the wait for the next press.
  void release(Clock clock) => _releasedAt = clock.elapsedMicroseconds;

  /// Ends the wait: the next press is a first click.
  void cancel() {
    _releasedAt = null;
    _count = 0;
    _at = null;
  }
}

/// The [interval] of a double or triple click for what is below it, so the
/// clicks of a link, a text field and a `SelectionArea` count by one
/// interval and never disagree about which press is a double click.
///
/// Where there is none, [MultiClickScope.intervalOf] answers the default of
/// [MultiClick].
///
/// ```dart
/// MultiClickScope(
///   interval: const Duration(milliseconds: 800),
///   child: Text.rich(['docs'.link('https://dart.dev')]),
/// );
/// ```
final class MultiClickScope extends InheritedWidget {
  /// Gives [interval] to the links and fields in [child].
  const MultiClickScope({
    required this.interval,
    required super.child,
    super.key,
  });

  /// How long after a release the next press is one more click.
  final Duration interval;

  /// The interval of the nearest scope above [context], which [context]
  /// then depends on; the default of [MultiClick] where there is none.
  static Duration intervalOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MultiClickScope>()?.interval ??
      const Duration(milliseconds: 300);

  @override
  bool updateShouldNotify(MultiClickScope oldWidget) =>
      interval != oldWidget.interval;
}
