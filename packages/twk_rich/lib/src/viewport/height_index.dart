import 'dart:typed_data';

/// A run of items: their heights in [data], or, while [data] is null, every
/// one [height], so that a run of a hundred thousand estimated items costs
/// no more than its length in objects of 256.
final class _Chunk {
  _Chunk.uniform(this.length, this.height) : data = null;

  _Chunk.of(Int32List this.data) : length = data.length, height = 0;

  final int length;
  final int height;
  Int32List? data;

  int get sum {
    final d = data;
    if (d == null) {
      return length * height;
    }
    var s = 0;
    for (final h in d) {
      s += h;
    }
    return s;
  }

  int at(int k) => data?[k] ?? height;

  /// Copies the items `from` to `to` into [dest] at [at].
  void copyTo(Int32List dest, int at, int from, int to) {
    final d = data;
    if (d == null) {
      dest.fillRange(at, at + to - from, height);
    } else {
      dest.setRange(at, at + to - from, d, from);
    }
  }

  _Chunk slice(int from, int to) {
    final d = data;
    return d == null
        ? _Chunk.uniform(to - from, height)
        : _Chunk.of(Int32List.sublistView(d, from, to));
  }

  Int32List materialize() =>
      data ??= Int32List(length)..fillRange(0, length, height);
}

/// Where a row of the document falls: the item and the row inside it.
typedef ItemRow = ({int item, int rowInItem});

/// Row offsets of a document's items, estimated until measured.
///
/// Every item has a height in rows: `estimateHeight(item, width)` until
/// [setMeasured] gives the real one. The heights live in chunks of at most
/// [chunkSize] items (one `Int32List` each) under a Fenwick tree over the
/// chunks' sums, so [rowOf] and [itemAtRow] cost O(log C + chunkSize) for C
/// chunks, [setMeasured] O(log C), and [splice] O(chunkSize) in the chunks
/// it touches plus O(log C) per chunk whose sum changed when it leaves the
/// number of chunks as it was (an item replaced by one, an item added to a
/// chunk with room), no array of the index's allocated but the chunk's own;
/// one that adds or removes chunks also rebuilds the tree, O(C), in arrays
/// grown by doubling; a [reset] or [setWidth] is
/// O(N). Unlike one average height for the whole document, a mixed document
/// (one-row headings, twenty-row paragraphs) keeps every offset exact for
/// what is measured and as close as the estimate for the rest.
///
/// Where the document says that a run of items all estimate to the same
/// height ([estimateRun]), the chunks of the run hold that height and no
/// array until one of its items is measured: expanding a hundred thousand
/// rows is then a few hundred small objects, not 400 KB of heights.
///
/// Not exported: the viewport takes it. Edits come as plain ranges, so
/// whatever describes a change to the document adapts to [splice].
final class ItemHeightIndex {
  /// An index over [count] items at [width] columns.
  ItemHeightIndex({
    required int count,
    required this.estimateHeight,
    required int width,
    this.estimateRun,
    // A named parameter cannot initialize a private field.
    // ignore: prefer_initializing_formals
  }) : _width = width {
    reset(count);
  }

  /// The most items one chunk holds.
  static const chunkSize = 256;

  /// The estimate of an item's height in rows at a width, at least 1.
  final int Function(int item, int width) estimateHeight;

  /// The one height (at least 1) that the `count` items from `from` all
  /// estimate to at a width, or null where they do not, or it is not known.
  final int? Function(int from, int count, int width)? estimateRun;

  var _count = 0;
  var _total = 0;
  final _chunks = <_Chunk>[];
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

  /// The chunks the tree was rebuilt over so far, for tests and allocation
  /// bounds: a [splice] that keeps the number of chunks adds none.
  int get rebuiltChunks => _rebuiltChunks;
  var _rebuiltChunks = 0;

  /// How many chunks hold an array of heights rather than one height for
  /// the run, for tests and allocation bounds.
  int get materializedChunks {
    var n = 0;
    for (final c in _chunks) {
      if (c.data != null) {
        n++;
      }
    }
    return n;
  }

  int _estimate(int item) {
    final h = estimateHeight(item, _width);
    return h < 1 ? 1 : h;
  }

  /// Forgets everything and estimates [count] items afresh.
  void reset(int count) {
    _chunks.clear();
    _sums.clear();
    _count = count;
    for (final chunk in _estimated(0, count)) {
      _chunks.add(chunk);
      _sums.add(chunk.sum);
    }
    _rebuild();
  }

  // The chunks of `count` items from `from`, estimated: uniform ones where
  // the document knows the run to be.
  List<_Chunk> _estimated(int from, int count) {
    final run = count > chunkSize
        ? estimateRun?.call(from, count, _width)
        : null;
    final h = run == null ? null : (run < 1 ? 1 : run);
    final chunks = <_Chunk>[];
    for (var at = 0; at < count; at += chunkSize) {
      final n = count - at < chunkSize ? count - at : chunkSize;
      if (h != null) {
        chunks.add(_Chunk.uniform(n, h));
        continue;
      }
      final data = Int32List(n);
      for (var k = 0; k < n; k++) {
        data[k] = _estimate(from + at + k);
      }
      chunks.add(_Chunk.of(data));
    }
    return chunks;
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
    final pieces = <_Chunk>[];
    if (newCount > chunkSize && estimateRun != null) {
      final fresh = _estimated(fromIndex, newCount);
      if (fresh.first.data == null) {
        // a uniform run: the chunks around it are cut, not merged with it
        if (headLen > 0) {
          pieces.add(_chunks[first].slice(0, headLen));
        }
        pieces.addAll(fresh);
        if (tailLen > 0) {
          final src = _chunks[last];
          pieces.add(src.slice(src.length - tailLen, src.length));
        }
        return _replace(empty, first, last, pieces, newCount - oldCount);
      }
    }
    if (!empty && first == last && oldCount == newCount) {
      // The same number of items from one chunk: their estimates are
      // written over theirs, no array and no piece made.
      final chunk = _chunks[first];
      final d = chunk.materialize();
      final at = fromIndex - _start[first];
      var delta = 0;
      for (var k = 0; k < newCount; k++) {
        final h = _estimate(fromIndex + k);
        delta += h - d[at + k];
        d[at + k] = h;
      }
      if (delta != 0) {
        _sums[first] += delta;
        _total += delta;
        _treeAdd(first, delta);
      }
      return;
    }
    final merged = Int32List(headLen + newCount + tailLen);
    if (headLen > 0) {
      _chunks[first].copyTo(merged, 0, 0, headLen);
    }
    for (var k = 0; k < newCount; k++) {
      merged[headLen + k] = _estimate(fromIndex + k);
    }
    if (tailLen > 0) {
      final src = _chunks[last];
      src.copyTo(merged, headLen + newCount, src.length - tailLen, src.length);
    }
    for (var at = 0; at < merged.length; at += chunkSize) {
      final to = at + chunkSize < merged.length
          ? at + chunkSize
          : merged.length;
      pieces.add(_Chunk.of(Int32List.sublistView(merged, at, to)));
    }
    _replace(empty, first, last, pieces, newCount - oldCount);
  }

  void _replace(bool empty, int first, int last, List<_Chunk> pieces, int by) {
    final sums = [for (final piece in pieces) piece.sum];
    if (!empty && pieces.length == last - first + 1) {
      // As many chunks as before: the starts and the tree are updated, not
      // rebuilt, and their arrays stay.
      for (var i = 0; i < pieces.length; i++) {
        final c = first + i;
        final delta = sums[i] - _sums[c];
        _chunks[c] = pieces[i];
        _sums[c] = sums[i];
        _total += delta;
        if (delta != 0) {
          _treeAdd(c, delta);
        }
        _start[c + 1] = _start[c] + pieces[i].length;
      }
      if (by != 0) {
        for (var c = last + 2; c <= _chunks.length; c++) {
          _start[c] += by;
        }
      }
      _count += by;
      return;
    }
    if (empty) {
      _chunks.addAll(pieces);
      _sums.addAll(sums);
    } else {
      _chunks.replaceRange(first, last + 1, pieces);
      _sums.replaceRange(first, last + 1, sums);
    }
    _count += by;
    _rebuild();
  }

  void _rebuild() {
    final c = _chunks.length;
    _rebuiltChunks += c;
    // The arrays are kept while they are long enough, and grown by doubling.
    if (_start.length < c + 1) {
      final cap = c + 1 > 2 * _start.length ? c + 1 : 2 * _start.length;
      _start = Int32List(cap);
      _tree = Int64List(cap);
    } else {
      _tree.fillRange(0, c + 1, 0);
    }
    _start[0] = 0;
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

  void _treeAdd(int chunk, int delta) {
    for (var i = chunk + 1; i <= _chunks.length; i += i & -i) {
      _tree[i] += delta;
    }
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
    return _chunks[c].at(item - _start[c]);
  }

  /// Gives [item] its measured height [rows] (at least 1).
  void setMeasured(int item, int rows) {
    RangeError.checkValidIndex(item, this, 'item', _count);
    final h = rows < 1 ? 1 : rows;
    final c = _chunkOf(item);
    final chunk = _chunks[c];
    final k = item - _start[c];
    final delta = h - chunk.at(k);
    if (delta == 0) {
      return;
    }
    chunk.materialize()[k] = h;
    _sums[c] += delta;
    _total += delta;
    _treeAdd(c, delta);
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
    final n = item - _start[c];
    final d = chunk.data;
    if (d == null) {
      return row + n * chunk.height;
    }
    for (var k = 0; k < n; k++) {
      row += d[k];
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
    final d = chunk.data;
    if (d == null) {
      final k = rest ~/ chunk.height;
      return (item: _start[pos] + k, rowInItem: rest - k * chunk.height);
    }
    var k = 0;
    while (rest >= d[k]) {
      rest -= d[k];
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
