/// Where the glyph atlas keeps what it holds: a grid of cell-sized slots and
/// the map from a glyph's key to its slot, with no allocation per lookup.
library;

import 'dart:typed_data';

/// A grid of [columns] by [rows] slots, each a cell, handed out in order, and
/// the slot of each key given.
///
/// A glyph two cells wide takes two slots side by side (never across the end
/// of a row). The layout knows nothing of pixels or textures: the adapter
/// that holds the picture draws a slot where the layout gives it and clears
/// nothing when the layout is [clear]ed, as a slot is drawn over whole before
/// it is used again.
final class AtlasLayout {
  /// A layout of [columns] by [rows] slots.
  AtlasLayout(this.columns, this.rows) {
    if (columns < 2 || rows < 1) {
      throw ArgumentError('an atlas needs two columns and a row');
    }
  }

  /// Slots across.
  final int columns;

  /// Slots down.
  final int rows;

  var _keys = Int64List(256)..fillRange(0, 256, _empty);
  var _slots = Int32List(256);
  var _count = 0;
  var _next = 0;

  static const _empty = -1;

  /// How many slots there are.
  int get capacity => columns * rows;

  /// How many slots are taken (a wide glyph's two count as two).
  int get used => _next;

  /// How many keys are held.
  int get length => _count;

  /// The slot of [key], -1 where it has none.
  int find(int key) {
    final mask = _keys.length - 1;
    var i = _hash(key) & mask;
    while (true) {
      final k = _keys[i];
      if (k == key) {
        return _slots[i];
      }
      if (k == _empty) {
        return -1;
      }
      i = (i + 1) & mask;
    }
  }

  /// Gives [key] [cells] (1 or 2) slots in a row and returns the first, -1
  /// where the atlas is full. [key] must not be negative nor held already.
  int add(int key, int cells) {
    assert(
      key >= 0 && cells >= 1 && cells <= 2,
      'a key is not negative, a glyph is one or two cells',
    );
    if (cells == 2 && _next % columns == columns - 1) {
      _next++; // the last slot of a row cannot hold a pair
    }
    if (_next + cells > capacity) {
      return -1;
    }
    if ((_count + 1) * 2 > _keys.length) {
      _grow();
    }
    final slot = _next;
    _next += cells;
    _put(key, slot);
    _count++;
    return slot;
  }

  /// The column of [slot] in the grid.
  int columnOf(int slot) => slot % columns;

  /// The row of [slot] in the grid.
  int rowOf(int slot) => slot ~/ columns;

  /// Forgets every key; the slots are given out again from the first.
  void clear() {
    _keys.fillRange(0, _keys.length, _empty);
    _count = 0;
    _next = 0;
  }

  void _put(int key, int slot) {
    final mask = _keys.length - 1;
    var i = _hash(key) & mask;
    while (_keys[i] != _empty) {
      i = (i + 1) & mask;
    }
    _keys[i] = key;
    _slots[i] = slot;
  }

  void _grow() {
    final keys = _keys;
    final slots = _slots;
    final n = keys.length * 2;
    _keys = Int64List(n)..fillRange(0, n, _empty);
    _slots = Int32List(n);
    for (var i = 0; i < keys.length; i++) {
      if (keys[i] != _empty) {
        _put(keys[i], slots[i]);
      }
    }
  }

  static int _hash(int key) {
    var h = key * 0x9E3779B1;
    h ^= h >>> 15;
    return h & 0x7FFFFFFF;
  }
}

/// The side in pixels of a square atlas of [cellWidth] by [cellHeight] slots
/// that holds every glyph of a screen of [cells] cells at once, even each
/// different: 2048, doubled while that is too few slots, at most [maxSide]
/// (the largest texture the context makes; under 2048 that is the side).
///
/// A frame that holds more glyphs than the atlas has slots can't be drawn
/// whole however often the atlas is emptied; this is the size at which that
/// does not happen but on the largest textures.
int atlasSideFor(int cellWidth, int cellHeight, int cells, int maxSide) {
  // the decorations' shapes (at most 32 keys) and the slot a wide glyph
  // leaves at the end of a row
  const decorations = 32;
  var side = maxSide < 2048 ? maxSide : 2048;
  while (side * 2 <= maxSide) {
    final rows = side ~/ cellHeight;
    if ((side ~/ cellWidth) * rows >= cells + decorations + rows) {
      break;
    }
    side *= 2;
  }
  return side;
}
