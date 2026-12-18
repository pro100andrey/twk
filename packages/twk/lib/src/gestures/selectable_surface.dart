/// What a render object does to be selected in a `SelectionArea` with the
/// `Text`s: `SelectableSurface`, defined by the core (the paragraph of a
/// `Text` is one) and given here with the area, and `SelectableComposite`,
/// a surface with widgets inside it.
library;

import 'package:twk_core/twk_core.dart' show SelectableSurface;

import '../scroll/scrollable.dart' show ScrollPosition;

export 'package:twk_core/twk_core.dart'
    show
        SelectableSurface,
        SelectionAnchor,
        SelectionGranularity,
        SurfaceHitBuffer,
        SurfaceSelection,
        TextAnchor,
        WordRange,
        selectionBlankAt,
        selectionBreaksLine,
        selectionLineAt,
        writeSelectedTextRange;

/// A [SelectableSurface] that holds widgets and selects what is in them
/// for itself (a diff over a list of items, with `Text`s inside): the
/// `SelectionArea` does not walk its children, so no `Text` in them is a
/// selection of its own or takes the mouse over the surface, and no
/// `ExcludeSelection` is needed around them. Its places, hit test and text
/// are those of any [SelectableSurface].
///
/// A list inside it that scrolls is named by [visitSelectionScrollPositions]:
/// the area scrolls it by a drag past the surface's edge and follows what
/// the wheel scrolls under the mouse, as it does a `Scrollable` around a
/// `Text`, with no [SelectableSurface.scrollSelectionBy] of the surface's
/// own (that one still goes first, where it scrolls).
///
/// ```dart
/// abstract final class RenderDiff extends RenderObject
///     with
///         RenderObjectWithChildMixin,
///         SelectableSurface,
///         SelectableComposite {
///   RenderDiff(this.list);
///
///   final ScrollController list;
///
///   @override
///   void visitSelectionScrollPositions(void Function(ScrollPosition) visit) {
///     if (list.hasClients) {
///       visit(list.position);
///     }
///   }
///
///   // ... the members of SelectableSurface
/// }
/// ```
mixin SelectableComposite on SelectableSurface {
  /// Calls [visit] with each [ScrollPosition] this surface scrolls by, the
  /// vertical one and the horizontal one at most; none by default. The
  /// surface's own bounds are the view a drag is past the edge of, as for
  /// [SelectableSurface.scrollSelectionBy]; the `Scrollable`s around it
  /// serve an axis it names no position of.
  void visitSelectionScrollPositions(void Function(ScrollPosition) visit) {}
}
