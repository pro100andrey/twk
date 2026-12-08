import 'dart:typed_data';

/// Where a row of the document falls: the item and the row inside it.
typedef ItemRow = ({int item, int rowInItem});

/// Row offsets of a document's items, estimated until measured.
///
/// Every item has a height in rows: `estimateHeight(item, width)` until
/// [setMeasured] gives the real one. The heights live in chunks of at most
/// [chunkSize] items (one `Int32List` each) under a Fenwick tree over the
/// chunks' sums, so [rowOf] and [itemAtRow] cost O(log C + chunkSize) for C
/// chunks, [setMeasured] O(log C), and [splice] O(chunkSize + C) in the
/// chunks it touches plus the tree's rebuild; a [reset] or [setWidth] is
/// O(N). Unlike one average height for the whole document, a mixed document
/// (one-row headings, twenty-row paragraphs) keeps every offset exact for
/// what is measured and as close as the estimate for the rest.
///
/// Not exported: the viewport takes it. Edits come as plain ranges, so
/// whatever describes a change to the document adapts to [splice].
final class ItemHeightIndex {
  /// An index over [count] items at [width] columns.
  ItemHeightIndex({
    required int count,
    required this.estimateHeight,
    required int width,
    // A named parameter cannot initialize a private field.
    // ignore: prefer_initializing_formals
  }) : _width = width {
    reset(count);
  }

  /// The most items one chunk holds.
  static const chunkSize = 256;

  /// The estimate of an item's height in rows at a width, at least 1.
  final int Function(int item, int width) estimateHeight;

  var _count = 0;
  var _total = 0;
  final _chunks = <Int32List>[];
  // Each chunk's rows, parallel to the chunks.
  final _sums = <int>[];
  // _start[c] is the first item of chunk c; _start[C] is the item count.
  var _start = Int32List(1);
  // Fenwick tree over the chunks' sums, 1-based.
  var _tree = Int64List(1);

  int _width;

  /// The width the estimates are made for.
  int get width => _width;

  /// The number of items.
  int get count => _count;

  /// The rows of all items.
  int get totalRows => _total;

  /// The number of chunks, for tests and allocation bounds.
  int get chunkCount => _chunks.length;

  int _estimate(int item) {
    final h = estimateHeight(item, _width);
    return h < 1 ? 1 : h;
  }

  /// Forgets everything and estimates [count] items afresh.
  void reset(int count) {
    _chunks.clear();
    _sums.clear();
    _count = count;
    for (var from = 0; from < count; from += chunkSize) {
      final n = count - from < chunkSize ? count - from : chunkSize;
      final chunk = Int32List(n);
      for (var k = 0; k < n; k++) {
        chunk[k] = _estimate(from + k);
      }
      _chunks.add(chunk);
      _sums.add(_sumOf(chunk));
    }
    _rebuild();
  }

  /// Sets the width and estimates every item afresh, measured ones too.
  void setWidth(int width) {
    _width = width;
    reset(_count);
  }

  /// Replaces [oldCount] items from [fromIndex] with [newCount] estimated
  /// ones; the heights after the range keep their place and value.
  void splice(int fromIndex, int oldCount, int newCount) {
    assert(
      fromIndex >= 0 &&
          oldCount >= 0 &&
          newCount >= 0 &&
          fromIndex + oldCount <= _count,
      'splice($fromIndex, $oldCount, $newCount) outside $_count items',
    );
    if (oldCount == 0 && newCount == 0) {
      return;
    }
    final end = fromIndex + oldCount;
    // The chunks the range touches; a pure insert touches the one it lands
    // in, at the very end the last.
    final empty = _chunks.isEmpty;
    final first = empty
        ? 0
        : _chunkOf(fromIndex == _count ? _count - 1 : fromIndex);
    final last = empty ? -1 : (oldCount == 0 ? first : _chunkOf(end - 1));
    final headLen = empty ? 0 : fromIndex - _start[first];
    final tailLen = empty ? 0 : _start[last + 1] - end;
    final merged = Int32List(headLen + newCount + tailLen);
    if (headLen > 0) {
      merged.setRange(0, headLen, _chunks[first]);
    }
    for (var k = 0; k < newCount; k++) {
      merged[headLen + k] = _estimate(fromIndex + k);
    }
    if (tailLen > 0) {
      final src = _chunks[last];
      merged.setRange(
        headLen + newCount,
        merged.length,
        src,
        src.length - tailLen,
      );
    }
    final pieces = <Int32List>[];
    for (var at = 0; at < merged.length; at += chunkSize) {
      final to = at + chunkSize < merged.length
          ? at + chunkSize
          : merged.length;
      pieces.add(Int32List.sublistView(merged, at, to));
    }
    final sums = [for (final piece in pieces) _sumOf(piece)];
    if (empty) {
      _chunks.addAll(pieces);
      _sums.addAll(sums);
    } else {
      _chunks.replaceRange(first, last + 1, pieces);
      _sums.replaceRange(first, last + 1, sums);
    }
    _count += newCount - oldCount;
    _rebuild();
  }

  static int _sumOf(Int32List chunk) {
    var s = 0;
    for (final h in chunk) {
      s += h;
    }
    return s;
  }

  void _rebuild() {
    final c = _chunks.length;
    _start = Int32List(c + 1);
    _tree = Int64List(c + 1);
    var total = 0;
    for (var i = 0; i < c; i++) {
      _start[i + 1] = _start[i] + _chunks[i].length;
      final s = _sums[i];
      _tree[i + 1] += s;
      final up = (i + 1) + ((i + 1) & -(i + 1));
      if (up <= c) {
        _tree[up] += _tree[i + 1];
      }
      total += s;
    }
    _total = total;
  }

  // The chunk holding [item], by binary search over the chunk starts.
  int _chunkOf(int item) {
    var lo = 0;
    var hi = _chunks.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_start[mid] <= item) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  int _sumOfChunksBefore(int chunk) {
    var s = 0;
    for (var i = chunk; i > 0; i -= i & -i) {
      s += _tree[i];
    }
    return s;
  }

  /// The height of [item] in rows.
  int heightOf(int item) {
    RangeError.checkValidIndex(item, this, 'item', _count);
    final c = _chunkOf(item);
    return _chunks[c][item - _start[c]];
  }

  /// Gives [item] its measured height [rows] (at least 1).
  void setMeasured(int item, int rows) {
    RangeError.checkValidIndex(item, this, 'item', _count);
    final h = rows < 1 ? 1 : rows;
    final c = _chunkOf(item);
    final chunk = _chunks[c];
    final k = item - _start[c];
    final delta = h - chunk[k];
    if (delta == 0) {
      return;
    }
    chunk[k] = h;
    _sums[c] += delta;
    _total += delta;
    for (var i = c + 1; i < _tree.length; i += i & -i) {
      _tree[i] += delta;
    }
  }

  /// The row at which [item] starts; [count] is [totalRows].
  int rowOf(int item) {
    RangeError.checkValueInInterval(item, 0, _count, 'item');
    if (item == _count) {
      return _total;
    }
    final c = _chunkOf(item);
    var row = _sumOfChunksBefore(c);
    final chunk = _chunks[c];
    for (var k = 0, n = item - _start[c]; k < n; k++) {
      row += chunk[k];
    }
    return row;
  }

  /// The item holding [row] and the row inside it, by Fenwick descent; a
  /// row past the end is the last row of the last item, one before the first
  /// the first.
  ItemRow itemAtRow(int row) {
    if (_count == 0) {
      return (item: 0, rowInItem: 0);
    }
    if (row < 0) {
      return (item: 0, rowInItem: 0);
    }
    if (row >= _total) {
      final last = _count - 1;
      return (item: last, rowInItem: heightOf(last) - 1);
    }
    var pos = 0;
    var rest = row;
    var step = 1;
    while (step * 2 <= _chunks.length) {
      step *= 2;
    }
    for (; step > 0; step >>= 1) {
      final next = pos + step;
      if (next <= _chunks.length && _tree[next] <= rest) {
        pos = next;
        rest -= _tree[next];
      }
    }
    final chunk = _chunks[pos];
    var k = 0;
    while (rest >= chunk[k]) {
      rest -= chunk[k];
      k++;
    }
    return (item: _start[pos] + k, rowInItem: rest);
  }

  /// The row to put at the viewport's top so that [index]'s first row sits
  /// [alignment] (0 to 1) of [viewportHeight] below it: steps back from
  /// [index] by the items' real heights until `alignment * viewportHeight`
  /// rows are gathered, and answers the item and the rows of it to skip. At
  /// the document's start it stops at the first row.
  ItemRow jumpTarget(int index, double alignment, int viewportHeight) {
    RangeError.checkValueInInterval(index, 0, _count - 1, 'index');
    final want = (alignment.clamp(0.0, 1.0) * viewportHeight).round();
    var item = index;
    var gathered = 0;
    while (gathered < want && item > 0) {
      item--;
      gathered += heightOf(item);
    }
    if (gathered < want) {
      return (item: 0, rowInItem: 0);
    }
    return (item: item, rowInItem: gathered - want);
  }
}
