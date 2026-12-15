import 'package:twk_core/twk_core.dart';

import '../document/document.dart';

/// What one pane of an item keeps in the pool: its painter, and what the
/// view worked out about the text it was last given.
final class PaneSlot {
  /// An empty slot.
  PaneSlot();

  /// The painter of the pane's text, which the viewport lays out and
  /// paints.
  final painter = TextPainter(const [], wrap: TextWrap.none);

  /// The pane the painter was last given, to give it again only when it
  /// differs.
  DocPane? pane;

  /// The text the painter holds, when it is a window of a very long line:
  /// `[windowStart, windowEnd)` of the pane's text, which begins at column
  /// [windowCol]. Null for a pane the painter holds whole.
  var windowed = false;

  /// See [windowed].
  var windowStart = 0;

  /// See [windowed].
  var windowEnd = 0;

  /// See [windowed].
  var windowCol = 0;

  /// The columns the window of a windowed pane covers (more than it is
  /// shown in, so that a step of the scroll keeps the window).
  var windowCols = 0;

  /// The columns of a very long line, worked out once: -1 until then.
  var fullCols = -1;

  /// The style the item highlight was made from, and its overlays over
  /// [highlightLength] code units: kept while the style is the same.
  Object? highlightSource;

  /// See [highlightSource].
  List<TextStyleOverlay>? highlightOverlays;

  /// See [highlightSource].
  var highlightLength = -1;

  /// The width the painter was laid out for, and with which wrap and
  /// segmenter; so that a layout is redone only for another.
  var laidWidth = -1;

  /// See [laidWidth].
  Object? laidSegmenter;

  /// See [laidWidth].
  TextOrder? laidOrder;

  /// The columns the pane's text takes as laid out (the window's, for a
  /// windowed pane: [fullCols] has the whole).
  int get cols => windowed ? fullCols : painter.width;

  /// Forgets what the slot knows of its text: the next use gives it
  /// again.
  void reset() {
    pane = null;
    windowed = false;
    fullCols = -1;
    laidWidth = -1;
    highlightSource = null;
    highlightOverlays = null;
  }
}

/// What the pool keeps for one item of the document: a slot per pane.
final class PooledItem {
  PooledItem._(this.key);

  /// The item's key.
  final DocItemKey key;

  /// The slots, one per pane in the item's order.
  final List<PaneSlot> slots = [];

  /// The item the slots were last given from; an item the document builds
  /// again (the same object, for most) is given to the painters only
  /// when it is another.
  DocItem? item;

  var _epoch = -1;

  // who took it last (a viewport sharing the pool): only that owner's frame
  // drops it
  Object? _owner;

  // when it was taken last: the pool's count of takes
  var _stamp = 0;
}

/// A pool of [TextPainter]s for the panes of the items in view, by the key
/// of the item: the viewport takes one for each pane it lays out or paints
/// and no `Widget` or `Element` is made for text.
///
/// The pool holds at least [capacity] painters, past the frame's least
/// recently used ones, which a [trim] after each frame drops: the painters
/// of the items the frame used are never dropped, so a window with more
/// panes than [capacity] takes them all and gives them back when it
/// shrinks. The count is bounded by the panes in view and around, whatever
/// the length of the document.
final class PainterPool {
  /// A pool that keeps [capacity] painters of the frames before, 64 by
  /// default.
  PainterPool({this.capacity = 64})
    : assert(capacity > 0, 'a pool keeps a painter');

  /// The painters kept past the frame's own.
  final int capacity;

  final _items = <DocItemKey, PooledItem>{};

  // slots of dropped items, painters and their buffers kept for the next
  // item: a painter made for a long line makes its glyph tables (6 bytes a
  // code unit) again each time, where one that was used before holds them
  final _spare = <PaneSlot>[];

  /// The most slots of dropped items kept to be given again.
  static const spareLimit = 16;
  var _epoch = 0;
  var _count = 0;

  // the owner of the frame begun last: what it takes is its own, and its
  // trim drops nothing another owner took
  Object? _owner;

  // the takes made, to tell which of two items was taken last, and the
  // painters the frame's items hold: the map is not kept in the order of use
  // (taking would remove and enter a key, which makes it grow its tables),
  // and trim looks for what to drop only where something is left over
  var _takes = 0;
  var _frameCount = 0;

  /// How many painters it holds.
  int get size => _count;

  /// How many items it holds painters of.
  int get itemCount => _items.length;

  /// The most painters it held at once since [resetPeak].
  int get peak => _peak;
  var _peak = 0;

  /// Sets [peak] to the painters held now.
  void resetPeak() => _peak = _count;

  /// Starts a frame: what is [take]n from now is the frame's.
  ///
  /// With a pool shared by viewports, each begins its frames as its
  /// [owner]: its [trim] drops only what it took itself and did not take
  /// in the frame, never what another owner holds.
  void beginFrame([Object? owner]) {
    _owner = owner;
    _epoch++;
    _frameCount = 0;
  }

  /// The pooled painters of the item [key] with [panes] panes, the most
  /// recently used now; made when it has none. They are [owner]'s, the
  /// owner of the frame begun last where none is given.
  PooledItem take(DocItemKey key, int panes, {Object? owner}) {
    var item = _items[key];
    if (item == null) {
      item = PooledItem._(key);
      _items[key] = item;
    } else if (item._epoch == _epoch) {
      _frameCount -= item.slots.length;
    }
    item
      .._epoch = _epoch
      .._owner = owner ?? _owner
      .._stamp = ++_takes;
    while (item.slots.length < panes) {
      item.slots.add(_spare.isEmpty ? PaneSlot() : _spare.removeLast());
      _count++;
    }
    while (item.slots.length > panes) {
      _release(item.slots.removeLast());
      _count--;
    }
    _frameCount += panes;
    if (_count > _peak) {
      _peak = _count;
    }
    return item;
  }

  /// What the pool holds of the item [key], without taking it (it stays
  /// as recently used as it was); null when it holds none.
  PooledItem? peek(DocItemKey key) => _items[key];

  /// Whether the pool holds the item [key].
  bool contains(DocItemKey key) => _items.containsKey(key);

  /// Drops the item [key]'s painters.
  void evict(DocItemKey key) {
    final item = _items.remove(key);
    if (item != null) {
      _count -= item.slots.length;
      if (item._epoch == _epoch) {
        _frameCount -= item.slots.length;
      }
      item.slots.forEach(_release);
    }
  }

  /// Drops everything it holds.
  void clear() {
    for (final item in _items.values) {
      item.slots.forEach(_release);
    }
    _items.clear();
    _count = 0;
    _frameCount = 0;
  }

  /// Lets go of what [owner] took: it is dropped by any owner's next
  /// [trim], as an owner that is gone holds nothing.
  void release(Object owner) {
    for (final item in _items.values) {
      if (identical(item._owner, owner)) {
        item._owner = null;
      }
    }
  }

  /// Ends a frame: drops the least recently used painters of items the
  /// frame did not use until it is down to [capacity], or to the frame's.
  /// Only the items of the frame's owner (and of none) are dropped.
  void trim() {
    if (_count <= capacity || _count == _frameCount) {
      return;
    }
    // the items of the frames before, the least recently taken first
    final unused = <PooledItem>[
      for (final item in _items.values)
        if (item._epoch != _epoch &&
            (item._owner == null || identical(item._owner, _owner)))
          item,
    ]..sort((a, b) => a._stamp - b._stamp);
    for (final item in unused) {
      if (_count <= capacity) {
        break;
      }
      _count -= item.slots.length;
      _items.remove(item.key);
      item.slots.forEach(_release);
    }
  }

  /// Keeps [slot] to be given again, emptied: its painter holds no text.
  void _release(PaneSlot slot) {
    if (_spare.length >= spareLimit) {
      return;
    }
    slot.reset();
    slot.painter.spans = const [];
    _spare.add(slot);
  }
}
