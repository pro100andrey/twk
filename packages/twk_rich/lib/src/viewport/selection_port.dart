import 'dart:collection';
import 'dart:math' as math;

import 'package:twk/twk.dart' show isSelectionExcluded;
import 'package:twk_core/twk_core.dart';

import '../document/document.dart';
import 'overlays.dart';
import 'painter_pool.dart';

/// The pane id of the text a mounted `WidgetDocItem` holds: the places of
/// that text are offsets into the texts of the item's selectable surfaces,
/// joined by line breaks.
const widgetPaneId = -1;

/// An item in the window, as the last layout placed it.
final class PlacedItem {
  /// The item's index in the document.
  var index = 0;

  /// The item as built.
  late DocItem item;

  /// The painters of its panes, for a text item.
  PooledItem? pooled;

  /// The mounted render object of a widget item.
  RenderObject? child;

  /// The row of its top relative to the viewport's top; negative above.
  var y = 0;

  /// Its height in rows.
  var rows = 1;
}

/// Where a pane of a text item is: its columns, and those of its text,
/// after the gutter.
///
/// One object the viewport sets again at each call, valid until the next:
/// a drag asks for one at every move.
final class PaneRegion {
  /// The column the pane starts at, gutter included.
  var x = 0;

  /// The columns of the pane, gutter included.
  var w = 0;

  /// The column its text starts at.
  var textX = 0;

  /// The columns of its text.
  var textW = 0;
}

/// What the selection port asks of the viewport it is the selection of:
/// the document, the items as the last layout placed them and where their
/// panes are, and the few things it moves.
abstract interface class SelectionHost {
  /// What is shown.
  RichDocument get document;

  /// The viewport's size.
  int get width;

  /// See [width].
  int get height;

  /// The column at the viewport's left (0 where it does not scroll along).
  int get scrollColumn;

  /// The first of the items any row of which is in view; negative for
  /// none.
  int get firstVisible;

  /// The last of the items any row of which is in view.
  int get lastVisible;

  /// The item at the row [y] of the viewport (negative above), made ready
  /// to be asked about: its painters laid out. Null where none is.
  PlacedItem? placedAtRow(int y);

  /// The item [index] as the last layout placed it; null when it was not.
  PlacedItem? placedFor(int index);

  /// Calls [visit] with each item placed.
  void forEachPlaced(void Function(PlacedItem placed) visit);

  /// Where the pane [k] of [item] is: an object the host keeps and sets
  /// again at the next call.
  PaneRegion paneRegion(TextDocItem item, int k);

  /// The item [index] built, as the viewport holds it or as the document
  /// builds it.
  DocItem itemAt(int index);

  /// Asks for a paint.
  void markNeedsPaint();

  /// Moves the window by [rows] and [columns]; whether it moved.
  bool scrollBy(int rows, int columns);

  /// Holds the end-following of the viewport off while a drag selects.
  void holdFollowing(bool held);

  /// Told that something is or is no longer selected.
  void selectionChanged();
}

// a range that reaches past any text
const int _toEnd = 1 << 30;

// the panes whose overlay is kept, at most
const _overlayCacheMax = 512;

/// The selection of a `RenderRichViewport`, as a unit of its own: the
/// [SelectableSurface] it is, answered over the document and the items in
/// view. The places are [DocPosition]s, found by key, so that the selection
/// is the same where its items are not in view and across changes of the
/// document; only the items in view are laid out for a question, and a copy
/// is the text of the document's own, written item by item, with no
/// painter for any.
final class ViewportSelectionPort {
  /// The selection of a viewport, which [_host] answers for.
  ViewportSelectionPort(this._host);

  final SelectionHost _host;

  SurfaceSelection? _applied;
  var _pen = const Pen();
  // the places of [_applied] as the document has them now, by key
  DocPosition? _from;
  DocPosition? _to;
  int? _lock;
  var _seen = 0;
  var _nestedGiven = const <SelectableSurface>[];
  // the overlay last given for a pane, kept while its range and the pen are
  // those asked for again: a pane the selection covers whole, frame after
  // frame of a drag, is given the one list, which its painter then knows
  // for the same and does not order again
  final _overlayOf = HashMap<DocPane, List<TextStyleOverlay>>.identity();

  RichDocument get _doc => _host.document;

  /// What is selected, as the area last told.
  SurfaceSelection? get selection => _applied;

  /// Whether anything is selected.
  bool get hasSelection => _from != null;

  /// Whether there is anything to select, answered from the count of items.
  bool get hasContent => _doc.itemCount > 0;

  // -------------------------------------------------------- the ends --

  /// The first place of the document.
  DocPosition? get first {
    if (_doc.itemCount == 0) {
      return null;
    }
    return DocPosition(_doc.keyAt(0), 0, _firstPane(_host.itemAt(0)), 0);
  }

  /// The last place of the document.
  DocPosition? get last {
    final n = _doc.itemCount;
    if (n == 0) {
      return null;
    }
    final item = _host.itemAt(n - 1);
    if (item is TextDocItem && item.panes.isNotEmpty) {
      final pane = item.panes.last;
      return DocPosition(item.key, n - 1, pane.id, pane.rawText.length);
    }
    return DocPosition(item.key, n - 1, _firstPane(item), 0);
  }

  int _firstPane(DocItem item) => item is TextDocItem && item.panes.isNotEmpty
      ? item.panes.first.id
      : widgetPaneId;

  // ----------------------------------------------------------- offsets --

  /// The place [offset] code units into the text of the whole document, as
  /// a copy writes it: its items' texts (the panes of one joined by the
  /// item's separator) divided by line breaks. Items are read in order from
  /// the first, one at a time.
  DocPosition anchorAtOffset(int offset) {
    final n = _doc.itemCount;
    if (offset >= _toEnd) {
      return last ?? const DocPosition(0, 0, 0, 0);
    }
    var left = offset < 0 ? 0 : offset;
    for (var i = 0; i < n; i++) {
      final length = _itemLength(i);
      if (left <= length) {
        return _positionIn(i, left);
      }
      left -= length + 1;
    }
    return last ?? const DocPosition(0, 0, 0, 0);
  }

  /// The offset of [anchor] into the text of the whole document: the
  /// reverse of [anchorAtOffset].
  int offsetOfAnchor(DocPosition anchor) {
    final at = _doc.indexOfKey(anchor.key) ?? anchor.indexHint;
    var offset = 0;
    final n = math.min(at, _doc.itemCount);
    for (var i = 0; i < n; i++) {
      offset += _itemLength(i) + 1;
    }
    if (at >= _doc.itemCount) {
      return offset;
    }
    final item = _host.itemAt(at);
    return offset + _itemOffset(anchor, item);
  }

  int _itemLength(int index) {
    final placed = _host.placedFor(index);
    if (placed != null && placed.item is WidgetDocItem) {
      final nested = _nested(placed);
      if (nested.isNotEmpty) {
        return nested.last.base + nested.last.length;
      }
    }
    final sink = _LengthSink();
    _doc.writePlainText(index, 0, _toEnd, sink);
    return sink.length;
  }

  // the place [offset] into the item's text (all panes)
  DocPosition _positionIn(int index, int offset) {
    final item = _host.itemAt(index);
    if (item is! TextDocItem || item.panes.isEmpty) {
      return DocPosition(item.key, index, widgetPaneId, offset);
    }
    var base = 0;
    for (var k = 0; k < item.panes.length; k++) {
      final pane = item.panes[k];
      final end = base + pane.rawText.length;
      if (offset <= end || k == item.panes.length - 1) {
        return DocPosition(
          item.key,
          index,
          pane.id,
          math.max(0, math.min(offset - base, pane.rawText.length)),
        );
      }
      base = end + item.copySeparator.length;
    }
    return DocPosition(item.key, index, item.panes.last.id, 0);
  }

  // the offset of [pos] into the text of its item, all panes
  int _itemOffset(DocPosition pos, DocItem item) {
    if (item is! TextDocItem) {
      return pos.offset;
    }
    var base = 0;
    for (final pane in item.panes) {
      if (pane.id == pos.paneId) {
        return base + math.min(pos.offset, pane.rawText.length);
      }
      base += pane.rawText.length + item.copySeparator.length;
    }
    return base;
  }

  int _paneBase(TextDocItem item, DocPane of) {
    var base = 0;
    for (final pane in item.panes) {
      if (identical(pane, of)) {
        return base;
      }
      base += pane.rawText.length + item.copySeparator.length;
    }
    return base;
  }

  // ------------------------------------------------------------ apply --

  /// Takes what the area says is selected, to be drawn in [pen]: only
  /// paint changes.
  void apply(SurfaceSelection? selection, Pen pen) {
    if (selection == _applied && pen == _pen) {
      return;
    }
    final was = hasSelection;
    _applied = selection;
    _pen = pen;
    if (selection == null) {
      _from = _to = null;
      _lock = null;
    } else {
      var a = _normalize(selection.start as DocPosition);
      var b = _normalize(selection.end as DocPosition);
      if (a.compareTo(b) > 0) {
        (a, b) = (b, a);
      }
      _from = a;
      _to = b;
      _lock = selection.paneId;
      _seen = _doc.version;
    }
    _applyNested();
    _host.markNeedsPaint();
    if (was != hasSelection) {
      _host.selectionChanged();
    }
  }

  DocPosition _normalize(DocPosition p) {
    final n = _doc.itemCount;
    final at = _doc.indexOfKey(p.key) ?? p.indexHint;
    final index = at < 0 ? 0 : (at >= n ? n - 1 : at);
    return index == p.indexHint
        ? p
        : DocPosition(p.key, index, p.paneId, p.offset);
  }

  /// The document changed: the places of the selection are found again by
  /// key, and where an item is gone, at the nearest one.
  void documentChanged() {
    final a = _from;
    final b = _to;
    if (a == null || b == null) {
      return;
    }
    var x = _remap(a);
    var y = _remap(b);
    if (x == null || y == null) {
      _from = _to = null;
      _lock = null;
      _applied = null;
      _applyNested();
      _host
        ..markNeedsPaint()
        ..selectionChanged();
      return;
    }
    if (x.compareTo(y) > 0) {
      (x, y) = (y, x);
    }
    _from = x;
    _to = y;
    _seen = _doc.version;
    _host.markNeedsPaint();
  }

  DocPosition? _remap(DocPosition p) {
    final at = _doc.indexOfKey(p.key);
    if (at != null) {
      return at == p.indexHint ? p : DocPosition(p.key, at, p.paneId, p.offset);
    }
    return p.resolve(_doc, sinceVersion: _seen);
  }

  /// A layout placed the items again: what is mounted may be others.
  void layoutDone() {
    if (_from != null || _nestedGiven.isNotEmpty) {
      _applyNested();
    }
  }

  // the ends of the selection as the document has them, for [selection]
  (DocPosition, DocPosition, int?) _ends(SurfaceSelection selection) {
    if (identical(selection, _applied) ||
        (_applied != null && selection == _applied)) {
      final a = _from;
      final b = _to;
      if (a != null && b != null) {
        return (a, b, _lock);
      }
    }
    var a = _normalize(selection.start as DocPosition);
    var b = _normalize(selection.end as DocPosition);
    if (a.compareTo(b) > 0) {
      (a, b) = (b, a);
    }
    return (a, b, selection.paneId);
  }

  // -------------------------------------------------------- overlays --

  /// The selection's overlay on the pane [pane] of [item] at [index]: its
  /// range of the pane's text in [OverlayLayer.selection]; none for a pane
  /// the selection does not reach.
  List<TextStyleOverlay> overlaysFor(
    int index,
    TextDocItem item,
    DocPane pane,
  ) {
    final from = _from;
    final to = _to;
    if (from == null ||
        to == null ||
        index < from.indexHint ||
        index > to.indexHint) {
      return const [];
    }
    final length = pane.rawText.length;
    int s;
    int e;
    final lock = _lock;
    if (lock != null) {
      if (pane.id != lock) {
        return const [];
      }
      s = index == from.indexHint ? from.offset : 0;
      e = index == to.indexHint ? to.offset : length;
    } else {
      final base = _paneBase(item, pane);
      final a = index == from.indexHint ? _itemOffset(from, item) : 0;
      final b = index == to.indexHint ? _itemOffset(to, item) : _toEnd;
      s = a - base;
      e = b - base;
    }
    s = s < 0 ? 0 : (s > length ? length : s);
    e = e < 0 ? 0 : (e > length ? length : e);
    if (s >= e) {
      return const [];
    }
    final kept = _overlayOf[pane];
    if (kept != null) {
      final o = kept[0];
      if (o.start == s && o.end == e && o.pen == _pen) {
        return kept;
      }
    }
    if (_overlayOf.length >= _overlayCacheMax) {
      _overlayOf.clear();
    }
    // of the one length: the painter takes it and does not grow it, which
    // a list literal would be made able to
    return _overlayOf[pane] = List.filled(
      1,
      TextStyleOverlay(s, e, _pen, priority: OverlayLayer.selection),
    );
  }

  // ---------------------------------------------------------- hit test --

  /// What the cell [x], [y] of the viewport stands for, written to [into];
  /// see [SelectableSurface.hitTestSelection].
  bool hit(
    int x,
    int y,
    SurfaceHitBuffer into, {
    required SelectionGranularity granularity,
    int? paneLock,
    WordRange? words,
  }) {
    final n = _doc.itemCount;
    if (n == 0) {
      return false;
    }
    final first = _host.firstVisible;
    if (first < 0) {
      return false;
    }
    final last = _host.lastVisible;
    if (y < 0) {
      _setStart(into, first, paneLock);
      return true;
    }
    if (y >= _host.height) {
      _setEnd(into, last, paneLock);
      return true;
    }
    final placed = _host.placedAtRow(y);
    if (placed == null) {
      _setEnd(into, last, paneLock);
      return true;
    }
    final item = placed.item;
    if (item is TextDocItem) {
      _hitText(placed, item, x, y, into, granularity, paneLock, words);
      return true;
    }
    _hitWidget(placed, x, y, into, granularity, words);
    return true;
  }

  /// The place of the item, pane and offset [hit] holds.
  DocPosition anchorOf(SurfaceHitBuffer hit, int offset) =>
      DocPosition(hit.key!, hit.index, hit.pane, offset);

  /// The place [offset] of the pane [pane] of the item [index] is, in [into]
  /// the empty range there, held to the pane [paneId].
  void _setPlace(
    SurfaceHitBuffer into,
    DocItem item,
    int index,
    int pane,
    int offset, [
    int? paneId,
  ]) => into.set(
    offset,
    offset,
    index: index,
    pane: pane,
    paneId: paneId,
    key: item.key,
  );

  void _setStart(SurfaceHitBuffer into, int index, int? lock) {
    final item = _host.itemAt(index);
    _setPlace(into, item, index, lock ?? _firstPane(item), 0);
  }

  // the end of the item's text, or the place a lock gives
  void _setEnd(SurfaceHitBuffer into, int index, int? lock) {
    final item = _host.itemAt(index);
    if (item is TextDocItem && item.panes.isNotEmpty) {
      final pane = lock == null
          ? item.panes.last
          : (item.paneById(lock) ?? item.panes.last);
      _setPlace(into, item, index, pane.id, pane.rawText.length);
      return;
    }
    _setPlace(into, item, index, widgetPaneId, _itemLength(index));
  }

  // where the item after [index] starts, or where [index] ends
  void _setAfter(SurfaceHitBuffer into, int index, int? lock, int? paneId) {
    if (index + 1 < _doc.itemCount) {
      _setStart(into, index + 1, lock);
    } else {
      _setEnd(into, index, lock);
    }
    into.paneId = paneId;
  }

  // the range [from], [to] of [pane]
  static void _setSpan(
    SurfaceHitBuffer into,
    TextDocItem item,
    int index,
    DocPane pane,
    int? paneId,
    int from,
    int to,
  ) => into.set(
    from,
    to,
    index: index,
    pane: pane.id,
    paneId: paneId,
    key: item.key,
  );

  void _hitText(
    PlacedItem placed,
    TextDocItem item,
    int x,
    int y,
    SurfaceHitBuffer into,
    SelectionGranularity granularity,
    int? lock,
    WordRange? words,
  ) {
    final index = placed.index;
    final panes = item.panes;
    if (panes.isEmpty) {
      _setPlace(into, item, index, 0, 0);
      return;
    }
    final k = _paneAt(item, x, lock);
    final pane = panes[k];
    final locks = panes.length > 1 && item.lockPanes;
    final paneId = locks ? pane.id : null;
    final pooled = placed.pooled;
    final text = pane.rawText;
    if (pooled == null || k >= pooled.slots.length) {
      _setSpan(into, item, index, pane, paneId, 0, 0);
      return;
    }
    final slot = pooled.slots[k];
    final painter = slot.painter;
    final region = _host.paneRegion(item, k);
    final shift = slot.windowed ? slot.windowStart : 0;
    final ly = y - placed.y;
    if (granularity == SelectionGranularity.line) {
      painter.locateText(-1, ly);
      selectionLineAt(
        text,
        math.min(painter.locatedStart + shift, text.length),
        into,
      );
      _setSpan(into, item, index, pane, paneId, into.from, into.to);
      return;
    }
    final int lx;
    if (x < region.textX) {
      lx = -1;
    } else if (x >= region.textX + region.textW) {
      lx = 1 << 20;
    } else if (item.wrap != TextWrap.none) {
      lx = x - region.textX;
    } else {
      lx =
          x -
          region.textX +
          _host.scrollColumn -
          (slot.windowed ? slot.windowCol : 0);
    }
    painter.locateText(lx, ly);
    final s = painter.locatedStart + shift;
    if (s >= text.length) {
      _setAfter(into, index, lock ?? (locks ? pane.id : null), paneId);
      return;
    }
    _setSpan(
      into,
      item,
      index,
      pane,
      paneId,
      s,
      math.min(painter.locatedEnd + shift, text.length),
    );
    if (granularity == SelectionGranularity.word &&
        words != null &&
        s < into.to) {
      words(text, into);
    }
  }

  int _paneAt(TextDocItem item, int x, int? lock) {
    final panes = item.panes;
    if (lock != null) {
      for (var k = 0; k < panes.length; k++) {
        if (panes[k].id == lock) {
          return k;
        }
      }
      return 0;
    }
    var at = 0;
    for (var k = panes.length - 1; k > 0; k--) {
      if (_host.paneRegion(item, k).x <= x) {
        at = k;
        break;
      }
    }
    if (panes[at].selectable) {
      return at;
    }
    // a pane that only draws (the line between a diff's sides, or the
    // blank half of a row with one side): the selectable pane nearest by
    // column, the earlier where two are as near
    var best = at;
    var bestGap = 1 << 30;
    for (var k = 0; k < panes.length; k++) {
      if (!panes[k].selectable) {
        continue;
      }
      final r = _host.paneRegion(item, k);
      final gap = x < r.x
          ? r.x - x
          : (x >= r.x + r.w ? x - (r.x + r.w) + 1 : 0);
      if (gap < bestGap) {
        best = k;
        bestGap = gap;
      }
    }
    return best;
  }

  // -------------------------------------------------------- nested --

  // the selectable surfaces of the widget of a mounted item, in the order
  // of its tree, with where each is from the viewport's top left, and the
  // offset its text starts at in the item's text
  List<_Nested> _nested(PlacedItem placed) {
    final child = placed.child;
    if (child == null) {
      return const [];
    }
    final found = <_Nested>[];
    var base = 0;
    void visit(RenderObject o, int dx, int dy) {
      // the viewport wraps the widget in one, to be left out of the area's
      // own walk: what is in the widget below it is not left out by that
      if (!identical(o, child) && isSelectionExcluded(o)) {
        return;
      }
      if (o is SelectableSurface &&
          o.width > 0 &&
          o.height > 0 &&
          o.hasSelectableContent) {
        final s = o;
        final length = s.offsetOfAnchor(s.lastSelectionAnchor!);
        found.add(_Nested(s, dx, dy, base, length));
        base += length + 1;
      }
      o.visitChildren(
        (c) => visit(c, dx + c.parentData.dx, dy + c.parentData.dy),
      );
    }

    final at = child.parentData;
    visit(child, at.dx, at.dy);
    return found;
  }

  // what a nested surface answers, one object for every hit
  final _nestedHit = SurfaceHitBuffer();

  void _hitWidget(
    PlacedItem placed,
    int x,
    int y,
    SurfaceHitBuffer into,
    SelectionGranularity granularity,
    WordRange? words,
  ) {
    final index = placed.index;
    final item = placed.item;
    final nested = _nested(placed);
    if (nested.isEmpty) {
      _setPlace(into, item, index, widgetPaneId, 0);
      return;
    }
    // the surface the row is in, else the nearest by rows
    var best = nested.first;
    var bestRows = 1 << 30;
    for (final s in nested) {
      final rows = y < s.dy
          ? s.dy - y
          : (y >= s.dy + s.surface.height
                ? y - (s.dy + s.surface.height) + 1
                : 0);
      if (rows < bestRows) {
        best = s;
        bestRows = rows;
      }
    }
    final h = _nestedHit;
    if (!best.surface.hitTestSelection(
      x - best.dx,
      y - best.dy,
      h,
      granularity: granularity,
      words: words,
    )) {
      _setPlace(into, item, index, widgetPaneId, best.base);
      return;
    }
    // the nested surface's places are its own objects: the offsets into its
    // text are theirs
    final from = best.surface.offsetOfAnchor(best.surface.anchorOf(h, h.from));
    final to = h.to == h.from
        ? from
        : best.surface.offsetOfAnchor(best.surface.anchorOf(h, h.to));
    into.set(
      best.base + from,
      best.base + to,
      index: index,
      pane: widgetPaneId,
      key: item.key,
    );
  }

  // gives the surfaces of the widget items in view the part of the
  // selection that is theirs; takes it from those that had one
  void _applyNested() {
    final previous = _nestedGiven;
    _nestedNew = const <SelectableSurface>[];
    _nestedFrom = _from;
    _nestedTo = _to;
    if (_nestedFrom != null && _nestedTo != null && _lock == null) {
      _host.forEachPlaced(_applyNestedTo);
    }
    final given = _nestedNew;
    _nestedFrom = _nestedTo = null;
    _nestedNew = const <SelectableSurface>[];
    // by index: a for-in is an iterator a move of a drag
    for (var i = 0; i < previous.length; i++) {
      final s = previous[i];
      if (!given.contains(s)) {
        s.applySelection(null, _pen);
      }
    }
    _nestedGiven = given;
  }

  // what _applyNested's walk is of, in fields, so that its callback is made
  // once and an apply (a drag's every move) makes no closure
  DocPosition? _nestedFrom;
  DocPosition? _nestedTo;
  var _nestedNew = const <SelectableSurface>[];
  late final void Function(PlacedItem) _applyNestedTo = _applyNestedOf;

  void _applyNestedOf(PlacedItem placed) {
    final from = _nestedFrom!;
    final to = _nestedTo!;
    if (placed.item is! WidgetDocItem ||
        placed.child == null ||
        placed.index < from.indexHint ||
        placed.index > to.indexHint) {
      return;
    }
    final s = placed.index == from.indexHint ? from.offset : 0;
    final e = placed.index == to.indexHint ? to.offset : _toEnd;
    for (final n in _nested(placed)) {
      final a = math.max(s - n.base, 0);
      final b = math.min(e - n.base, n.length);
      if (a >= b) {
        continue;
      }
      n.surface.applySelection(
        SurfaceSelection(
          n.surface.anchorAtOffset(a),
          n.surface.anchorAtOffset(b),
        ),
        _pen,
      );
      if (_nestedNew.isEmpty) {
        _nestedNew = <SelectableSurface>[];
      }
      _nestedNew.add(n.surface);
    }
  }

  // ------------------------------------------------------------ copy --

  /// Writes the text of [selection] to [out]: the document's own text of
  /// each item in range, written as it is read (an item at a time, none
  /// kept), the items divided by line breaks, the panes of an item by its
  /// separator, or the one pane of a selection that is held to it. The
  /// text of a mounted widget item is that of its surfaces.
  void write(
    SurfaceSelection selection,
    StringSink out, {
    required bool trimTrailingBlanks,
    int? maxBytes,
  }) {
    final n = _doc.itemCount;
    if (n == 0) {
      return;
    }
    final (from, to, lock) = _ends(selection);
    final sink = CountingSink(out);
    final buffer = StringBuffer();
    final first = from.indexHint;
    final lastIndex = math.min(to.indexHint, n - 1);
    var wrote = false;
    for (var i = first; i <= lastIndex; i++) {
      // under a lock an item without that pane has no text to give
      if (lock != null) {
        final item = _host.itemAt(i);
        if (item is! TextDocItem || item.paneById(lock) == null) {
          continue;
        }
      }
      // the cap holds before the separator too: one that does not fit is
      // not written
      if (wrote) {
        if (maxBytes != null && maxBytes - sink.bytes < 1) {
          return;
        }
        sink.write('\n');
      }
      wrote = true;
      final remaining = maxBytes == null ? null : maxBytes - sink.bytes;
      if (remaining != null && remaining <= 0) {
        return;
      }
      final isFirst = i == first;
      final isLast = i == lastIndex && i == to.indexHint;
      buffer.clear();
      final placed = _host.placedFor(i);
      final nested = placed != null && placed.item is WidgetDocItem
          ? _nested(placed)
          : const <_Nested>[];
      // the range of the item's whole text, which the blanks that end a line
      // are judged by
      int s;
      int e;
      if (nested.isNotEmpty) {
        s = 0;
        e = _toEnd;
        _writeNested(nested, buffer);
        if (isFirst) {
          s = from.offset;
        }
        if (isLast) {
          e = to.offset;
        }
      } else if (lock != null) {
        s = isFirst ? from.offset : 0;
        e = isLast ? to.offset : _toEnd;
        _doc.writePlainText(i, 0, _toEnd, buffer, paneId: lock);
      } else {
        s = 0;
        e = _toEnd;
        if (isFirst || isLast) {
          final item = _host.itemAt(i);
          s = isFirst ? _itemOffset(from, item) : 0;
          e = isLast ? _itemOffset(to, item) : _toEnd;
        }
        _doc.writePlainText(i, 0, _toEnd, buffer);
      }
      final text = buffer.toString();
      writeSelectedTextRange(
        text,
        s,
        e,
        sink,
        trim: trimTrailingBlanks,
        maxBytes: remaining,
      );
    }
  }

  // the whole text of the surfaces of a widget item, divided by line breaks
  void _writeNested(List<_Nested> nested, StringBuffer out) {
    var wrote = false;
    for (final n in nested) {
      if (wrote) {
        out.write('\n');
      }
      wrote = true;
      final surface = n.surface;
      surface.writeSelectedText(
        SurfaceSelection(
          surface.firstSelectionAnchor!,
          surface.lastSelectionAnchor!,
        ),
        out,
        trimTrailingBlanks: false,
      );
    }
  }

  // ------------------------------------------------------------ drag --

  /// Moves the window for a drag past its edge.
  bool scrollSelectionBy(int rows, int columns) =>
      _host.scrollBy(rows, columns);

  /// A drag that selects here started or ended.
  void dragChanged(bool active) => _host.holdFollowing(active);
}

// a selectable surface in a widget item, where it is, and where its text
// starts and how long it is in the item's text
final class _Nested {
  const _Nested(this.surface, this.dx, this.dy, this.base, this.length);

  final SelectableSurface surface;
  final int dx;
  final int dy;
  final int base;
  final int length;
}

// counts what is written, keeping none of it
final class _LengthSink implements StringSink {
  var length = 0;

  @override
  void write(Object? object) => length += '$object'.length;

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) {
    var first = true;
    for (final o in objects) {
      if (!first) {
        length += separator.length;
      }
      first = false;
      write(o);
    }
  }

  @override
  void writeCharCode(int charCode) => length += charCode > 0xFFFF ? 2 : 1;

  @override
  void writeln([Object? object = '']) => length += '$object'.length + 1;
}
