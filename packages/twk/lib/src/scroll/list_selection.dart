/// What a [ListView] with `itemText` gives a `SelectionArea` to select
/// in: [ItemText], the text of an item, and [ItemSelection], the part of
/// it that is selected, for the item to draw.
///
/// @docImport 'list_view.dart';
library;

import 'dart:math' show max, min;

import 'package:twk_core/twk_core.dart'
    show
        BoxConstraints,
        ClusterScan,
        Color,
        ListParentData,
        PaintContext,
        Pen,
        RenderList,
        RenderObject,
        RenderObjectWithChildMixin,
        TextSegmenter;

import '../framework/framework.dart';
import '../gestures/selectable_surface.dart';
import '../gestures/selection.dart' show ExcludeSelection;
import '../layout/one_child.dart';
import '../style/style.dart';
import 'scrollable.dart';

/// The text of item [index] of a [ListView], for a selection.
typedef ItemTextBuilder = ItemText Function(int index);

/// The text a [ListView]'s item is selected and copied as: one line, in
/// one or more runs, each at a column of the item.
///
/// A run is the text of what the item shows at a column: the cell at or
/// right of its column and left of the next run's selects the cluster
/// there, at either cell of a wide one. What is shown but is not text (a
/// line number, a sign, a border) is in no run: its cells select nothing.
/// The text is what is drawn, a tab as the blanks it is drawn as. The
/// runs of one item are copied joined by a tab.
final class ItemText {
  /// One run, [text], at [column] of the item (inside the list's padding).
  ItemText(String text, {int column = 0})
    : assert(!text.contains('\n'), 'one line: no line break in the text'),
      runs = [(column, text)];

  /// The runs of an item that has more than one text on its line (the two
  /// sides of a side by side diff): each a column and the text from
  /// there, in the order of the columns.
  ItemText.runs(this.runs)
    : assert(runs.isNotEmpty, 'a run or more'),
      assert(
        runs.every((r) => !r.$2.contains('\n')),
        'runs of one line: no line break in a run',
      );

  /// The runs: the column of each and its text.
  final List<(int column, String text)> runs;

  /// The runs joined, as they are copied.
  late final String text = runs.map((r) => r.$2).join('\t');
}

/// The part of an item's [ItemText] that is selected, as the item's
/// builder gets it from [ListView.selectionOf] to draw it: the offsets
/// ([start], [end], UTF-16 code units, start before end) in the text of the
/// item, and the [style] the area selects in.
final class ItemSelection {
  const ItemSelection._(this.start, this.end, this.style, this._runs);

  /// Where the selection starts in the item's text, as [ItemText.text]
  /// has it.
  final int start;

  /// Where the selection ends in the item's text, past its last code unit.
  final int end;

  /// What the area merges onto the style of the text it selects.
  final Style style;

  // where each run starts in the item's text, and its length
  final List<(int, int)> _runs;

  /// The part of run [run] that is selected, as offsets in the run's own
  /// text; null when none of it is.
  (int, int)? rangeOf([int run = 0]) {
    final (from, length) = _runs[run];
    final s = max(start, from);
    final e = min(end, from + length);
    return s < e ? (s - from, e - from) : null;
  }

  /// [text], the text of run [run], as the spans to draw it: the selected
  /// part in [style] and the rest as it is, for `Text.rich`.
  List<Span> spans(String text, {int run = 0}) => mark([Span(text)], run: run);

  /// [spans], which together are the text of run [run], with the part of
  /// it that is selected in [style] merged onto theirs: a span cut where
  /// the selection starts or ends. Spans of a text and a style: a gradient
  /// or a tap of one is dropped where it is cut.
  List<Span> mark(List<Span> spans, {int run = 0}) {
    final range = rangeOf(run);
    if (range == null) {
      return spans;
    }
    final (s, e) = range;
    final out = <Span>[];
    var at = 0;
    for (final span in spans) {
      final text = span.text;
      final from = at;
      at += text.length;
      if (at <= s || from >= e || text.isEmpty) {
        out.add(span);
        continue;
      }
      final a = max(s, from) - from;
      final b = min(e, at) - from;
      if (a > 0) {
        out.add(Span(text.substring(0, a), span.style));
      }
      out.add(Span(text.substring(a, b), span.style.merge(style)));
      if (b < text.length) {
        out.add(Span(text.substring(b), span.style));
      }
    }
    return out;
  }

  @override
  bool operator ==(Object other) =>
      other is ItemSelection &&
      other.start == start &&
      other.end == end &&
      other.style == style &&
      _sameRuns(other._runs);

  bool _sameRuns(List<(int, int)> other) {
    if (other.length != _runs.length) {
      return false;
    }
    for (var i = 0; i < other.length; i++) {
      if (other[i] != _runs[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(start, end, style, Object.hashAll(_runs));
}

/// The place of an offset into the text of one item of a [ListView]: the
/// item's position on the screen (0 the top) and the offset into its
/// [ItemText.text], in UTF-16 code units.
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

/// A [StringSink] that counts the bytes of UTF-8 the text written to [out]
/// takes, for a copy that stops at a limit.
final class CountingSink implements StringSink {
  /// Counts what is written to [out].
  CountingSink(this.out);

  /// Where it all goes.
  final StringSink out;

  /// The bytes of UTF-8 written so far (a lone surrogate counted as the
  /// two it is half of).
  var bytes = 0;

  @override
  void write(Object? object) {
    final s = object.toString();
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      bytes += c < 0x80
          ? 1
          : c < 0x800
          ? 2
          : (c >= 0xD800 && c < 0xE000)
          ? 2
          : 3;
    }
    out.write(s);
  }

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) {
    var first = true;
    for (final o in objects) {
      if (!first) {
        write(separator);
      }
      first = false;
      write(o);
    }
  }

  @override
  void writeCharCode(int charCode) => write(String.fromCharCode(charCode));

  @override
  void writeln([Object? object = '']) {
    write(object);
    write('\n');
  }
}

/// The [Style] that draws what the [Pen] [pen] does, for a style the area
/// gives as a pen and an item merges onto its own.
Style styleOfSelectionPen(Pen pen) => Style(
  fg: pen.fg,
  bg: pen.bg,
  fgAlpha: pen.fgAlpha,
  bgAlpha: pen.bgAlpha,
  attrs: pen.attrs,
  underlineColor: pen.underlineColor == Color.defaultColor
      ? null
      : pen.underlineColor,
  link: pen.link,
);

/// Puts the selectable text of a [ListView] around [child], the list: a
/// [SelectableSurface] for all the items, those not built too, over a child
/// in which the items are [ExcludeSelection]s.
///
/// The surface has the places of the items' texts, an item and an offset
/// into its text, and asks [itemText] for the items it needs: those the
/// pointer is over, those a copy covers, those the builders draw. The text
/// of the list is never made as a whole.
final class ListSelectionHost extends StatefulWidget {
  /// Selects in [itemCount] items whose text [itemText] gives, of a list
  /// [reverse] (item 0 at the bottom) or not, whose [separated] children
  /// are the items at the even indices, scrolled by [position].
  const ListSelectionHost({
    required this.itemCount,
    required this.itemText,
    required this.reverse,
    required this.separated,
    required this.position,
    required this.child,
    super.key,
  });

  /// How many items the list has.
  final int itemCount;

  /// The text of an item.
  final ItemTextBuilder itemText;

  /// Whether item 0 is at the bottom.
  final bool reverse;

  /// Whether a separator is between each two items.
  final bool separated;

  /// What scrolls the list.
  final ScrollPosition position;

  /// The list.
  final Widget child;

  /// The part of item [index] selected, as of the host above [context],
  /// which [context] then depends on; null for none, or no host.
  static ItemSelection? of(BuildContext context, int index) {
    final scope = context.dependOnInheritedWidgetOfExactType<_SelectionScope>();
    return scope?.state._selectedOf(index, scope.selection, scope.style);
  }

  @override
  State<ListSelectionHost> createState() => _ListSelectionHostState();
}

final class _ListSelectionHostState extends State<ListSelectionHost> {
  // the texts asked for since a widget changed, by screen position: those
  // of the items the pointer, a copy or a builder came to
  final _texts = <int, ItemText>{};

  SurfaceSelection? _selection;
  var _style = const Style();

  @override
  void didUpdateWidget(ListSelectionHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    // the builder may give other text: asked again
    _texts.clear();
  }

  /// The item of the screen's position [k] (0 the top).
  int _indexOf(int k) => widget.reverse ? widget.itemCount - 1 - k : k;

  /// The text of the item at the screen's position [k].
  ItemText _item(int k) {
    final kept = _texts[k];
    if (kept != null) {
      return kept;
    }
    if (_texts.length >= 512) {
      _texts.clear();
    }
    return _texts[k] = widget.itemText(_indexOf(k));
  }

  ItemSelection? _selectedOf(
    int index,
    SurfaceSelection? selection,
    Style style,
  ) {
    final n = widget.itemCount;
    if (selection == null || index < 0 || index >= n) {
      return null;
    }
    final k = widget.reverse ? n - 1 - index : index;
    final from = selection.start as _ItemAnchor;
    final to = selection.end as _ItemAnchor;
    if (k < from.item || k > to.item) {
      return null;
    }
    final item = _item(k);
    final length = item.text.length;
    final s = k == from.item ? from.offset : 0;
    final e = k == to.item ? min(to.offset, length) : length;
    if (s >= e) {
      return null;
    }
    var at = 0;
    final runs = <(int, int)>[];
    for (final (_, text) in item.runs) {
      runs.add((at, text.length));
      at += text.length + 1;
    }
    return ItemSelection._(s, e, style, runs);
  }

  void _select(SurfaceSelection? selection, Style style) {
    if (!mounted || (selection == _selection && style == _style)) {
      return;
    }
    setState(() {
      _selection = selection;
      _style = style;
    });
  }

  @override
  Widget build(BuildContext context) => _SelectionScope(
    state: this,
    selection: _selection,
    style: _style,
    child: _SelectableList(
      state: this,
      child: ExcludeSelection(child: widget.child),
    ),
  );
}

/// What the items of the list depend on: what of them is selected.
final class _SelectionScope extends InheritedWidget {
  const _SelectionScope({
    required this.state,
    required this.selection,
    required this.style,
    required super.child,
  });

  final _ListSelectionHostState state;
  final SurfaceSelection? selection;
  final Style style;

  @override
  bool updateShouldNotify(_SelectionScope oldWidget) =>
      selection != oldWidget.selection || style != oldWidget.style;
}

final class _SelectableList extends SingleChildRenderObjectWidget {
  const _SelectableList({required this.state, required Widget super.child});

  final _ListSelectionHostState state;

  @override
  SingleChildRenderObjectElement createElement() => OneChildElement(this);

  @override
  _RenderSelectableList createRenderObject(BuildContext context) =>
      _RenderSelectableList(state);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSelectableList renderObject,
  ) => renderObject.state = state;
}

/// What a [_SelectableList] lays out and paints: its child, as large as it,
/// and the [SelectableSurface] the area selects the items in. It is the
/// whole list, not an item: what it costs is what the items asked about
/// cost, the pointer's, a copy's and the builders' (the visible ones), never
/// the items all.
final class _RenderSelectableList extends RenderObject
    with RenderObjectWithChildMixin, SelectableSurface {
  _RenderSelectableList(this.state);

  _ListSelectionHostState state;

  int get _count => state.widget.itemCount;

  @override
  bool get hasSelectableContent => _count > 0;

  @override
  SelectionAnchor? get firstSelectionAnchor =>
      _count > 0 ? const _ItemAnchor(0, 0) : null;

  @override
  SelectionAnchor? get lastSelectionAnchor => _count > 0
      ? _ItemAnchor(_count - 1, state._item(_count - 1).text.length)
      : null;

  @override
  bool scrollSelectionBy(int rows, int columns) {
    final p = state.widget.position;
    if (!p.hasExtents || rows == 0) {
      return false;
    }
    final from = p.pixels;
    p.jumpTo(state.widget.reverse ? from - rows : from + rows);
    return p.pixels != from;
  }

  /// The area tells what is selected: the host has the items that ask
  /// ([ListSelectionHost.of]) built again, nothing else changes.
  @override
  void applySelection(SurfaceSelection? selection, Pen pen) {
    state._select(selection, styleOfSelectionPen(pen));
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
      final text = state._item(k).text;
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

  @override
  SurfaceHit? hitTestSelection(
    int x,
    int y, {
    SelectionGranularity granularity = SelectionGranularity.grapheme,
    int? paneLock,
    WordRange? words,
  }) {
    final n = _count;
    final list = _list();
    if (list == null || n == 0) {
      return null;
    }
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
    final row = y - top;
    final separated = state.widget.separated;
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
      return null;
    }
    // the position on the screen of the item a child is, or the item
    // before a separator
    int positionOf(RenderObject c) {
      final index = (c.parentData as ListParentData).index;
      return separated ? index ~/ 2 : index;
    }

    bool isSeparator(RenderObject c) =>
        separated && (c.parentData as ListParentData).index.isOdd;

    SurfaceHit at(_ItemAnchor start, [_ItemAnchor? end]) =>
        (start: start, end: end ?? start, paneId: null);

    // where item k ends: the start of the next, or its own end
    SurfaceHit after(int k) => k + 1 < n
        ? at(_ItemAnchor(k + 1, 0))
        : at(_ItemAnchor(k, state._item(k).text.length));

    final item = hit;
    if (item == null) {
      final above = row < (first!.parentData as ListParentData).dy;
      if (above) {
        final k = positionOf(first!);
        return isSeparator(first!) ? after(k) : at(_ItemAnchor(k, 0));
      }
      return after(positionOf(last!));
    }
    final k = positionOf(item);
    if (isSeparator(item)) {
      return after(k);
    }
    final data = item.parentData as ListParentData;
    final text = state._item(k);
    if (granularity == SelectionGranularity.line) {
      return at(_ItemAnchor(k, 0), _ItemAnchor(k, text.text.length));
    }
    // the rows of an item below its first are past its text, which is the
    // one line of the first
    if (row > data.dy) {
      return after(k);
    }
    final lx = x - left - data.dx;
    final segmenter = owner?.segmenter ?? _fallbackSegmenter;
    final scan = ClusterScan();
    final runs = text.runs;
    // where run r starts in the item's text
    var runStart = 0;
    for (var r = 0; r < runs.length; r++) {
      final (column, run) = runs[r];
      if (lx < column) {
        return at(_ItemAnchor(k, runStart));
      }
      // a run keeps to its pane: the cells from the next run's column on
      // are that run's, whatever this one's text is wide enough to reach
      final bound = r + 1 < runs.length ? runs[r + 1].$1 : null;
      if (bound == null || lx < bound) {
        var cell = column;
        int? pending;
        for (var i = 0; i < run.length; i = scan.end) {
          segmenter.scan(run, i, scan);
          final w = scan.width;
          if (w == 0) {
            pending ??= i;
            continue;
          }
          if (lx < cell + w) {
            var s = runStart + (pending ?? i);
            var e = runStart + scan.end;
            if (granularity == SelectionGranularity.word && words != null) {
              (s, e) = words(text.text, s, e);
            }
            return at(_ItemAnchor(k, s), _ItemAnchor(k, e));
          }
          cell += w;
          pending = null;
        }
      }
      runStart += run.length + 1;
    }
    return after(k);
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
    if (child case final child?) {
      paintChild(ctx, child);
    }
  }
}

// for a surface asked before it has an owner
final _fallbackSegmenter = TextSegmenter();
