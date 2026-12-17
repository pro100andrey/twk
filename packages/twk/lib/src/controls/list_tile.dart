/// A row of a list, as Flutter's: [ListTile].
library;

import 'package:twk_core/twk_core.dart' show Attr;

import '../focus/focus.dart';
import '../foundation/change_notifier.dart';
import '../framework/framework.dart';
import '../gestures/mouse.dart' show PointerEvent, PointerEventListener;
import '../layout/basic.dart';
import '../layout/box.dart';
import '../layout/flex.dart';
import '../semantics/semantics.dart';
import '../semantics/semantics_source.dart';
import '../style/style.dart';
import '../text/widgets.dart';
import 'pressable.dart';

/// A row of a list: [title], under it [subtitle], [leading] before them
/// and [trailing] after them, a column apart; tapped, by a click or by
/// Enter or Space while it has the focus, it calls [onTap].
///
/// [title] is in the theme's text, [ThemeData.primary] in bold where
/// [selected], and [subtitle] in [ThemeData.muted]; disabled
/// ([enabled] false), both muted. With [onTap] it takes the focus, which
/// Tab moves to it, and a press of the mouse: the row on
/// [ThemeData.selection] while it has the focus and on [ThemeData.hover]
/// while the mouse is over it. Without one it is a row and nothing more.
///
/// As wide as its constraints, its title and subtitle taking what
/// [leading] and [trailing] leave: in a `Row`, in an `Expanded` or a
/// `SizedBox`, as Flutter's.
///
/// A list of files, the one open selected:
///
/// ```dart
/// Column(
///   children: [
///     ListTile(
///       leading: const Text('▤'),
///       title: const Text('notes.md'),
///       subtitle: const Text('2 KB, an hour ago'),
///       trailing: const Text('›'),
///       selected: true,
///       onTap: () {},
///     ),
///     ListTile(
///       leading: const Text('▤'),
///       title: const Text('todo.md'),
///       onTap: () {},
///     ),
///   ],
/// )
/// ```
///
/// A screen reader reads one with [onTap] as a [SemanticsRole.button],
/// `disabled` while it is.
///
/// See also:
///
///  * `SelectionList`, a list whose rows are chosen, with the keys of one.
///  * `Expansion`, a row that shows more under it when it is opened.
final class ListTile extends StatelessWidget {
  /// A row of [title], and of [leading], [subtitle] and [trailing] where
  /// given, that calls [onTap] when it is tapped.
  const ListTile({
    required this.title,
    super.key,
    this.leading,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.selected = false,
    this.enabled = true,
    this.focusNode,
    this.autofocus = false,
  });

  /// What the row is: its first line.
  final Widget title;

  /// Before [title] and [subtitle]: an icon, a mark.
  final Widget? leading;

  /// Under [title], in [ThemeData.muted].
  final Widget? subtitle;

  /// After [title] and [subtitle], at the right end: a count, an arrow.
  final Widget? trailing;

  /// What a tap does; null for a row that takes neither the focus nor the
  /// mouse.
  final VoidCallback? onTap;

  /// Whether it is the one chosen: its title in [ThemeData.primary], bold.
  final bool selected;

  /// Whether it can be tapped; false mutes it.
  final bool enabled;

  /// See [Focus.focusNode].
  final FocusNode? focusNode;

  /// See [Focus.autofocus].
  final bool autofocus;

  Widget _row(
    BuildContext context, {
    required bool focused,
    bool hovered = false,
  }) {
    final theme = Theme.of(context);
    final enabled = this.enabled;
    final title = !enabled
        ? theme.muted
        : selected
        ? theme.primary.merge(const Style(attrs: Attr.bold))
        : theme.text;
    final row = focused
        ? focusedRow(theme)
        : hovered && enabled && onTap != null
        ? theme.hover
        : const Style();
    final leading = this.leading;
    final subtitle = this.subtitle;
    final trailing = this.trailing;
    return paintedBox(
      style: row,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (leading != null)
            Padding(
              padding: const EdgeInsets.only(right: 1),
              child: DefaultTextStyle(
                style: enabled ? theme.text : theme.muted,
                child: leading,
              ),
            ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DefaultTextStyle(style: title, child: this.title),
                if (subtitle != null)
                  DefaultTextStyle(style: theme.muted, child: subtitle),
              ],
            ),
          ),
          if (trailing != null)
            Padding(
              padding: const EdgeInsets.only(left: 1),
              child: DefaultTextStyle(style: theme.muted, child: trailing),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      onTap == null ? _row(context, focused: false) : _TappableTile(this);
}

// A tappable row is a node of the focus tree, of the arena of the taps and
// of the semantics of its own, and hears the mouse come and go (while it is
// disabled too, so that enabled again it shows the hover only under the
// mouse); the row is in the tile.
final class _TappableTile extends StatefulWidget {
  const _TappableTile(this.tile);

  final ListTile tile;

  @override
  State<_TappableTile> createState() => _TappableTileState();
}

final class _TappableTileState extends PressableState<_TappableTile>
    implements SemanticsSource {
  var _hovered = false;

  void _hover(bool over) {
    if (over != _hovered) {
      setState(() => _hovered = over);
    }
  }

  void _over(PointerEvent event) => _hover(true);

  void _left(PointerEvent event) => _hover(false);

  late final PointerEventListener _enter = _over;
  late final PointerEventListener _exit = _left;

  void _tap() {
    final tile = widget.tile;
    if (tile.enabled) {
      tile.onTap?.call();
    }
  }

  late final VoidCallback _tapped = _tap;

  late final _bindings = <String, VoidCallback?>{
    'enter': _tapped,
    'space': _tapped,
  };

  @override
  VoidCallback? get onTap => widget.tile.enabled ? _tapped : null;

  @override
  FocusNode? get givenNode => widget.tile.focusNode;

  @override
  bool get nodeAutofocus => widget.tile.autofocus;

  @override
  bool get pressEnabled => widget.tile.enabled;

  @override
  Map<String, VoidCallback?> get pressBindings => _bindings;

  @override
  Map<String, String> get pressHints => const {'enter': 'open'};

  @override
  bool get faceTracks => true;

  @override
  bool get faceHearsDisabled => true;

  @override
  PointerEventListener? get faceEnter => _enter;

  @override
  PointerEventListener? get faceExit => _exit;

  @override
  SemanticsRole get role => SemanticsRole.button;

  @override
  String? get label => null;

  @override
  String? get value => null;

  @override
  bool? get checked => null;

  @override
  bool? get selected => null;

  @override
  bool? get expanded => null;

  @override
  bool? get enabled => widget.tile.enabled;

  @override
  String? get hint => null;

  @override
  List<SemanticsNode>? get nodes => null;

  @override
  Widget buildPress(BuildContext context, bool focused) =>
      widget.tile._row(context, focused: focused, hovered: _hovered);
}
