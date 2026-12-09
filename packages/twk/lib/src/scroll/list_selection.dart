/// What a [ListView] with `itemText` gives a `SelectionArea` to select in:
/// one [SelectableSurface] for all its items, built or not, which draws the
/// selection over the cells the items painted.
///
/// @docImport '../gestures/selection.dart';
/// @docImport 'list_view.dart';
library;

import 'dart:math' show max, min;

import 'package:twk_core/twk_core.dart'
    show
        BoxConstraints,
        ClusterScan,
        CountingSink,
        ListParentData,
        PaintContext,
        Pen,
        PipelineTextOrder,
        RenderList,
        RenderObject,
        RenderObjectWithChildMixin,
        TextOrder,
        TextPainter,
        TextSegmenter,
        TextWrap;

import '../framework/framework.dart';
import '../gestures/selectable_surface.dart';
import '../layout/one_child.dart';
import 'scrollable.dart';

/// Puts the selectable text of a [ListView] around [child], the list: a
/// [SelectableSurface] for all the items, those not built too, over a child
/// in which the items are [ExcludeSelection]s.
///
/// The surface has the places of the items' texts, an item and an offset
/// into its text, and asks [itemText] for the items it needs: those the
/// pointer is over, those a copy covers, those that are drawn. The text of
/// the list is never made as a whole. What is selected is drawn by the
/// surface over what the items painted, nothing is built again.
final class SelectableListItems extends SingleChildRenderObjectWidget {
  /// Selects in [itemCount] items whose text [itemText] gives, of a list
  /// [reverse] (item 0 at the bottom) or not, whose [separated] children
  /// are the items at the even indices, scrolled by [position].
  const SelectableListItems({
    required this.itemCount,
    required this.itemText,
    required this.reverse,
    required this.separated,
    required this.position,
    required Widget child,
    super.key,
  }) : super(child: child);

  /// How many items the list has.
  final int itemCount;

  /// The text of an item.
  final String Function(int index) itemText;

  /// Whether item 0 is at the bottom.
  final bool reverse;

  /// Whether a separator is between each two items.
  final bool separated;

  /// What scrolls the list.
  final ScrollPosition position;

  @override
  SingleChildRenderObjectElement createElement() => OneChildElement(this);

  @override
  RenderSelectableList createRenderObject(BuildContext context) =>
      RenderSelectableList(this);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderSelectableList renderObject,
  ) => renderObject.update(this);
}

/// The place of an offset into the text of one item of a [ListView]: the
/// item's position on the screen (0 the top) and the offset into its text,
/// in UTF-16 code units.
final class _ItemAnchor implements SelectionAnchor {
  const _ItemAnchor(this.item, this.offset);

  final int item;
  final int offset;

  @override
  int compareTo(SelectionAnchor other) {
    final o = other is _ItemAnchor ? other : throw ArgumentError.value(other);
    return item != o.item ? item.compareTo(o.item) : offset.compareTo(o.offset);
  }

  @override
  bool operator ==(Object other) =>
      other is _ItemAnchor && other.item == item && other.offset == offset;

  @override
  int get hashCode => Object.hash(item, offset);

  @override
  String toString() => 'ItemAnchor($item, $offset)';
}

// one item's text, laid out as it is drawn
final class _Item {
  _Item(this.text);

  final String text;
  TextPainter? painter;
  TextOrder? order;
}

// for a surface asked before it has an owner
final _fallbackSegmenter = TextSegmenter();

/// What a [SelectableListItems] lays out and paints: its child, as large as
/// it, and the [SelectableSurface] the area selects the items in. It is the
/// whole list, not an item: what it costs is what the items asked about
/// cost, the pointer's, a copy's and the drawn ones, never the items all.
final class RenderSelectableList extends RenderObject
    with RenderObjectWithChildMixin, SelectableSurface {
  /// The surface of the widget.
  RenderSelectableList(this._widget);

  SelectableListItems _widget;

  // the items asked for since a widget changed, by screen position: those
  // the pointer, a copy or a paint came to
  final _items = <int, _Item>{};

  SurfaceSelection? _selection;
  var _pen = const Pen();

  /// Takes the new [widget]: the builder may give other text.
  void update(SelectableListItems widget) {
    _widget = widget;
    _items.clear();
    markNeedsPaint();
  }

  int get _count => _widget.itemCount;

  /// The item of the screen's position [k] (0 the top).
  int _indexOf(int k) => _widget.reverse ? _count - 1 - k : k;

  _Item _item(int k) {
    final kept = _items[k];
    if (kept != null) {
      return kept;
    }
    if (_items.length >= 512) {
      _items.clear();
    }
    return _items[k] = _Item(_widget.itemText(_indexOf(k)));
  }

  /// The text of the item at the position [k], laid out as it is drawn: a
  /// row to each line, unwrapped, in the owner's text order.
  TextPainter _painterOf(int k) {
    final item = _item(k);
    final order = owner?.textOrder ?? TextOrder.logical;
    var painter = item.painter;
    if (painter == null || item.order != order) {
      var lines = 1;
      for (var i = 0; i < item.text.length; i++) {
        if (item.text.codeUnitAt(i) == 0x0A) {
          lines++;
        }
      }
      painter = item.painter =
          TextPainter([(item.text, const Pen())], wrap: TextWrap.none)..layout(
            BoxConstraints(maxWidth: 1 << 20, maxHeight: lines),
            segmenter: owner?.segmenter ?? _fallbackSegmenter,
            order: order,
          );
      item.order = order;
    }
    return painter;
  }

  @override
  bool get hasSelectableContent => _count > 0;

  @override
  SelectionAnchor? get firstSelectionAnchor =>
      _count > 0 ? const _ItemAnchor(0, 0) : null;

  @override
  SelectionAnchor? get lastSelectionAnchor => _count > 0
      ? _ItemAnchor(_count - 1, _item(_count - 1).text.length)
      : null;

  @override
  SelectionAnchor anchorAtOffset(int offset) {
    var left = offset;
    for (var k = 0; k < _count; k++) {
      final length = _item(k).text.length;
      if (left <= length) {
        return _ItemAnchor(k, max(left, 0));
      }
      left -= length + 1;
    }
    return lastSelectionAnchor ?? const _ItemAnchor(0, 0);
  }

  @override
  int offsetOfAnchor(SelectionAnchor anchor) {
    final at = anchor as _ItemAnchor;
    var offset = at.offset;
    for (var k = 0; k < min(at.item, _count); k++) {
      offset += _item(k).text.length + 1;
    }
    return offset;
  }

  @override
  bool scrollSelectionBy(int rows, int columns) {
    final p = _widget.position;
    if (!p.hasExtents || rows == 0) {
      return false;
    }
    final from = p.pixels;
    p.jumpTo(_widget.reverse ? from - rows : from + rows);
    return p.pixels != from;
  }

  /// The area tells what is selected: only the paint changes, over what
  /// the items drew.
  @override
  void applySelection(SurfaceSelection? selection, Pen pen) {
    if (selection == _selection && pen == _pen) {
      return;
    }
    _selection = selection;
    _pen = pen;
    markNeedsPaint();
  }

  @override
  void writeSelectedText(
    SurfaceSelection selection,
    StringSink out, {
    required bool trimTrailingBlanks,
    int? maxBytes,
  }) {
    final from = selection.start as _ItemAnchor;
    final to = selection.end as _ItemAnchor;
    final sink = CountingSink(out);
    final last = min(to.item, _count - 1);
    for (var k = max(from.item, 0); k <= last; k++) {
      if (k > from.item) {
        sink.write('\n');
      }
      final remaining = maxBytes == null ? null : maxBytes - sink.bytes;
      if (remaining != null && remaining <= 0) {
        return;
      }
      final text = _item(k).text;
      final hi = k == to.item ? min(to.offset, text.length) : text.length;
      final lo = k == from.item ? min(from.offset, hi) : 0;
      writeSelectedTextRange(
        text,
        lo,
        hi,
        sink,
        trim: trimTrailingBlanks,
        maxBytes: remaining,
      );
    }
  }

  RenderList? _list() {
    RenderList? found;
    void visit(RenderObject o) {
      if (found != null) {
        return;
      }
      if (o is RenderList) {
        found = o;
        return;
      }
      o.visitChildren(visit);
    }

    visitChildren(visit);
    return found;
  }

  /// Where [list] is, from this object's top left.
  (int, int) _offsetOf(RenderObject list) {
    var left = 0;
    var top = 0;
    for (
      RenderObject? p = list;
      p != null && !identical(p, this);
      p = p.parent
    ) {
      left += p.parentData.dx;
      top += p.parentData.dy;
    }
    return (left, top);
  }

  @override
  SelectionAnchor anchorOf(SurfaceHitBuffer hit, int offset) =>
      _ItemAnchor(hit.index, offset);

  @override
  bool hitTestSelection(
    int x,
    int y,
    SurfaceHitBuffer into, {
    SelectionGranularity granularity = SelectionGranularity.grapheme,
    int? paneLock,
    WordRange? words,
  }) {
    final n = _count;
    final list = _list();
    if (list == null || n == 0) {
      return false;
    }
    final (left, top) = _offsetOf(list);
    final row = y - top;
    final separated = _widget.separated;
    RenderObject? hit;
    RenderObject? first;
    RenderObject? last;
    list.visitChildren((c) {
      final at = c.parentData as ListParentData;
      if (first == null || at.dy < (first!.parentData as ListParentData).dy) {
        first = c;
      }
      if (last == null || at.dy > (last!.parentData as ListParentData).dy) {
        last = c;
      }
      if (row >= at.dy && row < at.dy + c.height) {
        hit = c;
      }
    });
    if (first == null || last == null) {
      return false;
    }
    // the position on the screen of the item a child is, or the item
    // before a separator
    int positionOf(RenderObject c) {
      final index = (c.parentData as ListParentData).index;
      return separated ? index ~/ 2 : index;
    }

    bool isSeparator(RenderObject c) =>
        separated && (c.parentData as ListParentData).index.isOdd;

    bool at(int k, int start, [int? end]) {
      into.set(start, end ?? start, index: k);
      return true;
    }

    // where item k ends: the start of the next, or its own end
    bool after(int k) => k + 1 < n ? at(k + 1, 0) : at(k, _item(k).text.length);

    final item = hit;
    if (item == null) {
      final above = row < (first!.parentData as ListParentData).dy;
      if (above) {
        final k = positionOf(first!);
        return isSeparator(first!) ? after(k) : at(k, 0);
      }
      return after(positionOf(last!));
    }
    final k = positionOf(item);
    if (isSeparator(item)) {
      return after(k);
    }
    final data = item.parentData as ListParentData;
    final text = _item(k).text;
    final painter = _painterOf(k);
    final lx = x - left - data.dx;
    final ly = row - data.dy;
    if (granularity == SelectionGranularity.line) {
      painter.locateText(-1, ly);
      selectionLineAt(text, min(painter.locatedStart, text.length), into);
      return at(k, into.from, into.to);
    }
    painter.locateText(lx, ly);
    final s = painter.locatedStart;
    if (s >= text.length) {
      return after(k);
    }
    into.set(s, min(painter.locatedEnd, text.length), index: k);
    if (granularity == SelectionGranularity.word &&
        words != null &&
        s < into.to) {
      words(text, into);
    }
    return true;
  }

  @override
  void performLayout(BoxConstraints c) {
    final child = this.child;
    if (child == null) {
      width = c.minWidth;
      height = c.minHeight;
      return;
    }
    child.layout(c, parentUsesSize: true);
    child.parentData
      ..dx = 0
      ..dy = 0;
    width = child.width;
    height = child.height;
  }

  @override
  void paint(PaintContext ctx) {
    final child = this.child;
    if (child == null) {
      return;
    }
    paintChild(ctx, child);
    _paintSelection(ctx);
  }

  // what is selected is drawn again over the cells a repaint boundary
  // inside the list repainted on its own
  @override
  bool paintsOver(RenderObject child, int x, int y, int w, int h) =>
      _selection != null;

  @override
  void paintOver(
    PaintContext ctx,
    RenderObject child,
    int x,
    int y,
    int w,
    int h,
  ) => _paintSelection(ctx);

  /// Draws the selection over the cells the items painted.
  void _paintSelection(PaintContext ctx) {
    final selection = _selection;
    final list = _list();
    if (selection == null || list == null) {
      return;
    }
    final from = selection.start as _ItemAnchor;
    final to = selection.end as _ItemAnchor;
    final (left, top) = _offsetOf(list);
    final separated = _widget.separated;
    final canvas = ctx.canvas
      ..save()
      ..clipRect(left, top, list.width, list.height);
    final pen = canvas.styles.pen(_pen);
    list.visitChildren((c) {
      final data = c.parentData as ListParentData;
      if (separated && data.index.isOdd) {
        return;
      }
      final k = separated ? data.index ~/ 2 : data.index;
      if (k < from.item || k > to.item) {
        return;
      }
      final text = _item(k).text;
      final s = k == from.item ? from.offset : 0;
      final e = k == to.item ? min(to.offset, text.length) : text.length;
      if (s >= e) {
        return;
      }
      final painter = _painterOf(k);
      final visual = owner?.textOrder == TextOrder.visual;
      final segmenter = owner?.segmenter ?? _fallbackSegmenter;
      final scan = ClusterScan();
      for (var r = 0; r < min(painter.lineCount, c.height); r++) {
        final (ls, le) = painter.lineTextRange(r);
        final a = max(s, ls);
        final b = min(e, le);
        if (a >= b) {
          continue;
        }
        final x = left + data.dx;
        final y = top + data.dy + r;
        if (!visual) {
          if (painter.columnsOf(a, b, r) case (final c0, final c1)?) {
            canvas.composeStyleRange(x + c0, y, c1 - c0, pen);
          }
          continue;
        }
        // a row that reads both ways has a range drawn in pieces: each
        // cluster has its own cells
        for (var i = a; i < b; i = scan.end) {
          segmenter.scan(text, i, scan);
          if (painter.columnsOf(i, min(scan.end, b), r)
              case (
                    final c0,
                    final c1,
                  )?) {
            canvas.composeStyleRange(x + c0, y, c1 - c0, pen);
          }
        }
      }
    });
    canvas.restore();
  }
}
