import 'dart:async';

import 'package:twk/twk.dart';

import '../document/document.dart';
import 'render_rich_viewport.dart';

/// Reads and moves a `RichViewport`: its scroll along both axes, the items
/// in view, a move to an item or a position, the highlight of items, and
/// its selection. Search is the next slice's (it adds to this class).
///
/// The selection is the viewport's as a `SelectableSurface` of the
/// `SelectionArea` around it: the app puts the viewport below an area of its
/// own and gives the controller that area's [SelectionAreaController] as
/// [selectionArea]; with none the controller can read and copy a selection
/// that is there, but not make or clear one.
///
/// One controller serves one viewport at a time. It owns the
/// [ScrollController]s of the two axes ([verticalScroll],
/// [horizontalScroll]), which the viewport's scrollables take, so that a
/// `Scrollbar` or `Box(scrollbar:)` above the viewport shows the same
/// positions.
class RichDocumentController with ChangeNotifier {
  /// A controller of a viewport that, with [stickToEnd], keeps showing the
  /// end of its document as it grows, while it shows it.
  RichDocumentController({this._stickToEnd = false, this.selectionArea});

  /// The controller of the `SelectionArea` above the viewport, through
  /// which [selectAll] and [clearSelection] reach it; null for none.
  final SelectionAreaController? selectionArea;

  /// The controller of the vertical scroll, in rows.
  final verticalScroll = ScrollController();

  /// The controller of the horizontal scroll, in columns.
  final horizontalScroll = ScrollController();

  RenderRichViewport? _view;
  var _stickToEnd = false;
  var _stickPaused = false;
  Map<DocItemKey, Style> _highlights = const {};

  // a move asked for before the viewport had a layout
  (int, int, double?)? _pendingJump;

  /// Whether the viewport follows the end of its document as it grows,
  /// while it shows it.
  bool get stickToEnd => _stickToEnd;
  set stickToEnd(bool value) {
    if (value != _stickToEnd) {
      _stickToEnd = value;
      _view?.stickToEnd = value;
      notifyListeners();
    }
  }

  /// Whether following the end is held off for now: a drag of the
  /// selection sets it, so that what arrives does not move the text out
  /// from under the pointer.
  bool get stickToEndPaused => _stickPaused;
  set stickToEndPaused(bool value) {
    if (value != _stickPaused) {
      _stickPaused = value;
      _view?.stickPaused = value;
    }
  }

  /// The position of the vertical scroll; null while no viewport is
  /// mounted.
  ScrollPosition? get verticalPosition =>
      verticalScroll.hasClients ? verticalScroll.position : null;

  /// The position of the horizontal scroll; null while no viewport is
  /// mounted.
  ScrollPosition? get horizontalPosition =>
      horizontalScroll.hasClients ? horizontalScroll.position : null;

  /// The row of the document at the viewport's top.
  int get scrollRow => verticalPosition?.pixels ?? 0;

  /// The column at the viewport's left.
  int get scrollColumn => horizontalPosition?.pixels ?? 0;

  /// The first and last items the viewport shows any row of; null when it
  /// shows none or is not laid out.
  ({int firstItem, int lastItem})? get visibleItems => _view?.visibleItems;

  /// Scrolls to item [index], to [rowInItem] rows into it, at the
  /// viewport's top; with an [alignment] (0 to 1), so that that row is that
  /// fraction of the viewport's height below its top, found by stepping
  /// back over the real heights of the items before it. The window stops at
  /// the end of the document. Takes effect in the next layout.
  void jumpToItem(int index, {int rowInItem = 0, double? alignment}) {
    final view = _view;
    if (view == null) {
      _pendingJump = (index, rowInItem, alignment);
      return;
    }
    view.jumpToItem(index, rowInItem: rowInItem, alignment: alignment);
  }

  /// Scrolls the least that shows the character at [pos] of its pane, by
  /// the cells its painter says it is drawn in (`TextPainter.columnsOf`),
  /// not by the width of the text before it.
  void ensurePositionVisible(DocPosition pos) =>
      _view?.ensurePositionVisible(pos);

  /// Scrolls by [rows] and [columns], kept within the document.
  void scrollBy({int rows = 0, int columns = 0}) {
    if (rows != 0) {
      final v = verticalPosition;
      v?.jumpTo(v.pixels + rows);
    }
    if (columns != 0) {
      final h = horizontalPosition;
      h?.jumpTo(h.pixels + columns);
    }
  }

  /// The styles items are highlighted with, by key: laid over the whole
  /// of the item's rows, under the search and the selection.
  Map<DocItemKey, Style> get itemHighlights => _highlights;

  /// Replaces the highlighted items.
  void setItemHighlights(Map<DocItemKey, Style> highlights) {
    _highlights = Map.unmodifiable(highlights);
    _view?.itemHighlights = _highlights;
    notifyListeners();
  }

  /// What is selected of the viewport, as places of the document; null for
  /// nothing.
  SurfaceSelection? get selection => _view?.selection;

  /// Whether something of the viewport is selected.
  bool get hasSelection => _view?.selection != null;

  /// Selects all of the document, whole items that are not built included,
  /// as a drag from its first place to its last does. Needs a
  /// [selectionArea].
  void selectAll() {
    final view = _view;
    final area = selectionArea;
    if (view != null && area != null) {
      area.select((object: view, offset: 0), (object: view, offset: 1 << 30));
    }
  }

  /// Clears the selection of the area (everything it selects, not the
  /// viewport's alone). Needs a [selectionArea].
  void clearSelection() => selectionArea?.clear();

  /// Writes the selected text to [out] as the area copies it, item by item,
  /// with the text of no item kept: a copy of a selection of any size takes
  /// room for one item. With [maxBytes] it stops at that many bytes of UTF-8.
  /// Whether there was a selection.
  bool writeSelection(
    StringSink out, {
    bool trimTrailingBlanks = true,
    int? maxBytes,
  }) {
    final view = _view;
    final selection = view?.selection;
    if (view == null || selection == null) {
      return false;
    }
    view.writeSelectedText(
      selection,
      out,
      trimTrailingBlanks: trimTrailingBlanks,
      maxBytes: maxBytes,
    );
    return true;
  }

  /// The selected text, whole; null for no selection. For a large
  /// selection [writeSelection] writes it to a sink as it is found.
  String? copySelection({bool trimTrailingBlanks = true}) {
    final out = StringBuffer();
    if (!writeSelection(out, trimTrailingBlanks: trimTrailingBlanks)) {
      return null;
    }
    return out.toString();
  }

  var _disposed = false;

  // told by the viewport that a selection is made or gone: the keys that
  // depend on it are built again, after the frame's work (the area tells it
  // from a build)
  void _selectionChanged() {
    scheduleMicrotask(() {
      if (!_disposed) {
        notifyListeners();
      }
    });
  }

  /// The viewport this serves, until it unmounts: what the widget does.
  void attachView(RenderRichViewport view) {
    assert(_view == null, 'a controller serves one viewport at a time');
    _view = view
      ..stickToEnd = _stickToEnd
      ..stickPaused = _stickPaused
      ..itemHighlights = _highlights
      ..onSelectionChanged = _selectionChanged;
    final jump = _pendingJump;
    if (jump != null) {
      _pendingJump = null;
      view.jumpToItem(jump.$1, rowInItem: jump.$2, alignment: jump.$3);
    }
  }

  /// Lets go of [view], if it is the one served.
  void detachView(RenderRichViewport view) {
    if (identical(_view, view)) {
      view.onSelectionChanged = null;
      _view = null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    verticalScroll.dispose();
    horizontalScroll.dispose();
    super.dispose();
  }
}
