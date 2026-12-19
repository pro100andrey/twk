import 'dart:collection';
import 'dart:math' as math;

import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart';

import '../document/document.dart';
import 'document_heights.dart';
import 'height_index.dart';
import 'overlays.dart';
import 'painter_pool.dart';
import 'selection_port.dart';
import 'semantics_port.dart';

/// How a `RichViewport` takes room.
enum RichScrollMode {
  /// A window onto the document, scrolled along both axes by its own
  /// [ScrollPosition]s: it takes all the room it is given, which must be
  /// bounded.
  viewport,

  /// As tall as the whole document, with no scrolling of its own, for a
  /// scrollable around it: the height comes from the row index, no painter
  /// is held for an item that is not painted, and a paint draws only the
  /// items inside the canvas's clip. The items are text: a `WidgetDocItem`
  /// is not mounted, only given its estimated rows.
  inline,
}

/// What mounts the widgets of a document's `WidgetDocItem`s inside the
/// viewport (the element of a `RichViewport`). The viewport calls it in
/// its layout, in `invokeLayoutCallback`.
abstract interface class WidgetItemHost {
  /// Builds the child for [widget], item [index] known by [key], or
  /// updates the one it has for [key]; its render object is given to the
  /// viewport ([RenderRichViewport.insertItem], [RenderRichViewport.moveItem]).
  void mountItem(int index, DocItemKey key, Widget widget);

  /// Removes the children whose keys are not in [keep].
  void retainItems(Set<DocItemKey> keep);
}

/// What a [RenderRichViewport] keeps on each mounted child: its item's
/// index.
final class RichParentData extends ParentData with ContainerParentDataMixin {
  /// The data of a child not placed yet.
  RichParentData();

  /// The index of its item in the document.
  var index = 0;
}

/// A line longer than this many UTF-16 code units, unwrapped, is painted
/// from a window of its columns instead of whole (and is not wider for its
/// painter than the window).
const megaLineLength = 4096;

// the extra columns a window covers, so that a step of the scroll keeps it
const _windowMargin = 64;

/// The render object of a `RichViewport`: a window onto a [RichDocument]
/// that builds, lays out and paints only the items in it and a
/// [cacheExtent] around it.
///
/// It is a thin coordinator over ports of its own: the rows of the items
/// come from an [ItemHeightIndex] (through [DocumentHeights]), the painters
/// of their text from a [PainterPool], and selection and semantics are
/// others' to add. Text is painted straight by [TextPainter]s, one per pane
/// of an item in view and none for the rest: no `Widget` or `Element` is
/// made for a row of text. A `WidgetDocItem` is mounted as a child through
/// [host].
///
/// In [RichScrollMode.viewport] it is a repaint boundary, scrolled by
/// [vertical] (rows) and [horizontal] (columns), which it tells its extents
/// as it settles. In [RichScrollMode.inline] it is as tall as the document.
///
/// What is laid over the text of a pane is applied by the painter in one
/// pass, in the priorities of [OverlayLayer]: the highlight of an item
/// ([itemHighlights]) and whatever [overlays] gives. Each paint fills the
/// base of a row (its `rowFill`, else the background) before the text, so
/// an overlay that moved leaves nothing of its old place.
final class RenderRichViewport extends RenderObject
    with ContainerRenderObjectMixin<RichParentData>, SelectableSurface {
  /// A viewport onto [document], drawn with [pool] (a pool of its own when
  /// null).
  RenderRichViewport({
    required this._document,
    PainterPool? pool,
    this._mode = RichScrollMode.viewport,
    this.vertical,
    this.horizontal,
    this._cacheExtent = 4,
    this._background = const Pen(
      fg: Color.defaultColor,
      bg: Color.defaultColor,
    ),
    this._stickToEnd = false,
    this.host,
  }) : assert(_cacheExtent >= 0, 'a cache of 0 rows or more'),
       pool = pool ?? PainterPool() {
    _selection = ViewportSelectionPort(_bridge = _SelectionBridge(this));
  }

  /// The pool of painters it draws with.
  final PainterPool pool;

  late final _SelectionBridge _bridge;
  late final ViewportSelectionPort _selection;

  /// What is selected of it, as the `SelectionArea` above last told.
  SurfaceSelection? get selection => _selection.selection;

  /// Told when something becomes selected or nothing is any more.
  VoidCallback? onSelectionChanged;

  /// Called after another document is given: what follows the document
  /// (the search) starts again on it.
  VoidCallback? onDocumentReplaced;

  /// Called when the document notifies, before the viewport lays it out
  /// again.
  VoidCallback? onDocumentChanged;

  ViewportSemanticsPort? _semantics;

  /// The nodes a screen reader reads of the items in view; bound to this
  /// viewport while set.
  ViewportSemanticsPort? get semantics => _semantics;
  set semantics(ViewportSemanticsPort? port) {
    if (!identical(port, _semantics)) {
      _semantics?.bind(null);
      _semantics = port?..bind(_bridge);
    }
  }

  /// Where the window is along the rows, in [RichScrollMode.viewport];
  /// null in [RichScrollMode.inline]. Not owned: the scrollable's.
  ScrollPosition? vertical;

  /// Where the window is along the columns of a line that does not wrap.
  ScrollPosition? horizontal;

  /// What mounts the `WidgetDocItem`s; null mounts none.
  WidgetItemHost? host;

  RichDocument _document;
  DocumentHeights? _heights;

  /// The document it shows; another one is shown from its start.
  RichDocument get document => _document;
  set document(RichDocument d) {
    if (identical(d, _document)) {
      return;
    }
    if (_listening) {
      _document.removeListener(_documentChanged);
      d.addListener(_documentChanged);
    }
    _document = d;
    onDocumentReplaced?.call();
    _heights = null;
    _built.clear();
    _anchorItem = 0;
    _anchorRow = 0;
    _anchorKey = null;
    _hSeen = 0;
    _hSeenItem = -1;
    markNeedsLayout();
  }

  RichScrollMode _mode;

  /// How it takes room.
  RichScrollMode get mode => _mode;
  set mode(RichScrollMode m) {
    if (m != _mode) {
      _mode = m;
      markNeedsLayout();
    }
  }

  int _cacheExtent;

  /// The rows measured past each edge of the window.
  int get cacheExtent => _cacheExtent;
  set cacheExtent(int rows) {
    assert(rows >= 0, 'a cache of 0 rows or more');
    if (rows != _cacheExtent) {
      _cacheExtent = rows;
      markNeedsLayout();
    }
  }

  Pen _background;

  /// What is under the rows, which needs an opaque background.
  Pen get background => _background;
  set background(Pen p) {
    if (p != _background) {
      _background = p;
      markNeedsPaint();
    }
  }

  bool _stickToEnd;

  /// Whether the window keeps showing the end of the document as it grows,
  /// while it shows it.
  bool get stickToEnd => _stickToEnd;
  set stickToEnd(bool v) {
    if (v != _stickToEnd) {
      _stickToEnd = v;
      markNeedsLayout();
    }
  }

  var _stickPaused = false;
  var _dragging = false;
  var _isInline = false;

  /// Whether [stickToEnd] is held off (a drag of the selection must not be
  /// moved from under the pointer by what arrives).
  bool get stickPaused => _stickPaused;
  set stickPaused(bool v) {
    if (v != _stickPaused) {
      _stickPaused = v;
      markNeedsLayout();
    }
  }

  Map<DocItemKey, Style> _highlights = const {};

  /// The style of the items that are highlighted, by key.
  Map<DocItemKey, Style> get itemHighlights => _highlights;
  set itemHighlights(Map<DocItemKey, Style> h) {
    _highlights = h;
    markNeedsPaint();
  }

  PaneOverlaySource? _overlays;

  /// What lays the search and the selection over the text.
  PaneOverlaySource? get overlays => _overlays;
  set overlays(PaneOverlaySource? o) {
    if (!identical(o, _overlays)) {
      if (_listening) {
        _overlays?.removeListener(markNeedsPaint);
        o?.addListener(markNeedsPaint);
      }
      _overlays = o;
      markNeedsPaint();
    }
  }

  // ------------------------------------------------------------ state --

  final _built = <int, DocItem>{};
  final _placed = <PlacedItem>[];
  var _placedCount = 0;
  final _widgetKeys = HashSet<DocItemKey>();
  var _buildCtx = const DocBuildContext(width: 0);

  // the row at the window's top: the item and the rows of it above
  var _anchorItem = 0;
  var _anchorRow = 0;
  DocItemKey? _anchorKey;
  var _stuck = false;
  var _settledPixels = -1;
  var _settling = false;
  var _hSeen = 0;
  // the item that set it, -1 when none did: an edit of it lets it go
  var _hSeenItem = -1;
  var _scrollColumn = 0;
  var _firstVisible = -1;
  var _lastVisible = -1;
  var _listening = false;
  var _lastWidth = -1;
  var _measuredInPaint = false;
  var _segmenter = TextSegmenter();
  TextOrder _order = TextOrder.logical;

  // a move to an item asked for, taken at the next layout
  int? _jumpIndex;
  var _jumpRow = 0;
  double? _jumpAlignment;

  /// The items the window shows (any row of them), as the last layout
  /// placed it; null for none.
  ({int firstItem, int lastItem})? get visibleItems => _firstVisible < 0
      ? null
      : (firstItem: _firstVisible, lastItem: _lastVisible);

  /// The row of the document at the window's top.
  int get scrollRow => _settledPixels < 0 ? 0 : _settledPixels;

  /// The column at the window's left.
  int get scrollColumn => _scrollColumn;

  /// The rows of the document, as far as they are known: measured for the
  /// items that were in view, estimated for the others.
  int get totalRows => _heights?.index.totalRows ?? 0;

  /// The index of rows, for tests and for what lays things over rows.
  ItemHeightIndex? get heightIndex => _heights?.index;

  /// Moves the window in the next layout to the row [rowInItem] of item
  /// [index] at its top, or, with an [alignment] (0 to 1), to put that
  /// row [alignment] of the window's height below its top, found by
  /// stepping back over the items' real heights. The end of the document
  /// is not passed.
  void jumpToItem(int index, {int rowInItem = 0, double? alignment}) {
    assert(index >= 0, 'an item of the document');
    _jumpIndex = index;
    _jumpRow = rowInItem < 0 ? 0 : rowInItem;
    _jumpAlignment = alignment;
    markNeedsLayout();
  }

  /// Scrolls the least that shows the character at [pos], as the last
  /// layout placed its pane's text: the row, and along the columns where
  /// the painter says its cells are ([TextPainter.columnsOf]). With a
  /// [length] (of a match, in UTF-16 code units), the whole range within
  /// the position's line where it fits the width, else its start.
  void ensurePositionVisible(DocPosition pos, {int length = 1}) {
    final heights = _heights;
    if (heights == null || _mode == RichScrollMode.inline || width <= 0) {
      return;
    }
    final index = heights.index;
    if (index.count == 0) {
      return;
    }
    var i = _document.indexOfKey(pos.key) ?? pos.indexHint;
    i = i < 0 ? 0 : (i >= index.count ? index.count - 1 : i);
    var row = 0;
    int? col0;
    int? col1;
    var textW = 0;
    var wraps = true;
    final item = _itemAt(i);
    if (item is TextDocItem) {
      final pane = item.paneById(pos.paneId);
      if (pane != null) {
        final k = item.panes.indexOf(pane);
        pool.beginFrame(this);
        final pooled = pool.take(item.key, item.panes.length, owner: this);
        _preparePane(item, pooled, k, _scrollColumn);
        final slot = pooled.slots[k];
        final painter = slot.painter;
        textW = _paneBox(item, k).$2;
        wraps = item.wrap != TextWrap.none;
        final shift = slot.windowed ? slot.windowStart : 0;
        final local = pos.offset - shift;
        final textLength = slot.windowed
            ? slot.windowEnd - slot.windowStart
            : pane.rawText.length;
        if (local >= 0 && local <= textLength) {
          final lines = painter.lineCount;
          for (var r = 0; r < lines; r++) {
            if (local < painter.lineTextRange(r).$2 || r == lines - 1) {
              row = r;
              break;
            }
          }
          // the cells of the character at the position, or of the one
          // before it at the end of the text
          final lineEnd = painter.lineTextRange(row).$2;
          final end = math.max(local + 1, math.min(local + length, lineEnd));
          final span = local < textLength
              ? (painter.columnsOf(local, math.min(end, textLength), row) ??
                    painter.columnsOf(local, local + 1, row))
              : painter.columnsOf(local - 1, local, row);
          if (span != null) {
            final base = slot.windowed ? slot.windowCol : 0;
            col0 = base + span.$1;
            col1 = base + span.$2;
          }
        } else {
          // outside the window of a very long line: its columns from the
          // line's start, the one read of the text before the position
          final w = TextPainter.columnWindow(
            pane.rawText.substring(0, pos.offset),
            0,
            BoxConstraints.unbounded,
            segmenter: _segmenter,
            tabWidth: pane.tabWidth,
          );
          col0 = w.cols;
          col1 = w.cols + 1;
        }
      }
    }
    final top = index.rowOf(i) + row;
    final v = vertical;
    if (v != null) {
      if (top < v.pixels) {
        v.jumpTo(top);
      } else if (top + 1 > v.pixels + height) {
        v.jumpTo(top + 1 - height);
      }
    }
    final h = horizontal;
    if (h != null && !wraps && col0 != null && col1 != null && textW > 0) {
      if (col0 < _scrollColumn) {
        h.jumpTo(col0);
      } else if (col1 > _scrollColumn + textW) {
        // a range wider than the width shows its start
        h.jumpTo(math.min(col0, col1 - textW));
      }
    }
  }

  // ------------------------------------------------------- lifecycle --

  @override
  void attach(PipelineOwner o) {
    super.attach(o);
    if (!_listening) {
      _listening = true;
      _document.addListener(_documentChanged);
      _overlays?.addListener(markNeedsPaint);
      vertical?.addListener(_moved);
      horizontal?.addListener(_moved);
    }
  }

  @override
  void detach() {
    pool.release(this);
    if (_listening) {
      _listening = false;
      _document.removeListener(_documentChanged);
      _overlays?.removeListener(markNeedsPaint);
      vertical?.removeListener(_moved);
      horizontal?.removeListener(_moved);
    }
    super.detach();
  }

  /// Takes new scroll positions (the scrollable's, which are its own for as
  /// long as it is mounted).
  void setPositions(ScrollPosition? v, ScrollPosition? h) {
    if (identical(v, vertical) && identical(h, horizontal)) {
      return;
    }
    if (_listening) {
      vertical?.removeListener(_moved);
      horizontal?.removeListener(_moved);
      v?.addListener(_moved);
      h?.addListener(_moved);
    }
    vertical = v;
    horizontal = h;
    markNeedsLayout();
  }

  void _documentChanged() {
    onDocumentChanged?.call();
    _selection.documentChanged();
    markNeedsLayout();
  }

  void _moved() {
    if (!_settling) {
      markNeedsLayout();
    }
  }

  @override
  bool get isRepaintBoundary => _mode == RichScrollMode.viewport;

  @override
  HitTestBehavior get hitTestBehavior => HitTestBehavior.opaque;

  @override
  void setupParentData(RenderObject child) {
    if (child.parentData is! RichParentData) {
      child.parentData = RichParentData();
    }
  }

  /// Puts [item], a render object of no parent, among the children as the
  /// child of item [index], in order: what [host] does as it builds one.
  void insertItem(RenderObject item, int index) {
    RenderObject? after;
    for (var c = lastChild; c != null;) {
      final at = c.parentData as RichParentData;
      if (at.index < index) {
        after = c;
        break;
      }
      c = at.previousSibling;
    }
    insert(item, after: after);
    (item.parentData as RichParentData).index = index;
  }

  /// Makes [item], one of the children, the child of item [index].
  void moveItem(RenderObject item, int index) {
    assert(identical(item.parent, this), '$item is not a child of $this');
    if ((item.parentData as RichParentData).index == index) {
      return;
    }
    remove(item);
    insertItem(item, index);
  }

  // ------------------------------------------------------------ sync --

  DocumentHeights _heightsFor(int width) =>
      _heights ??= DocumentHeights(_document, width: width);

  DocItem _itemAt(int i) => _built[i] ??= _document.buildItem(i, _buildCtx);

  void _syncDocument(int width) {
    final heights = _heightsFor(width);
    if (heights.index.width != width) {
      heights.index.setWidth(width);
      _hSeen = 0;
      _hSeenItem = -1;
    }
    var lost = false;
    final result = heights.sync(
      onSplice: (from, oldCount, newCount) {
        // an item that came in the place of one may keep its key: it is
        // measured again
        if (_measuredKeys.isNotEmpty) {
          for (var k = from; k < from + newCount; k++) {
            _measuredKeys.remove(_document.keyAt(k));
          }
        }
        // the longest line seen goes with the item that set it (the
        // others' are not measured till they are in view, so they stay);
        // the window's are measured again by this layout
        if (_hSeenItem >= from) {
          if (_hSeenItem >= from + oldCount) {
            _hSeenItem += newCount - oldCount;
          } else {
            _hSeen = 0;
            _hSeenItem = -1;
          }
        }
        if (_anchorItem >= from + oldCount) {
          _anchorItem += newCount - oldCount;
        } else if (_anchorItem >= from) {
          lost = true;
        }
      },
    );
    if (result != HeightSync.same) {
      _built.clear();
    }
    if (result == HeightSync.reset) {
      lost = true;
      _hSeen = 0;
      _hSeenItem = -1;
    }
    final count = heights.index.count;
    if (lost) {
      final key = _anchorKey;
      final at = key == null ? null : _document.indexOfKey(key);
      if (at != null) {
        _anchorItem = at;
      } else {
        _anchorItem = _anchorItem < count ? _anchorItem : count - 1;
        _anchorRow = 0;
      }
    }
    if (_anchorItem >= count) {
      _anchorItem = count - 1;
      _anchorRow = 0;
    }
    if (_anchorItem < 0) {
      _anchorItem = 0;
      _anchorRow = 0;
    }
  }

  // ---------------------------------------------------------- layout --

  @override
  void performLayout(BoxConstraints c) {
    final w = c.maxWidth;
    assert(
      w < BoxConstraints.unbounded,
      'a RichViewport needs a bounded width',
    );
    final segmenter = owner?.segmenter ?? _segmenter;
    _segmenter = segmenter;
    _order = owner?.textOrder ?? TextOrder.logical;
    if (w != _lastWidth || !identical(_buildCtx.segmenter, segmenter)) {
      _lastWidth = w;
      _buildCtx = DocBuildContext(width: w, segmenter: segmenter);
      _built.clear();
    }
    pool.beginFrame(this);
    _measuredInPaint = false;
    _syncDocument(w);
    assert(
      _mode == RichScrollMode.inline || c.hasBoundedHeight,
      'A RichViewport (a MarkdownView, a JsonView and the other views over '
      'it) in its default mode scrolls itself, so it needs a bounded height '
      'and was given none, as in a SingleChildScrollView or a Column. '
      'Where a scrollable around it scrolls, give it '
      '`mode: RichScrollMode.inline` (it is then as tall as its document); '
      'otherwise put it in a parent that bounds its height (a SizedBox, or '
      'an Expanded).',
    );
    // without asserts an unbounded height is laid out as inline, which is
    // what such a parent can show
    final inline = _mode == RichScrollMode.inline || !c.hasBoundedHeight;
    width = w;
    _isInline = inline;
    if (inline) {
      _measureInline(w);
      height = c.constrainHeight(_heights!.index.totalRows);
      _placedCount = 0;
      _firstVisible = _lastVisible = -1;
      _scrollColumn = 0;
      _retainWidgets();
    } else {
      height = c.maxHeight;
      _layoutViewport(w, c.maxHeight);
    }
    _built.removeWhere((i, _) => !_inWindow(i));
    pool.trim();
    _selection.layoutDone();
  }

  /// The documents of up to this many items have the rows of all of them
  /// measured when an inline layout is made, so that the first frame has
  /// the height they will have; larger ones are estimated, and corrected by
  /// the paint.
  static const inlineMeasureLimit = 1000;

  // the items an inline layout measured at the width [_measuredWidth]
  final _measuredKeys = HashSet<Object>();
  var _measuredWidth = -1;

  // the width an intrinsic query measures at, before the layout has it
  int? _measureWidth;

  void _measureInline(int w) {
    final index = _heights!.index;
    if (index.count > inlineMeasureLimit) {
      _measuredKeys.clear();
      return;
    }
    if (_measuredWidth != w) {
      _measuredWidth = w;
      _measuredKeys.clear();
    }
    final outer = _measureWidth;
    _measureWidth = w;
    for (var i = 0; i < index.count; i++) {
      final key = _document.keyAt(i);
      if (_measuredKeys.contains(key)) {
        continue;
      }
      final item = _itemAt(i);
      if (item is TextDocItem) {
        final pooled = pool.take(item.key, item.panes.length, owner: this);
        final rows = _prepareItem(item, pooled, 0, track: false);
        index.setMeasured(i, rows < 1 ? 1 : rows);
        _measuredKeys.add(key);
        // the painters of the items measured are not kept, for a document
        // of many items takes no more of them than a window does
        pool
          ..beginFrame(this)
          ..trim();
      }
    }
    _measureWidth = outer;
  }

  bool _inWindow(int i) {
    for (var k = 0; k < _placedCount; k++) {
      if (_placed[k].index == i) {
        return true;
      }
    }
    return false;
  }

  bool get _viewportLaidOut => !_isInline && _heights != null;

  bool get _follow => _stickToEnd && !_stickPaused && !_dragging;

  void _layoutViewport(int w, int vh) {
    final index = _heights!.index;
    final v = vertical;
    _scrollColumn = horizontal?.pixels ?? 0;
    // where the window is: asked for, moved by the scrollable, or as it was
    final jump = _jumpIndex;
    if (jump != null && index.count > 0) {
      _jumpIndex = null;
      final at = jump >= index.count ? index.count - 1 : jump;
      final ItemRow t;
      final alignment = _jumpAlignment;
      if (alignment != null) {
        t = index.jumpTarget(at, alignment, vh);
      } else {
        final h = index.heightOf(at);
        t = (item: at, rowInItem: _jumpRow < h ? _jumpRow : h - 1);
      }
      _anchorItem = t.item;
      _anchorRow = t.rowInItem;
      _stuck = false;
    } else {
      _jumpIndex = null;
      if (v != null && v.pixels != _settledPixels) {
        if (_settledPixels < 0 && v.pixels == 0 && _follow) {
          _stuck = true;
        } else {
          final r = index.itemAtRow(v.pixels);
          _anchorItem = r.item;
          _anchorRow = r.rowInItem;
          _stuck = false;
        }
      }
    }
    for (var attempt = 0; attempt < 4; attempt++) {
      if (_follow && _stuck && index.count > 0) {
        final r = index.itemAtRow(_less(index.totalRows, vh));
        _anchorItem = r.item;
        _anchorRow = r.rowInItem;
      }
      _walk(w, vh);
      final max = _less(index.totalRows, vh);
      final pixels = index.count == 0
          ? 0
          : index.rowOf(_anchorItem) + _anchorRow;
      if (pixels > max) {
        final r = index.itemAtRow(max);
        _anchorItem = r.item;
        _anchorRow = r.rowInItem;
        _stuck = false;
        continue;
      }
      if (_follow && _stuck && pixels < max) {
        continue;
      }
      break;
    }
    final total = index.totalRows;
    final max = _less(total, vh);
    final pixels = index.count == 0 ? 0 : index.rowOf(_anchorItem) + _anchorRow;
    // what is held off (a drag, a pause) keeps the end it was following
    _stuck = pixels >= max || (_stuck && _stickToEnd && !_follow);
    _anchorKey = index.count == 0 ? null : _document.keyAt(_anchorItem);
    _settledPixels = pixels;
    _visibleRange(vh);
    _retainWidgets();
    // the columns: along the longest line seen; the windows of the long
    // lines are of the column the layout was made at, so a column the
    // lines' width keeps the window from reaching lays them out again
    final h = horizontal;
    final maxCol = _hSeen;
    final col = _scrollColumn > maxCol ? maxCol : _scrollColumn;
    if (col != _scrollColumn) {
      _scrollColumn = col;
      _walk(w, vh);
      _retainWidgets();
    }
    _settling = true;
    try {
      v?.applyExtents(vh, total, offset: pixels);
      h?.applyExtents(w, w + maxCol, offset: col);
    } finally {
      _settling = false;
    }
  }

  void _visibleRange(int vh) {
    _firstVisible = _lastVisible = -1;
    for (var k = 0; k < _placedCount; k++) {
      final p = _placed[k];
      if (p.y + p.rows > 0 && p.y < vh) {
        if (_firstVisible < 0) {
          _firstVisible = p.index;
        }
        _lastVisible = p.index;
      }
    }
  }

  /// Measures and places the items from the anchor down to the window's
  /// end and the cache past it, and up from it to the cache before it.
  void _walk(int w, int vh) {
    _placedCount = 0;
    final index = _heights!.index;
    final count = index.count;
    if (count == 0) {
      return;
    }
    var lo = _anchorItem;
    var gathered = 0;
    while (lo > 0 && gathered < _cacheExtent) {
      lo--;
      gathered += index.heightOf(lo);
    }
    var below = 0;
    var above = 0;
    for (var i = lo; i < count; i++) {
      final p = _measure(i, w);
      if (i < _anchorItem) {
        above += p.rows;
      } else {
        below += p.rows;
        if (below - _anchorRow >= vh + _cacheExtent) {
          break;
        }
      }
    }
    var y = -above - _anchorRow;
    for (var k = 0; k < _placedCount; k++) {
      final p = _placed[k]..y = y;
      y += p.rows;
    }
  }

  PlacedItem _slot() {
    if (_placedCount == _placed.length) {
      _placed.add(PlacedItem());
    }
    return _placed[_placedCount++];
  }

  /// Builds item [i], gives its panes to painters or mounts its widget,
  /// measures it and keeps its rows.
  PlacedItem _measure(int i, int w) {
    final p = _slot();
    final index = _heights!.index;
    final item = _itemAt(i);
    p
      ..index = i
      ..item = item
      ..pooled = null
      ..child = null;
    var rows = 1;
    if (item is TextDocItem) {
      final pooled = pool.take(item.key, item.panes.length, owner: this);
      p.pooled = pooled;
      final seen = _hSeen;
      rows = _prepareItem(item, pooled, _scrollColumn, track: true);
      if (_hSeen > seen) {
        _hSeenItem = i;
      }
    } else if (item is WidgetDocItem) {
      rows = _measureWidget(p, i, item, w);
    }
    if (rows < 1) {
      rows = 1;
    }
    index.setMeasured(i, rows);
    p.rows = rows;
    return p;
  }

  // mounts and lays out a widget item; its rows. Apart from [_measure], so
  // that the closure the layout callback takes costs the items of text none
  int _measureWidget(PlacedItem p, int i, WidgetDocItem item, int w) {
    final h = host;
    if (h == null) {
      return _heights!.index.heightOf(i);
    }
    invokeLayoutCallback(() => h.mountItem(i, item.key, item.widget));
    final child = _childOf(i);
    if (child == null) {
      return 1;
    }
    child.layout(BoxConstraints(maxWidth: w), parentUsesSize: true);
    p.child = child;
    (child.parentData as RichParentData)
      ..dx = 0
      ..index = i;
    return child.height;
  }

  RenderObject? _childOf(int i) {
    for (var c = firstChild; c != null;) {
      final at = c.parentData as RichParentData;
      if (at.index == i) {
        return c;
      }
      c = at.nextSibling;
    }
    return null;
  }

  void _retainWidgets() {
    final h = host;
    if (h == null) {
      return;
    }
    _widgetKeys.clear();
    for (var k = 0; k < _placedCount; k++) {
      final p = _placed[k];
      if (p.child != null) {
        _widgetKeys.add(p.item.key);
      }
    }
    invokeLayoutCallback(() => h.retainItems(_widgetKeys));
    for (var k = 0; k < _placedCount; k++) {
      final p = _placed[k];
      final child = p.child;
      if (child != null) {
        (child.parentData as RichParentData).dy = p.y;
      }
    }
  }

  // ------------------------------------------------------------ item --

  /// The place of the pane [k] of [item]: the column it starts at and the
  /// columns of its text, after its gutter.
  (int, int) _paneBox(TextDocItem item, int k) {
    final (x0, w) = item.paneSpan(_measureWidth ?? width, k);
    final gutter = item.panes[k].gutterWidth;
    final text = w - gutter;
    return (x0 + gutter, text < 0 ? 0 : text);
  }

  /// Gives the panes of [item] to their painters and lays them out;
  /// returns the rows of the item.
  int _prepareItem(
    TextDocItem item,
    PooledItem pooled,
    int scrollCol, {
    required bool track,
  }) {
    var rows = 1;
    for (var k = 0; k < item.panes.length; k++) {
      final r = _preparePane(item, pooled, k, scrollCol);
      if (r > rows) {
        rows = r;
      }
      if (track && item.wrap == TextWrap.none) {
        final (_, textW) = _paneBox(item, k);
        final need = pooled.slots[k].cols - textW;
        if (need > _hSeen) {
          _hSeen = need;
        }
      }
    }
    pooled.item = item;
    return item.footer == null ? rows : rows + 1;
  }

  /// Gives pane [k] of [item] to its painter and lays it out; returns its
  /// rows. A line past [megaLineLength] that does not wrap is held as a
  /// window of the columns at [scrollCol].
  int _preparePane(TextDocItem item, PooledItem pooled, int k, int scrollCol) {
    final pane = item.panes[k];
    final slot = pooled.slots[k];
    final painter = slot.painter;
    final (_, textW) = _paneBox(item, k);
    final wrap = item.wrap;
    final windowable =
        wrap == TextWrap.none &&
        pane.rawText.length > megaLineLength &&
        pane.content is PackedDocContent;
    if (!identical(slot.pane, pane)) {
      slot
        ..reset()
        ..pane = pane;
      painter
        ..wrap = wrap
        ..align = pane.align
        ..tabWidth = pane.tabWidth
        ..tabOriginCol = pane.tabOriginCol;
      if (!windowable) {
        _giveWhole(slot, pane);
      }
    } else if (painter.wrap != wrap) {
      painter.wrap = wrap;
    }
    if (windowable) {
      _giveWindow(slot, pane, scrollCol, textW);
    } else if (slot.windowed) {
      slot.windowed = false;
      painter.tabOriginCol = pane.tabOriginCol;
      _giveWhole(slot, pane);
    }
    final room = wrap == TextWrap.none
        ? BoxConstraints.unbounded
        : (textW < 1 ? 1 : textW);
    final changed = painter.takeInvalidation() == TextInvalidation.layout;
    if (changed ||
        slot.laidWidth != room ||
        slot.laidOrder != _order ||
        painter.segmenterChanged(_segmenter)) {
      slot
        ..laidWidth = room
        ..laidOrder = _order;
      // a pane aligned to its right or its middle is laid out as wide as
      // its room, for the free columns of a line to be there
      painter.layout(
        BoxConstraints(
          minWidth: wrap != TextWrap.none && pane.align != TextAlign.left
              ? room
              : 0,
          maxWidth: room,
        ),
        segmenter: _segmenter,
        order: _order,
      );
    }
    return painter.height;
  }

  void _giveWhole(PaneSlot slot, DocPane pane) {
    switch (pane.content) {
      case final PackedDocContent c:
        c.applyTo(slot.painter);
      case final SpanDocContent c:
        slot.painter.spans = c.spans;
    }
  }

  void _giveWindow(PaneSlot slot, DocPane pane, int scrollCol, int textW) {
    final content = pane.content as PackedDocContent;
    final text = pane.rawText;
    if (slot.fullCols < 0) {
      slot.fullCols = TextPainter.columnWindow(
        text,
        0,
        BoxConstraints.unbounded,
        segmenter: _segmenter,
        tabWidth: pane.tabWidth,
      ).cols;
    }
    if (slot.windowed &&
        scrollCol >= slot.windowCol &&
        scrollCol + textW <= slot.windowCol + slot.windowCols) {
      return;
    }
    final sameSide = slot.windowed && slot.windowCol <= scrollCol;
    final w = TextPainter.columnWindow(
      text,
      scrollCol,
      textW + _windowMargin,
      segmenter: _segmenter,
      tabWidth: pane.tabWidth,
      fromOffset: sameSide ? slot.windowStart : 0,
      fromCol: sameSide ? slot.windowCol : 0,
    );
    slot
      ..windowed = true
      ..windowStart = w.start
      ..windowEnd = w.end
      ..windowCol = w.col
      ..windowCols = w.cols;
    slot.painter.tabOriginCol = pane.tabOriginCol + w.col;
    PackedDocContent(
      text.substring(w.start, w.end),
      content.runs,
      content.palette,
      runOffset: content.runOffset,
      runCount: content.runCount,
      baseOffset: content.baseOffset + w.start,
    ).applyTo(slot.painter);
  }

  // ----------------------------------------------------------- paint --

  @override
  void paint(PaintContext ctx) {
    final canvas = ctx.canvas;
    final styles = canvas.styles;
    // every paint starts from the base: what an overlay that moved away
    // from a row left there is covered before the rows are drawn again
    final base = styles.ownPen(styles.pen(_background));
    canvas.fill(0, 0, width, height, base);
    if (_isInline || _heights == null) {
      _paintInline(ctx, base);
      return;
    }
    for (var k = 0; k < _placedCount; k++) {
      final p = _placed[k];
      if (p.y + p.rows <= 0 || p.y >= height) {
        continue;
      }
      _paintItem(ctx, p, p.y, base, _scrollColumn);
    }
  }

  void _paintInline(PaintContext ctx, int base) {
    final heights = _heights;
    if (heights == null) {
      return;
    }
    final index = heights.index;
    final canvas = ctx.canvas;
    final (_, top, _, bottom) = canvas.clipBounds;
    final r0 = math.max(0, top - canvas.originY);
    final r1 = math.min(height, bottom - canvas.originY);
    if (index.count == 0 || r1 <= r0) {
      return;
    }
    pool.beginFrame(this);
    final first = index.itemAtRow(r0).item;
    var y = index.rowOf(first);
    var measured = false;
    final p = PlacedItem();
    for (var i = first; i < index.count && y < r1; i++) {
      final item = _itemAt(i);
      p
        ..index = i
        ..item = item
        ..pooled = null
        ..child = null;
      if (item is TextDocItem) {
        final pooled = pool.take(item.key, item.panes.length, owner: this);
        p.pooled = pooled;
        final rows = _prepareItem(item, pooled, 0, track: false);
        final h = rows < 1 ? 1 : rows;
        if (h != index.heightOf(i)) {
          index.setMeasured(i, h);
          measured = true;
        }
        p.rows = h;
      } else {
        p.rows = index.heightOf(i);
      }
      p.y = y;
      _paintItem(ctx, p, y, base, 0);
      y += p.rows;
    }
    pool.trim();
    _built.removeWhere((i, _) => i < first || y <= index.rowOf(i));
    if (measured) {
      // the rows it was laid out with were estimates: lay it out again
      _measuredInPaint = true;
      markNeedsLayout();
    }
  }

  void _paintItem(
    PaintContext ctx,
    PlacedItem p,
    int y,
    int base,
    int scrollCol,
  ) {
    final canvas = ctx.canvas;
    final styles = canvas.styles;
    final item = p.item;
    final rows = p.rows;
    // the base of the row first: what an overlay that moved away from it
    // left is covered before the text and the overlays are drawn again
    final fill = item.rowFill;
    if (fill != null) {
      canvas.fill(0, y, width, rows, styles.ownPen(styles.pen(fill)));
    }
    final highlight = _highlights.isEmpty ? null : _highlights[item.key];
    if (highlight != null && highlight.bg != null) {
      canvas.fill(0, y, width, rows, styles.pen(highlight.pen));
    }
    if (item is WidgetDocItem) {
      final child = p.child;
      if (child != null) {
        paintChild(ctx, child);
      }
      return;
    }
    if (item is! TextDocItem) {
      return;
    }
    final pooled = p.pooled;
    if (pooled == null) {
      return;
    }
    _paintChrome(canvas, item, y, rows);
    final footer = item.footer;
    final textRows = footer == null ? rows : rows - 1;
    for (var k = 0; k < item.panes.length; k++) {
      _paintPane(
        canvas,
        item,
        pooled,
        k,
        p.index,
        y,
        textRows,
        scrollCol,
        highlight,
      );
    }
    if (footer != null) {
      var x = item.indentLeft + (item.chrome?.width ?? 0);
      for (final (text, pen) in footer) {
        x += canvas.text(x, y + textRows, text, styles.pen(pen));
      }
    }
  }

  void _paintChrome(Canvas canvas, TextDocItem item, int y, int rows) {
    final chrome = item.chrome;
    if (chrome == null || chrome.width == 0) {
      return;
    }
    final styles = canvas.styles;
    for (var r = 0; r < rows; r++) {
      final runs = r == 0
          ? (chrome.firstRow ?? chrome.leading)
          : chrome.leading;
      var x = item.indentLeft;
      for (final (text, pen) in runs) {
        x += canvas.text(x, y + r, text, styles.pen(pen));
      }
    }
  }

  void _paintPane(
    Canvas canvas,
    TextDocItem item,
    PooledItem pooled,
    int k,
    int index,
    int y,
    int rows,
    int scrollCol,
    Style? highlight,
  ) {
    final pane = item.panes[k];
    final slot = pooled.slots[k];
    final painter = slot.painter;
    final styles = canvas.styles;
    final (textX, textW) = _paneBox(item, k);
    final (_, paneW) = item.paneSpan(width, k);
    final paneX = textX - pane.gutterWidth;
    final back = pane.background;
    if (back != null) {
      canvas.fill(paneX, y, paneW, rows, styles.ownPen(styles.pen(back)));
    }
    var gx = paneX;
    final spans = pane.gutterSpans;
    for (var r = 0; r < (pane.gutterEveryRow ? rows : 1); r++) {
      gx = paneX;
      // indexed: an iterator a row would be allocated, unless the compiler
      // took it out
      for (var k = 0; k < spans.length; k++) {
        final (text, pen) = spans[k];
        gx += canvas.text(gx, y + r, text, styles.pen(pen));
      }
    }
    if (textW == 0) {
      return;
    }
    painter.overlays = _overlaysOf(slot, index, item, pane, highlight);
    if (_selection.rangeFor(index, item, pane)) {
      final shift = slot.windowed ? slot.windowStart : 0;
      painter.setSelection(
        _selection.rangeStart - shift,
        _selection.rangeEnd - shift,
        _selection.pen,
        priority: OverlayLayer.selection,
      );
    } else {
      painter.clearSelection();
    }
    final x = item.wrap != TextWrap.none
        ? textX
        : textX - scrollCol + (slot.windowed ? slot.windowCol : 0);
    canvas
      ..save()
      ..clipRect(textX, y, textW, rows);
    painter.paint(canvas, x, y);
    canvas.restore();
  }

  List<TextStyleOverlay> _overlaysOf(
    PaneSlot slot,
    int index,
    TextDocItem item,
    DocPane pane,
    Style? highlight,
  ) {
    final source = _overlays?.overlaysFor(index, item, pane) ?? const [];
    final shift = slot.windowed ? slot.windowStart : 0;
    var given = source;
    if (shift != 0 && source.isNotEmpty) {
      given = [
        for (final o in source)
          TextStyleOverlay(
            o.start - shift,
            o.end - shift,
            o.pen,
            priority: o.priority,
          ),
      ];
    }
    if (highlight == null) {
      slot
        ..highlightSource = null
        ..highlightOverlays = null;
      return given;
    }
    final length = slot.windowed
        ? slot.windowEnd - slot.windowStart
        : pane.rawText.length;
    if (!identical(slot.highlightSource, highlight) ||
        slot.highlightLength != length) {
      slot
        ..highlightSource = highlight
        ..highlightLength = length
        ..highlightOverlays = [
          TextStyleOverlay(
            0,
            length,
            highlight.pen,
            priority: OverlayLayer.itemHighlight,
          ),
        ];
    }
    final own = slot.highlightOverlays!;
    return given.isEmpty ? own : [...own, ...given];
  }

  /// Whether a paint found rows that were not what the layout estimated,
  /// and asked for another layout (inline mode).
  bool get measuredInPaint => _measuredInPaint;

  // ------------------------------------------------------- selection --

  @override
  bool get hasSelectableContent => _selection.hasContent;

  @override
  SelectionAnchor? get firstSelectionAnchor => _selection.first;

  @override
  SelectionAnchor? get lastSelectionAnchor => _selection.last;

  @override
  bool hitTestSelection(
    int x,
    int y,
    SurfaceHitBuffer into, {
    SelectionGranularity granularity = SelectionGranularity.grapheme,
    int? paneLock,
    WordRange? words,
  }) => _selection.hit(
    x,
    y,
    into,
    granularity: granularity,
    paneLock: paneLock,
    words: words,
  );

  @override
  SelectionAnchor anchorOf(SurfaceHitBuffer hit, int offset) =>
      _selection.anchorOf(hit, offset);

  @override
  void applySelection(SurfaceSelection? selection, Pen pen) =>
      _selection.apply(selection, pen);

  @override
  void writeSelectedText(
    SurfaceSelection selection,
    StringSink out, {
    required bool trimTrailingBlanks,
    int? maxBytes,
  }) => _selection.write(
    selection,
    out,
    trimTrailingBlanks: trimTrailingBlanks,
    maxBytes: maxBytes,
  );

  @override
  bool scrollSelectionBy(int rows, int columns) =>
      _selection.scrollSelectionBy(rows, columns);

  @override
  void onSelectionDragChanged(bool active) => _selection.dragChanged(active);

  @override
  SelectionAnchor anchorAtOffset(int offset) =>
      _selection.anchorAtOffset(offset);

  @override
  int offsetOfAnchor(SelectionAnchor anchor) =>
      _selection.offsetOfAnchor(anchor as DocPosition);

  // ------------------------------------------------------- intrinsic --

  @override
  int computeMinIntrinsicWidth(int height) => 0;

  @override
  int computeMaxIntrinsicWidth(int height) => _document.knownMaxWidth ?? 0;

  @override
  int computeMinIntrinsicHeight(int width) => _intrinsicRows(width);

  @override
  int computeMaxIntrinsicHeight(int width) => _intrinsicRows(width);

  int _intrinsicRows(int width) {
    // asked before the layout, which may come at a width and a document of
    // other rows than the last: the rows are those of this width and
    // document, measured for the small ones, estimated for the others
    final segmenter = owner?.segmenter ?? _segmenter;
    if (width != _lastWidth || !identical(_buildCtx.segmenter, segmenter)) {
      _lastWidth = width;
      _segmenter = segmenter;
      _buildCtx = DocBuildContext(width: width, segmenter: segmenter);
      _built.clear();
    }
    _syncDocument(width);
    _measureInline(width);
    return _heights!.index.totalRows;
  }
}

int _less(int content, int viewport) =>
    content - viewport > 0 ? content - viewport : 0;

/// What the selection port and the semantics port ask of the viewport,
/// answered from its private state.
final class _SelectionBridge implements SelectionHost {
  _SelectionBridge(this._r);

  final RenderRichViewport _r;

  @override
  RichDocument get document => _r._document;

  @override
  int get width => _r.width;

  @override
  int get height => _r.height;

  @override
  int get scrollColumn => _r._scrollColumn;

  @override
  int get firstVisible {
    if (!_r._viewportLaidOut) {
      return _r._document.itemCount == 0 || _r._heights == null ? -1 : 0;
    }
    return _r._firstVisible;
  }

  @override
  int get lastVisible =>
      _r._viewportLaidOut ? _r._lastVisible : _r._document.itemCount - 1;

  @override
  PlacedItem? placedFor(int index) {
    if (_r._placedCount == 0 || !_r._viewportLaidOut) {
      return null;
    }
    final at = index - _r._placed[0].index;
    return at >= 0 && at < _r._placedCount ? _r._placed[at] : null;
  }

  @override
  void forEachPlaced(void Function(PlacedItem placed) visit) {
    if (!_r._viewportLaidOut) {
      return;
    }
    for (var k = 0; k < _r._placedCount; k++) {
      visit(_r._placed[k]);
    }
  }

  @override
  PlacedItem? placedAtRow(int y) {
    final heights = _r._heights;
    if (heights == null) {
      return null;
    }
    if (_r._viewportLaidOut) {
      for (var k = 0; k < _r._placedCount; k++) {
        final p = _r._placed[k];
        if (y >= p.y && y < p.y + p.rows) {
          return p;
        }
      }
      return null;
    }
    // inline: the rows of the items are the index's; the item is made
    // ready as a paint makes it
    final index = heights.index;
    if (index.count == 0 || y < 0 || y >= _r.height) {
      return null;
    }
    final i = index.itemAtRow(y).item;
    final item = _r._itemAt(i);
    final p = PlacedItem()
      ..index = i
      ..item = item
      ..y = index.rowOf(i)
      ..rows = index.heightOf(i);
    if (item is TextDocItem) {
      final pooled = _r.pool.take(item.key, item.panes.length, owner: _r);
      p.pooled = pooled;
      _r._prepareItem(item, pooled, 0, track: false);
    }
    return p;
  }

  @override
  PaneRegion paneRegion(TextDocItem item, int k) {
    final measure = _r._measureWidth ?? _r.width;
    final gutter = item.panes[k].gutterWidth;
    final text = item.paneWidth(measure, k) - gutter;
    return _region
      ..x = item.paneColumn(_r.width, k)
      ..w = item.paneWidth(_r.width, k)
      ..textX = item.paneColumn(measure, k) + gutter
      ..textW = text < 0 ? 0 : text;
  }

  final _region = PaneRegion();

  @override
  DocItem itemAt(int index) => _r._itemAt(index);

  @override
  void markNeedsPaint() => _r.markNeedsPaint();

  @override
  bool scrollBy(int rows, int columns) {
    var moved = false;
    final v = _r.vertical;
    if (rows != 0 && v != null && v.hasExtents) {
      final from = v.pixels;
      v.jumpTo(from + rows);
      moved = v.pixels != from;
    }
    final h = _r.horizontal;
    if (columns != 0 && h != null && h.hasExtents) {
      final from = h.pixels;
      h.jumpTo(from + columns);
      moved = moved || h.pixels != from;
    }
    return moved;
  }

  @override
  void holdFollowing(bool held) {
    if (held != _r._dragging) {
      _r._dragging = held;
      _r.markNeedsLayout();
    }
  }

  @override
  void selectionChanged() => _r.onSelectionChanged?.call();
}
