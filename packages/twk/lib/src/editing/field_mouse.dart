/// The mouse in a text field: [FieldMouse], what a `TextField` and a
/// `TextArea` put around their text to place the caret and select with
/// the left button. Not exported.
library;

import 'package:twk_core/twk_core.dart' show HitTestBehavior, PointerShape;

import '../binding/app_binding.dart' show AppBinding;
import '../focus/focus_tree.dart';
import '../framework/framework.dart';
import '../gestures/gesture_detector.dart';
import '../gestures/mouse.dart';
import '../gestures/multi_click.dart';
import '../gestures/selection.dart' show takePressFromSelectionArea;
import 'text_buffer.dart';
import 'text_editing.dart';

/// Places the caret of [controller] where the left button is pressed over
/// what [builder] builds, the text of a field drawn from its top left, and
/// focuses [focusNode]; a drag selects from there to the mouse, a double press
/// selects the word there ([wordAt]), a triple press the line ([lineAt]),
/// and a drag after either goes on by words or by lines. A press is the
/// next of a double or triple one when it comes in the same cell within
/// [multiClickInterval] of the release before it; with Shift, a single one
/// selects from the selection's base to there.
///
/// [offsetAt] maps a cell of what [builder] builds to the offset the caret
/// goes to there: the character drawn in it, a wide one's second cell too, the
/// end of the text past it, through the field's scroll; null while the
/// field is not laid out.
///
/// The press is the field's: a `SelectionArea` around it clears its
/// selection and selects nothing by it, and its drags go to no
/// `GestureDetector` around it that drags. The pointer is an I-beam over
/// it ([PointerShape.text]). A field whose node takes no focus, when it is
/// built, takes no press, has the terminal report none, and leaves the
/// pointer as it is around it.
final class FieldMouse extends StatefulWidget {
  /// The mouse over what [builder] builds, a field of [controller] whose
  /// node is [focusNode].
  const FieldMouse({
    required this.controller,
    required this.focusNode,
    required this.offsetAt,
    required this.wordAt,
    required this.lineAt,
    required this.builder,
    this.multiClickInterval,
    super.key,
  });

  /// What the presses place the caret of and select in.
  final TextEditingController controller;

  /// What a press focuses; a node that takes no focus takes no press.
  final FocusNode focusNode;

  /// The offset of a cell of what it builds, from its top left; null where it
  /// is not laid out.
  final int? Function(int x, int y) offsetAt;

  /// The word of a text a double press at an offset selects.
  final TextRange Function(TextBuffer text, int offset) wordAt;

  /// The line of a text a triple press at an offset selects.
  final TextRange Function(TextBuffer text, int offset) lineAt;

  /// How long after a release a press in the same cell is the next of a
  /// double or triple one, on the app's clock like every [MultiClick];
  /// null, that of the [MultiClickScope] above the field.
  final Duration? multiClickInterval;

  /// Builds the text of the field, drawn from its top left: again each time
  /// [controller] notifies.
  final Widget Function() builder;

  @override
  State<FieldMouse> createState() => _FieldMouseState();
}

final class _FieldMouseState extends State<FieldMouse>
    with GestureArena<FieldMouse> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(FieldMouse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.controller, oldWidget.controller)) {
      oldWidget.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  // what the build reads has changed already
  void _changed() => setState(() {});

  // a field that takes no focus has no drag, so [listens] is false: the
  // terminal reports no mouse
  @override
  GestureDragUpdateCallback? get onPanUpdate =>
      widget.focusNode.canRequestFocus ? _drag : null;

  // the presses of a double or triple one so far, counted by one
  // [MultiClick] with the interval of every other click
  var _clicks = 0;
  var _multi = MultiClick();

  // what the press under way selected first, which a drag after it keeps
  // selected; null while no press of this field is under way
  TextRange? _anchor;

  /// The range a press at [offset] selects by [_clicks].
  TextRange _unitAt(int offset) {
    final text = textBufferOf(widget.controller.value);
    final o = offset > text.length ? text.length : offset;
    return switch (_clicks) {
      2 => widget.wordAt(text, o),
      3 => widget.lineAt(text, o),
      _ => TextRange.collapsed(o),
    };
  }

  void _down(PointerEvent event) {
    final node = widget.focusNode;
    if (event.button != 0 || !node.canRequestFocus) {
      _anchor = null;
      return;
    }
    final offset = widget.offsetAt(event.x, event.y);
    if (offset == null) {
      _anchor = null;
      return;
    }
    if (MouseTracker.of(context) case final tracker?) {
      takePressFromSelectionArea(tracker);
    }
    node.requestFocus();
    final interval =
        widget.multiClickInterval ?? MultiClickScope.intervalOf(context);
    if (interval != _multi.interval) {
      _multi = MultiClick(interval: interval);
    }
    _clicks = _multi.press(event, AppBinding.of(context).twkApp.clock);
    final c = widget.controller;
    if (_clicks == 1 && event.shift) {
      final base = c.selection.baseOffset;
      _anchor = TextRange.collapsed(base);
      c.selection = TextSelection(baseOffset: base, extentOffset: offset);
      return;
    }
    final unit = _anchor = _unitAt(offset);
    c.selection = TextSelection(
      baseOffset: unit.start,
      extentOffset: unit.end,
    );
  }

  void _drag(DragUpdateDetails details) {
    final anchor = _anchor;
    if (anchor == null) {
      return;
    }
    final offset = widget.offsetAt(
      details.localPosition.dx,
      details.localPosition.dy,
    );
    if (offset == null) {
      return;
    }
    final unit = _unitAt(offset);
    widget.controller.selection = unit.start < anchor.start
        ? TextSelection(baseOffset: anchor.end, extentOffset: unit.start)
        : TextSelection(
            baseOffset: anchor.start,
            extentOffset: unit.end > anchor.end ? unit.end : anchor.end,
          );
  }

  void _up(PointerEvent event) {
    if (event.button != 0 || _anchor == null) {
      return;
    }
    _multi.release(AppBinding.of(context).twkApp.clock);
  }

  // the press goes to the arena of the drags first, then to the field
  void _pressed(PointerEvent event) {
    onGestureDown(event);
    _down(event);
  }

  void _released(PointerEvent event) {
    onGestureUp(event);
    _up(event);
  }

  late final void Function(PointerEvent event) _onPressed = _pressed;
  late final void Function(PointerEvent event) _onReleased = _released;

  @override
  Widget build(BuildContext context) {
    final listens = this.listens;
    return PointerTarget(
      cursor: listens ? PointerShape.text : null,
      cursorAsksMotion: true,
      onPointerDown: listens ? _onPressed : null,
      onPointerUp: listens ? _onReleased : null,
      onPointerMove: listens ? onGestureDrag : null,
      behavior: HitTestBehavior.opaque,
      child: widget.builder(),
    );
  }
}

/// The word of [text] the character at [offset] is in, or the run of
/// blanks it is in, within [from] to [to] (a line): as the editing keys
/// find words ([TextBoundaries]). At [to], the character before it; the
/// empty range at [offset] for an empty part.
TextRange wordIn(TextBuffer text, int offset, int from, int to) {
  if (from >= to) {
    return TextRange.collapsed(offset);
  }
  final c = offset >= to
      ? text.characterStartBefore(to, from: from, to: to)
      : (offset < from ? from : offset);
  final ce = text.characterEndAfter(c, from: from, to: to);
  if (!_blank(text, c, ce)) {
    return TextRange(
      start: text.wordStartBefore(ce, from: from, to: to),
      end: text.wordEndAfter(c, from: from, to: to),
    );
  }
  var s = c;
  while (s > from) {
    final before = text.characterStartBefore(s, from: from, to: to);
    if (!_blank(text, before, s)) {
      break;
    }
    s = before;
  }
  var e = ce;
  while (e < to) {
    final after = text.characterEndAfter(e, from: from, to: to);
    if (!_blank(text, e, after)) {
      break;
    }
    e = after;
  }
  return TextRange(start: s, end: e);
}

/// Whether the character of [text] from [start] to [end] is a blank.
bool _blank(TextBuffer text, int start, int end) =>
    end > start && TextStops.blankAt(text.substring(start, end), 0);
