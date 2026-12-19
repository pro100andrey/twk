import 'dart:async';

import 'package:twk/clock.dart';
import 'package:twk/twk.dart';

import '../document/document.dart';
import 'document_search.dart';
import 'overlays.dart';
import 'render_rich_viewport.dart';

/// Reads and moves a `RichViewport`: its scroll along both axes, the items
/// in view, a move to an item or a position, the highlight of items, its
/// selection, and the search of its document ([searchQuery]).
///
/// The search scans the items in view at once and the rest a slice a frame
/// (`FrameWorkScheduler`), from the first item in view on and then the
/// items before it, so that [matchCount] grows while [isSearchScanning]; a
/// new query, or a change of the document from an item on, stops the scan
/// and starts it again from there. A regular expression
/// ([SearchMode.regex]) is scanned in an isolate of its own where there are
/// isolates, ended if a chunk of text takes longer than `regexTimeout`
/// (`searchProblem` says `SearchProblem.tooSlow`); elsewhere in the app's,
/// with no nested repetition, a line cut at 2 KB, an item a frame.
///
/// The selection is the viewport's as a `SelectableSurface` of the
/// `SelectionArea` around it: the app puts the viewport below an area of its
/// own and gives the controller that area's [SelectionAreaController] as
/// [selectionArea]; with none the controller can read and copy a selection
/// that is there, but not make or clear one.
///
/// One controller serves one viewport at a time: a viewport it is given to
/// in place of the one before takes it over. It owns the
/// [ScrollController]s of the two axes ([verticalScroll],
/// [horizontalScroll]), which the viewport's scrollables take, so that a
/// `Scrollbar` or `Box(scrollbar:)` above the viewport shows the same
/// positions.
class RichDocumentController with ChangeNotifier {
  /// A controller of a viewport that, with [stickToEnd], keeps showing the
  /// end of its document as it grows, while it shows it.
  RichDocumentController({
    this._stickToEnd = false,
    this.selectionArea,
    Duration regexTimeout = const Duration(seconds: 2),
    bool? regexInWorker,
  }) : _search = DocumentSearch(
         regexTimeout: regexTimeout,
         useWorker: regexInWorker,
       ) {
    _search.addListener(_searchChanged);
  }

  final DocumentSearch _search;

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
  ///
  /// With a [length] (UTF-16 code units, as of a match), the whole range
  /// within its line is shown where it fits the width, else its start.
  void ensurePositionVisible(DocPosition pos, {int length = 1}) =>
      _view?.ensurePositionVisible(pos, length: length);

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

  // ------------------------------------------------------------ search --

  /// What is searched for; empty for nothing. Setting it scans the items
  /// in view at once, and the rest in the frames after.
  DocSearchQuery get searchQuery => _search.query;
  set searchQuery(DocSearchQuery query) => _search.setQuery(query);

  /// Whether the scan of the document has more to do: [matchCount] may
  /// still grow.
  bool get isSearchScanning => _search.isScanning;

  /// How many matches are found so far.
  int get matchCount => _search.matchCount;

  /// The match the search is at, as its place among [matchCount] in the
  /// order of the document; null for none.
  int? get currentMatchIndex => _search.currentIndex;

  /// Why the search found nothing it was asked for; null for no reason.
  SearchProblem? get searchProblem => _search.problem;

  /// What a match is drawn with.
  Pen get matchPen => _search.matchPen;
  set matchPen(Pen pen) => _search.setPens(match: pen);

  /// What the current match is drawn with.
  Pen get currentMatchPen => _search.currentPen;
  set currentMatchPen(Pen pen) => _search.setPens(current: pen);

  /// What draws the matches over the text, for the viewport.
  PaneOverlaySource get searchOverlays => _search;

  /// The match [i] of [matchCount], in the order of the document: the item
  /// it is in, the pane's id, and where it is in the pane's raw text.
  ({int item, int pane, int start, int length}) matchAt(int i) {
    RangeError.checkValidIndex(i, this, 'i', _search.matchCount);
    return _search.matchAt(i);
  }

  /// Moves to the match after the current one (the first after the end),
  /// scrolling to it; false when there is none.
  bool nextMatch() {
    final n = _search.matchCount;
    if (n == 0) {
      return false;
    }
    final at = _search.currentIndex;
    _search.moveTo(at == null ? 0 : (at + 1) % n);
    return true;
  }

  /// Moves to the match before the current one (the last before the
  /// start), scrolling to it; false when there is none.
  bool previousMatch() {
    final n = _search.matchCount;
    if (n == 0) {
      return false;
    }
    final at = _search.currentIndex;
    _search.moveTo(at == null ? n - 1 : (at - 1 + n) % n);
    return true;
  }

  /// Scrolls to the current match (the first one found, if the scan has not
  /// found one yet, when it does); false when there is none yet.
  bool revealCurrentMatch() => _search.revealCurrent();

  /// Stops the scan of the document: the matches found stay, the search
  /// goes on no further, and an isolate that scans is ended.
  void cancelBackgroundWork() => _search.cancel();

  /// Completes when the isolate a regular-expression search scans in ends;
  /// null while there is none. For tests.
  Future<void>? get debugWorkerExited => _search.worker?.exited;

  void _searchChanged() {
    if (!_disposed) {
      notifyListeners();
    }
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
  void attachView(
    RenderRichViewport view, {
    FrameWorkScheduler? scheduler,
    Clock? clock,
  }) {
    // a viewport built in place of the one served takes the controller over
    // (the new one is mounted before the old is unmounted)
    if (_view case final old? when !identical(old, view)) {
      detachView(old);
    }
    _scheduler = scheduler;
    _clock = clock;
    _view = view
      ..onDocumentReplaced = _documentReplaced
      ..onDocumentChanged = _search.documentChanged
      ..stickToEnd = _stickToEnd
      ..stickPaused = _stickPaused
      ..itemHighlights = _highlights
      ..onSelectionChanged = _selectionChanged;
    final jump = _pendingJump;
    if (jump != null) {
      _pendingJump = null;
      view.jumpToItem(jump.$1, rowInItem: jump.$2, alignment: jump.$3);
    }
    _search.bind(_host);
  }

  FrameWorkScheduler? _scheduler;
  Clock? _clock;
  late final _host = _SearchHost(this);

  void _documentReplaced() => _search.bind(_host);

  /// Lets go of [view], if it is the one served.
  void detachView(RenderRichViewport view) {
    if (identical(_view, view)) {
      view
        ..onSelectionChanged = null
        ..onDocumentReplaced = null
        ..onDocumentChanged = null;
      _search.unbind();
      _view = null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _search
      ..removeListener(_searchChanged)
      ..dispose();
    verticalScroll.dispose();
    horizontalScroll.dispose();
    super.dispose();
  }
}

final class _SearchHost implements SearchHost {
  _SearchHost(this._c);

  final RichDocumentController _c;

  @override
  RichDocument get document => _c._view!.document;

  @override
  FrameWorkScheduler? get scheduler => _c._scheduler;

  @override
  Clock? get clock => _c._clock;

  @override
  ({int firstItem, int lastItem})? get visibleItems => _c._view?.visibleItems;

  @override
  void reveal(DocPosition position, {int length = 1}) =>
      _c._view?.ensurePositionVisible(position, length: length);
}
