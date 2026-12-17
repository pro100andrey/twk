/// What the controls share: a node of the focus tree that a disabled
/// control keeps out of the focus, the keys it takes while it has it, and
/// a click that focuses it: [Pressable].
library;

import 'package:twk_core/twk_core.dart'
    show Attr, Brightness, Color, EdgeInsets, HitTestBehavior, TextWrap;

import '../animation/animation_controller.dart';
import '../animation/ticker.dart';
import '../focus/focus.dart';
import '../focus/focus_tree.dart' show FocusNodeOwner;
import '../focus/shortcuts.dart' show keyBindingsUnder;
import '../foundation/change_notifier.dart';
import '../framework/framework.dart';
import '../gestures/gesture_detector.dart';
import '../gestures/hand.dart';
import '../gestures/mouse.dart';
import '../layout/box.dart';
import '../style/color_mix.dart';
import '../style/style.dart';
import '../text/hit_row.dart' show segmenterOf;
import '../text/widgets.dart';

/// A control's node of the focus tree: what [builder] builds, which takes
/// the focus, its keys and a click of the mouse while [enabled].
///
/// Disabled, it cannot take the focus, and Tab passes it by. Enabled,
/// [bindings] are a layer of the focus tree right below it, with their
/// [hints]: they get its keys from the moment it has the focus, and
/// [onKeyEvent] those they leave. A press of the left button over it
/// focuses it, while it is enabled, and a tap over it calls [onTap] (see
/// `GestureDetector`); while it is enabled with an [onTap] or [onTapUp], the
/// pointer is the hand over it ([PointerShape.pointer], where the terminal
/// shows pointer shapes) if the theme asks for it
/// ([ThemeData.pointerMode]). [builder] is called again as
/// the focus comes and goes.
///
/// A control of its own, which Space and a click turn on and off, shown in
/// the primary color while it has the focus:
///
/// ```dart
/// Pressable(
///   bindings: {'space': () => print('toggled')},
///   hints: const {'space': 'toggle'},
///   onTap: () => print('toggled'),
///   builder: (context, focused) => Text(
///     '[ power ]',
///     style: focused ? Theme.of(context).primary : const Style(),
///   ),
/// )
/// ```
///
/// See also:
///
///  * [Focus], the node of the focus tree without the rest.
///  * `KeyBindings`, the keys without the node.
final class Pressable extends StatefulWidget {
  /// A control built by [builder], enabled unless [enabled] is false.
  const Pressable({
    required this.builder,
    super.key,
    this.enabled = true,
    this.canRequestFocus = true,
    this.bindings = const {},
    this.hints = const {},
    this.onKeyEvent,
    this.onTap,
    this.onTapUp,
    this.focusNode,
    this.autofocus = false,
    this.behavior = HitTestBehavior.deferToChild,
  });

  /// Builds what it shows, by whether it has the focus.
  final Widget Function(BuildContext context, bool focused) builder;

  /// Whether it can take the focus and the presses.
  final bool enabled;

  /// Whether it can take the focus while [enabled]: false makes it a
  /// control of the mouse only, Tab passes it by and a press of the mouse
  /// leaves the focus where it was (a tap still calls [onTap]). As
  /// `Focus.canRequestFocus`.
  final bool canRequestFocus;

  /// The keys it takes while it has the focus, as `KeyBindings` takes them.
  final Map<String, VoidCallback?> bindings;

  /// What the [bindings] do.
  final Map<String, String> hints;

  /// Gets the keys while it has the focus, those the [bindings] leave.
  final FocusOnKeyEventCallback? onKeyEvent;

  /// A tap of the left button over it; null for a disabled control.
  final VoidCallback? onTap;

  /// A tap's release over it, with the cell in its coordinates, told before
  /// [onTap]; for a control that is hit at a cell of it.
  final GestureTapUpCallback? onTapUp;

  /// See [Focus.focusNode].
  final FocusNode? focusNode;

  /// See [Focus.autofocus].
  final bool autofocus;

  /// Where a press hits it: where its child is by default,
  /// `HitTestBehavior.opaque` for all of it, the empty cells too.
  final HitTestBehavior behavior;

  @override
  State<Pressable> createState() => _PressableState();
}

final class _PressableState extends PressableState<Pressable> {
  @override
  VoidCallback? get onTap => widget.enabled ? widget.onTap : null;

  @override
  GestureTapUpCallback? get onTapUp => widget.enabled ? widget.onTapUp : null;

  @override
  FocusNode? get givenNode => widget.focusNode;

  @override
  bool get nodeAutofocus => widget.autofocus;

  @override
  FocusOnKeyEventCallback? get nodeOnKeyEvent => widget.onKeyEvent;

  @override
  bool get pressEnabled => widget.enabled;

  @override
  bool get pressCanRequestFocus => widget.canRequestFocus;

  @override
  Map<String, VoidCallback?> get pressBindings => widget.bindings;

  @override
  Map<String, String> get pressHints => widget.hints;

  @override
  HitTestBehavior get pressBehavior => widget.behavior;

  @override
  Widget buildPress(BuildContext context, bool focused) =>
      widget.builder(context, focused);
}

/// The state of a control that is a node of the focus tree of its own: it
/// takes the focus, the keys of its bindings and a click of the mouse while
/// it is enabled, and is a member of the arena of the taps, all in the one
/// render object ([PointerTarget]) it builds over what [buildPress] shows;
/// a state that does it itself has no [Pressable] between it and what it
/// shows. [Pressable] is its state with what the widget gives.
abstract class PressableState<W extends StatefulWidget> extends State<W>
    with FocusNodeOwner<W, FocusNode>, GestureArena<W> {
  /// Whether it takes the focus, the keys and the presses.
  bool get pressEnabled;

  /// Whether it can take the focus while enabled.
  bool get pressCanRequestFocus => true;

  /// The keys it takes while it has the focus, while enabled.
  Map<String, VoidCallback?> get pressBindings;

  /// What the [pressBindings] do.
  Map<String, String> get pressHints;

  /// Where a press hits it.
  HitTestBehavior get pressBehavior => HitTestBehavior.deferToChild;

  /// What it shows, by whether it has the focus.
  Widget buildPress(BuildContext context, bool focused);

  /// Whether the face under it follows the mouse over it: [faceDown] is
  /// told a press, and the listeners that are not null the release, the
  /// motion with a button held and the mouse coming and leaving, while it
  /// is enabled.
  bool get faceTracks => false;

  /// Whether the mouse coming and leaving ([faceEnter], [faceExit]) is
  /// heard while it is disabled too.
  bool get faceHearsDisabled => false;

  /// A press over it, told after the arena's and before the focus.
  void faceDown(PointerEvent event) {}

  /// The end of a press, over it or not.
  PointerEventListener? get faceUp => null;

  /// The mouse moved, with a button held.
  PointerEventListener? get faceMove => null;

  /// The mouse is over it now; null where the face has no hover, which
  /// asks the terminal for no motion of the mouse.
  PointerEventListener? get faceEnter => null;

  /// The mouse left it.
  PointerEventListener? get faceExit => null;

  @override
  FocusNode? get givenNode => null;

  @override
  FocusNode createNode() => FocusNode();

  @override
  bool get nodeAutofocus => false;

  @override
  ValueChanged<bool>? get nodeOnFocusChange => null;

  @override
  FocusOnKeyEventCallback? get nodeOnKeyEvent => null;

  @override
  bool? get nodeCanRequestFocus => pressEnabled && pressCanRequestFocus;

  @override
  bool? get nodeSkipTraversal => null;

  @override
  bool? get nodeDescendantsAreFocusable => null;

  @override
  String? get nodeDebugLabel => null;

  // the layer below finds the node, and marks the same for what is below it
  @override
  bool get nodeMarks => false;

  // a press: told to the arena of the taps first, then the face, then the
  // focus
  void _down(PointerEvent event) {
    if (listens) {
      pressInArena(event);
    }
    if (faceTracks) {
      faceDown(event);
    }
    if (event.button == 0 && pressCanRequestFocus) {
      node.requestFocus();
    }
  }

  void _up(PointerEvent event) {
    if (listens) {
      releaseInArena(event);
    }
    faceUp?.call(event);
  }

  late final void Function(PointerEvent event) _onDown = _down;
  late final void Function(PointerEvent event) _onUp = _up;

  @override
  Widget get nodeChild {
    final enabled = pressEnabled;
    // first: what it shows says whether the face asks for the hover
    final face = buildPress(context, node.hasFocus);
    final tracks = enabled && faceTracks;
    final hover = tracks || faceHearsDisabled ? faceEnter : null;
    return keyBindingsUnder(
      node,
      enabled ? pressBindings : const {},
      hints: enabled ? pressHints : const {},
      child: handTarget(
        context,
        active: showsTap,
        onPointerDown: enabled ? _onDown : null,
        onPointerUp: tracks || listens ? _onUp : null,
        onPointerMove: tracks ? faceMove : null,
        onEnter: hover,
        onExit: hover == null ? null : faceExit,
        // the hover region covers all of its child, the listener where its
        // child is
        behavior: hover != null ? HitTestBehavior.opaque : pressBehavior,
        child: face,
      ),
    );
  }
}

/// The style of a control's row in [theme]: its text and [style];
/// [focusedStyle] over it while [focused]; or [disabledStyle] while not
/// [enabled], [ThemeData.muted] when null.
Style rowStyle(
  ThemeData theme, {
  required Style? style,
  required bool focused,
  required Style focusedStyle,
  required bool enabled,
  required Style? disabledStyle,
}) {
  final row = theme.text.merge(style ?? const Style());
  if (!enabled) {
    return row.merge(disabledStyle ?? theme.muted);
  }
  return focused ? row.merge(focusedStyle) : row;
}

/// A mark that is on in [theme]: [ThemeData.primary] in bold.
Style markStyle(ThemeData theme) =>
    theme.primary.merge(const Style(attrs: Attr.bold));

/// A row that has the focus in [theme], as the design marks a focused
/// Checkbox, Switch or RadioGroup row: on [ThemeData.selection].
Style focusedRow(ThemeData theme) => theme.selection;

/// The spans of a mark between brackets, [open] [mark] [close]: [mark] in
/// [markStyle] while [on] and [enabled], the brackets over it in
/// [bracketStyle], [ThemeData.muted] not bold when null.
List<Span> bracketed(
  ThemeData theme,
  String open,
  String mark,
  String close,
  bool on,
  bool enabled,
  Style? bracketStyle,
) {
  final marked = on && enabled ? markStyle(theme) : const Style();
  final brackets = marked.merge(
    bracketStyle ?? theme.muted.merge(const Style(attrsOff: Attr.bold)),
  );
  return [Span(open, brackets), Span(mark, marked), Span(close, brackets)];
}

/// The parts of a checkbox as the theme's marks give them for a context:
/// the brackets and the two marks, each of one column or empty.
final class CheckboxMarks {
  /// Marks around and in a checkbox.
  const CheckboxMarks(this.open, this.onMark, this.offMark, this.close);

  /// The marks of the theme around [context].
  factory CheckboxMarks.of(BuildContext context) {
    final marks = ThemeMarks.of(context);
    return CheckboxMarks(
      marks.text(Marks.checkboxOpen),
      marks.text(Marks.checkboxOn),
      marks.text(Marks.checkboxOff),
      marks.text(Marks.checkboxClose),
    );
  }

  /// The bracket before the mark.
  final String open;

  /// The mark of a checkbox that is on.
  final String onMark;

  /// The mark of a checkbox that is off.
  final String offMark;

  /// The bracket after the mark.
  final String close;

  /// The whole of a checkbox that is on, as text.
  String get on => '$open$onMark$close';

  /// The whole of a checkbox that is off, as text.
  String get off => '$open$offMark$close';
}

/// The spans of a checkbox, [on] or off: the brackets of [marks] in
/// [brackets] and its mark in [mark]; a bracket that is empty is no span.
List<Span> checkboxSpans(
  CheckboxMarks marks,
  bool on,
  Style brackets,
  Style mark,
) => [
  if (marks.open.isNotEmpty) Span(marks.open, brackets),
  Span(on ? marks.onMark : marks.offMark, mark),
  if (marks.close.isNotEmpty) Span(marks.close, brackets),
];

/// A button at rest in [theme]: [ThemeData.primary] in bold on a chip of
/// [ThemeData.surface].
Style buttonStyle(ThemeData theme) => theme.surface.merge(markStyle(theme));

/// A button that has the focus, over [rest]: the chip filled with the
/// color of [rest]'s text ([ThemeData.primary] where it has none) and
/// text that reads on it ([ThemeData.fill]), bold.
Style buttonFocusedStyle(ThemeData theme, Style rest) =>
    theme.fill(rest.fg).merge(const Style(attrs: Attr.bold));

/// A button the mouse is over in [theme], over [rest]: its chip 0.18 of
/// the way to its text color, [ThemeData.hover] where either is not RGB;
/// nothing where [rest] has no chip.
Style buttonHoverStyle(ThemeData theme, Style rest) => rest.bg == null
    ? const Style()
    : switch (mixRgb(rest.bg, rest.fg, 0.18)) {
        final bg? => Style(bg: bg),
        null => Style(bg: theme.hover.bg),
      };

/// A disabled button in [theme]: [ThemeData.muted], not bold, on a chip
/// half of the way from [ThemeData.surface] to [ThemeData.background].
Style buttonDisabledStyle(ThemeData theme) => theme.muted.merge(
  Style(
    bg: mixRgb(theme.surface.bg, theme.background.bg, 0.5) ?? theme.surface.bg,
    attrsOff: Attr.bold,
  ),
);

/// [text] on one row in [style], as a button's chip: [hoverStyle] over it
/// while the mouse is over it, when that is not null; a flash each time
/// [presses] grows, and while the left button is held over it, its
/// background 0.28 of the way to white on a dark theme, black on a light
/// one, back to its own over [flash]. A background that is not RGB does
/// not flash.
final class PressChip extends StatefulWidget {
  /// A chip of [text], a cell of [style] at either end, in [style], that
  /// flashes as [presses] grows.
  const PressChip(
    this.text, {
    required this.style,
    super.key,
    this.hoverStyle,
    this.presses = 0,
    this.enabled = true,
    this.flash = const Duration(milliseconds: 260),
  }) : builder = null;

  /// A chip of what [builder] builds in the style the chip has now, [style]
  /// with the hover and the flash over it, and whether the mouse is over
  /// it: a box of more than a row, as `Button.outlined` is.
  const PressChip.builder({
    required Widget Function(BuildContext context, Style style, bool hovered)
    this.builder,
    required this.style,
    super.key,
    this.hoverStyle,
    this.presses = 0,
    this.enabled = true,
    this.flash = const Duration(milliseconds: 260),
  }) : text = '';

  /// What it shows between its two end cells, a `Text` of its own, so that
  /// `find.text` finds it; empty for a [builder].
  final String text;

  /// Builds what it shows instead of [text]; null for [text].
  final Widget Function(BuildContext context, Style style, bool hovered)?
  builder;

  /// The chip at rest: its text and background.
  final Style style;

  /// Over [style] while the mouse is over it; null for no hover, and then
  /// it asks the terminal for no motion of the mouse.
  final Style? hoverStyle;

  /// How many times it has been pressed: each one more flashes it.
  final int presses;

  /// Whether a button held over it flashes it.
  final bool enabled;

  /// How long a flash takes to fade.
  final Duration flash;

  @override
  State<PressChip> createState() => _PressChipState();
}

final class _PressChipState extends State<PressChip>
    with TickerProviderStateMixin, ChipPress<PressChip> {
  @override
  TickerProvider get chipVsync => this;

  @override
  bool get chipEnabled => widget.enabled;

  @override
  Style? get chipHoverStyle => widget.hoverStyle;

  @override
  Duration get chipFlashDuration => widget.flash;

  @override
  bool get chipDragsOverText => widget.builder == null;

  @override
  String get chipText => widget.text;

  @override
  void didUpdateWidget(PressChip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.presses != oldWidget.presses) {
      chipFlash();
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = chipStyleOf(context, widget.style);
    var chip = switch (widget.builder) {
      final build? => build(context, style, chipHovered),
      null => paintedBox(
        style: style,
        padding: const EdgeInsets.x(1),
        child: Text(
          widget.text,
          style: style,
          wrap: TextWrap.none,
          maxLines: 1,
        ),
      ),
    };
    if (widget.enabled) {
      chip = PointerTarget(
        onPointerDown: chipDown,
        onPointerUp: chipUp,
        onPointerMove: chipDrag,
        onEnter: widget.hoverStyle == null ? null : (_) => chipOver(true),
        onExit: widget.hoverStyle == null ? null : (_) => chipOver(false),
        // the hover region has covered all of its child, the listener where
        // its child is
        behavior: widget.hoverStyle == null
            ? HitTestBehavior.deferToChild
            : HitTestBehavior.opaque,
        child: chip,
      );
    }
    return chip;
  }
}

/// What a chip does as the mouse is over it, a button is held over it and
/// it is pressed: hover style (`chipHoverStyle`) over its style while the
/// mouse is over it, a flash each time it is pressed ([chipFlash]) and
/// while the left button is held over it. The state of [PressChip], and of
/// a control that is a chip itself.
mixin ChipPress<W extends StatefulWidget> on State<W> {
  /// What the flash's controller ticks by.
  TickerProvider get chipVsync;

  /// Whether a button held over it flashes it.
  bool get chipEnabled;

  /// Over its style while the mouse is over it; null for no hover.
  Style? get chipHoverStyle;

  /// How long a flash takes to fade.
  Duration get chipFlashDuration;

  /// Whether a press held and dragged off a chip of text with no hover is
  /// let go of by the mouse leaving the text.
  bool get chipDragsOverText;

  /// The text of the chip, where it is one.
  String get chipText;

  AnimationController? _flash;
  var _hovered = false;
  var _held = false;

  /// Whether the mouse is over it, while [chipEnabled].
  bool get chipHovered => _hovered && chipEnabled;

  /// Flashes it once.
  void chipFlash() {
    (_flash ??= AnimationController(vsync: chipVsync)..addListener(_changed))
      ..duration = chipFlashDuration
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _flash?.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  /// A press over it: held, and so over it.
  void chipDown(PointerEvent event) {
    if (event.button == 0) {
      setState(() {
        _held = true;
        _hovered = true;
      });
    }
  }

  /// The end of a press.
  void chipUp(PointerEvent event) {
    if (_held) {
      setState(() {
        _held = false;
        _hovered = _hovered && chipHoverStyle != null;
      });
    }
  }

  /// The mouse moved with a button held: over the text or not, for a chip
  /// with no hover of its own to tell.
  void chipDrag(PointerEvent event) {
    if (_held && chipHoverStyle == null && chipDragsOverText) {
      chipOver(
        event.y == 0 &&
            event.x >= 0 &&
            event.x < segmenterOf(context).width(chipText),
      );
    }
  }

  /// The mouse is over it, or left it.
  void chipOver(bool hovered) {
    if (hovered != _hovered) {
      setState(() => _hovered = hovered);
    }
  }

  /// How much of the flash shows, 1 to 0.
  double get _strength {
    if (!chipEnabled) {
      return 0;
    }
    if (_held && _hovered) {
      return 1;
    }
    final flash = _flash;
    return flash != null && flash.status == AnimationStatus.forward
        ? 1 - flash.value
        : 0;
  }

  /// [rest] as it shows now: the hover style over it while the mouse is
  /// over it, and the flash.
  Style chipStyleOf(BuildContext context, Style rest) {
    final hoverStyle = chipHoverStyle;
    var style = rest;
    if (hoverStyle != null && _hovered && chipEnabled) {
      style = style.merge(hoverStyle);
    }
    final k = _strength;
    if (k > 0) {
      final toward = Theme.of(context).brightness == Brightness.dark
          ? const Color.rgb(0xff, 0xff, 0xff)
          : const Color.rgb(0, 0, 0);
      if (mixRgb(style.bg, toward, 0.28 * k) case final bg?) {
        style = style.merge(Style(bg: bg));
      }
    }
    return style;
  }
}
