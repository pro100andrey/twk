/// What is on or off: [Checkbox] and [Switch].
library;

import 'package:twk_core/twk_core.dart' show Attr, Brightness, Color;

import '../animation/curves.dart';
import '../animation/implicit.dart';
import '../animation/tween.dart';
import '../focus/focus.dart';
import '../foundation/change_notifier.dart';
import '../framework/framework.dart';
import '../semantics/semantics.dart';
import '../semantics/semantics_source.dart';
import '../style/color_mix.dart';
import '../style/style.dart';
import '../text/widgets.dart';
import 'pressable.dart';

/// A checkbox before [label]: `[x]` while [value] is true, `[ ]` while it
/// is false.
///
/// Clicked, or Space or Enter pressed while it has the focus (Space
/// hinted), it calls [onChanged] with the value it is to take; the app
/// builds it with that one. Disabled with no [onChanged]: then it takes
/// neither the focus, which Tab passes by, nor the mouse.
///
/// A setting held by the app:
///
/// ```dart
/// final wrap = ValueNotifier(true);
/// final box = ValueListenableBuilder(
///   valueListenable: wrap,
///   builder: (context, on, _) => Checkbox(
///     value: on,
///     label: 'Wrap long lines',
///     onChanged: (v) => wrap.value = v,
///   ),
/// );
/// ```
///
/// One row, cut off with "…" where it does not fit. The styles, each
/// merged over those before it: the theme's text and [style] for the row,
/// and [ThemeData.primary] in bold for the `x` of a checked box;
/// [bracketStyle] for the brackets, [ThemeData.muted] when null;
/// [focusedStyle] for the row while it has the focus, the theme's
/// [ThemeData.selection] when null; [disabledStyle] while it is disabled,
/// [ThemeData.muted] when null.
///
/// A plain look, the brackets as the mark and the row reversed while
/// focused: `bracketStyle: const Style()` and
/// `focusedStyle: theme.primary.merge(const Style(attrs: Attr.bold |
/// Attr.reverse))`.
///
/// A screen reader reads it as a [SemanticsRole.checkbox] of its label,
/// or of its [semanticsLabel] where it shows none, `checked` or `not
/// checked`, and `disabled` while it is.
///
/// See also:
///
///  * [Switch], the same on and off as a pill.
///  * `RadioGroup`, one of several values.
final class Checkbox extends StatefulWidget {
  /// A box checked while [value] is; disabled when [onChanged] is null.
  const Checkbox({
    required this.value,
    required this.onChanged,
    super.key,
    this.label = '',
    this.semanticsLabel,
    this.focusNode,
    this.autofocus = false,
    this.style,
    this.bracketStyle,
    this.focusedStyle,
    this.disabledStyle,
  });

  /// Whether the box is checked.
  final bool value;

  /// Called with the value the box is to take; null for a disabled box.
  final void Function(bool value)? onChanged;

  /// What is after the box; nothing when empty.
  final String label;

  /// What a screen reader calls a box that shows no [label]: `Bold`;
  /// null, or empty, for one read as checked or not alone. A [label] is
  /// read in its place, so that what is read of the box is what it shows.
  final String? semanticsLabel;

  /// See [Focus.focusNode].
  final FocusNode? focusNode;

  /// See [Focus.autofocus].
  final bool autofocus;

  /// The row, the theme's text under it.
  final Style? style;

  /// The brackets, over the row and the mark's style; [ThemeData.muted],
  /// not bold, when null.
  final Style? bracketStyle;

  /// The row while it has the focus; [ThemeData.selection] when null.
  final Style? focusedStyle;

  /// The row while it is disabled; [ThemeData.muted] when null.
  final Style? disabledStyle;

  @override
  State<Checkbox> createState() => _CheckboxState();
}

final class _CheckboxState extends _ToggleState<Checkbox> {
  @override
  SemanticsRole get role => SemanticsRole.checkbox;

  @override
  bool get on => widget.value;

  @override
  void Function(bool value)? get changed => widget.onChanged;

  @override
  String get toggleLabel => widget.label;

  @override
  String? get semanticsLabel => widget.semanticsLabel;

  @override
  FocusNode? get givenNode => widget.focusNode;

  @override
  bool get nodeAutofocus => widget.autofocus;

  @override
  Style? get style => widget.style;

  @override
  Style? get focusedStyle => widget.focusedStyle;

  @override
  Style? get disabledStyle => widget.disabledStyle;

  @override
  List<Span> marks(ThemeData theme, Style row, bool enabled, double at) {
    final marked = on && enabled ? markStyle(theme) : const Style();
    return checkboxSpans(
      CheckboxMarks.of(context),
      on,
      marked.merge(
        widget.bracketStyle ??
            theme.muted.merge(const Style(attrsOff: Attr.bold)),
      ),
      marked,
    );
  }
}

/// A switch before [label], on while [value] is true and off while it is
/// false.
///
/// It is a pill `▐ ● ▌` whose knob runs to the right end as it turns on,
/// to the left as it turns off, in 140 ms. Its track is
/// [ThemeData.primary] while on, [ThemeData.border] while off, a mix of
/// the two on the way; disabled, [ThemeData.faint] with the knob
/// [ThemeData.muted]. As a [Checkbox] is checked, with the same keys,
/// clicks and styles, the row on [ThemeData.selection] while it has the
/// focus. With [pill] false it shows `[on ]` and `[off]`, `on` in
/// [ThemeData.primary] in bold: with `focusedStyle:
/// theme.primary.merge(const Style(attrs: Attr.bold | Attr.reverse))`, a
/// plain look. A screen reader reads it as a [SemanticsRole.toggle] of its
/// label, or of its [semanticsLabel] where it shows none, `on` or `off`.
///
/// ```dart
/// final wifi = ValueNotifier(false);
/// final toggle = ValueListenableBuilder(
///   valueListenable: wifi,
///   builder: (context, on, _) => Switch(
///     value: on,
///     label: 'Wi-Fi',
///     onChanged: (v) => wifi.value = v,
///   ),
/// );
/// ```
final class Switch extends StatefulWidget {
  /// A switch on while [value] is; disabled when [onChanged] is null.
  const Switch({
    required this.value,
    required this.onChanged,
    super.key,
    this.label = '',
    this.semanticsLabel,
    this.focusNode,
    this.autofocus = false,
    this.pill = true,
    this.style,
    this.focusedStyle,
    this.disabledStyle,
  });

  /// Whether the switch is on.
  final bool value;

  /// Called with the value the switch is to take; null for a disabled
  /// switch.
  final void Function(bool value)? onChanged;

  /// What is after the switch; nothing when empty.
  final String label;

  /// What a screen reader calls a switch that shows no [label]: `Wi-Fi`;
  /// null, or empty, for one read as on or off alone. A [label] is read
  /// in its place, as of a [Checkbox].
  final String? semanticsLabel;

  /// See [Focus.focusNode].
  final FocusNode? focusNode;

  /// See [Focus.autofocus].
  final bool autofocus;

  /// Whether it is the pill `▐ ● ▌`; false for `[on ]` and `[off]`.
  final bool pill;

  /// The row, the theme's text under it.
  final Style? style;

  /// The row while it has the focus; [ThemeData.selection] when null.
  final Style? focusedStyle;

  /// The row while it is disabled; [ThemeData.muted] when null.
  final Style? disabledStyle;

  @override
  State<Switch> createState() => _SwitchState();

  /// The spans of the pill a [Switch] draws in [theme], five cells, its
  /// knob [at] of the way to the right end (0 off, 1 on, between them as
  /// it moves), muted unless [enabled]: for a painter of one's own that
  /// shows a switch as the widget does, the gallery's options among them.
  /// The ends set no background, over what is under them.
  ///
  /// Without a context to measure in, the glyphs are [theme]'s as they
  /// are, not fitted to one cell as a [Switch] fits them: a painter that
  /// needs the rule applies it to [Glyphs.switchStart], [Glyphs.switchEnd]
  /// and [Glyphs.switchKnob] itself.
  static List<Span> pillSpans(
    ThemeData theme, {
    required double at,
    bool enabled = true,
  }) => _pill(
    theme,
    (
      start: theme.glyphs.switchStart,
      knob: theme.glyphs.switchKnob,
      end: theme.glyphs.switchEnd,
    ),
    const Style(),
    at >= 0.5,
    enabled,
    at,
  );

  // the ends and the knob of the theme's pill as one cell each
  static _Pill _fitted(BuildContext context) {
    final marks = ThemeMarks.of(context);
    return (
      start: marks.text(Marks.switchStart),
      knob: marks.text(Marks.switchKnob),
      end: marks.text(Marks.switchEnd),
    );
  }

  /// The pill with its knob [at] of the way to the right end, as the
  /// design draws it: the ends half blocks in the track's color, the knob
  /// `●` on it in one of the three cells between them.
  static List<Span> _pill(
    ThemeData theme,
    _Pill glyphs,
    Style row,
    bool on,
    bool enabled,
    double at,
  ) {
    final dark = theme.brightness == Brightness.dark;
    final Color? off;
    final Color? lit;
    if (!enabled) {
      off = lit = theme.faint.fg;
    } else {
      off = dark
          ? mixRgb(theme.border.fg, theme.background.bg, 0.15) ??
                theme.border.fg
          : theme.border.fg;
      lit = theme.primary.fg;
    }
    final track = mixRgb(off, lit, at) ?? (at < 0.5 ? off : lit);
    const white = Color.rgb(0xff, 0xff, 0xff);
    final knob = !enabled
        ? theme.muted.fg
        : dark
        // the colors not RGB: white on the primary color, as on its fill
        ? mixRgb(theme.text.fg, white, at) ??
              (at < 0.5 ? theme.text.fg : theme.fill(lit).fg)
        : white;
    final k = (at * 2).round();
    final end = Style(fg: track);
    return [
      Span(glyphs.start, end),
      Span(
        '${' ' * k}${glyphs.knob}${' ' * (2 - k)}',
        Style(fg: knob, bg: track),
      ),
      Span(glyphs.end, end),
    ];
  }
}

final class _SwitchState extends _ToggleState<Switch> {
  @override
  SemanticsRole get role => SemanticsRole.toggle;

  @override
  bool get on => widget.value;

  @override
  void Function(bool value)? get changed => widget.onChanged;

  @override
  String get toggleLabel => widget.label;

  @override
  String? get semanticsLabel => widget.semanticsLabel;

  @override
  FocusNode? get givenNode => widget.focusNode;

  @override
  bool get nodeAutofocus => widget.autofocus;

  @override
  Style? get style => widget.style;

  @override
  Style? get focusedStyle => widget.focusedStyle;

  @override
  Style? get disabledStyle => widget.disabledStyle;

  @override
  bool get animated => widget.pill;

  @override
  List<Span> marks(ThemeData theme, Style row, bool enabled, double at) =>
      widget.pill
      ? Switch._pill(theme, Switch._fitted(context), row, on, enabled, at)
      : [
          Span(
            on ? '[on ]' : '[off]',
            on && enabled ? markStyle(theme) : const Style(),
          ),
        ];
}

/// What a [Checkbox] and a [Switch] share: a node of the focus tree, of the
/// arena of the taps and of the semantics of its own, which shows what
/// [marks] gives before the label, and which a press flips with [changed],
/// read as a node of [role] called the label, or [semanticsLabel] while
/// that is empty. [marks] gets how far it is on, from 0 to 1, running
/// between them in 140 ms where [animated].
abstract class _ToggleState<W extends StatefulWidget> extends PressableState<W>
    implements SemanticsSource {
  bool get on;
  void Function(bool value)? get changed;
  String get toggleLabel;
  String? get semanticsLabel;
  Style? get style;
  Style? get focusedStyle;
  Style? get disabledStyle;
  bool get animated => false;
  List<Span> marks(ThemeData theme, Style row, bool enabled, double at);

  void _toggle() => changed?.call(!on);

  late final VoidCallback _toggled = _toggle;

  late final _bindings = <String, VoidCallback?>{
    'space': _toggled,
    'enter': _toggled,
  };

  @override
  VoidCallback? get onTap => changed == null ? null : _toggled;

  @override
  bool get pressEnabled => changed != null;

  @override
  Map<String, VoidCallback?> get pressBindings => _bindings;

  @override
  Map<String, String> get pressHints => const {'space': 'toggle'};

  @override
  String? get label =>
      toggleLabel.isNotEmpty ? toggleLabel : semanticsLabel ?? '';

  @override
  String? get value => null;

  @override
  bool? get checked => on;

  @override
  bool? get selected => null;

  @override
  bool? get expanded => null;

  @override
  bool? get enabled => pressEnabled;

  @override
  String? get hint => null;

  @override
  List<SemanticsNode>? get nodes => null;

  @override
  Widget buildPress(BuildContext context, bool focused) {
    final enabled = pressEnabled;
    final theme = Theme.of(context);
    final row = rowStyle(
      theme,
      style: style,
      focused: focused,
      focusedStyle: focusedStyle ?? focusedRow(theme),
      enabled: enabled,
      disabledStyle: disabledStyle,
    );
    Widget text(double at) => Text.richLine(
      [
        ...marks(theme, row, enabled, at),
        if (toggleLabel.isNotEmpty) Span(' $toggleLabel'),
      ],
      style: row,
    );
    final at = on ? 1.0 : 0.0;
    if (!animated) {
      return text(at);
    }
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: at, end: at),
      duration: const Duration(milliseconds: 140),
      // the design's ease out, a cubic
      curve: const Cubic(0.33, 1, 0.68, 1),
      builder: (context, at, _) => text(at),
    );
  }
}

// the ends and the knob of a switch's pill, as text
typedef _Pill = ({String start, String knob, String end});
