/// Which objects and arrays of a [JsonTape] are expanded, and the rows that
/// makes: row to node and node to row without a list of the rows.
library;

import 'dart:typed_data';

import 'tape.dart';

/// The rows of a tape whose expanded containers are [isExpanded]: a value
/// is a row; an expanded object or array with entries is its own row, the
/// rows of its entries, and a row that closes it.
///
/// A row is known by its key: the node, for the row of a value; `~node`,
/// below zero, for the row that closes a container. Keys do not change as
/// others fold.
///
/// Only the size of each expanded container is kept (its rows, in an
/// `Int32List` by container) and, where a container has more than 256
/// entries and some of them are containers, the rows the entries before
/// each jump entry add. Row to node goes down from the root: at each level
/// a search of the jump entries and at most 255 steps over the entries;
/// node to row goes up. Both are O(depth · (log entries + 256)); folding
/// one container updates its ancestors' sizes and jump entries, a bulk
/// expansion ([expandWhere]) is one integer loop over the tape.
final class ExpansionIndex {
  /// An index over [doc] with every container collapsed.
  ExpansionIndex(this.doc)
    : _rows = Int32List(doc.containerCount),
      _extra = Int32List(doc.jumpTotal);

  /// The document the rows are of.
  final JsonTape doc;

  // by container id: the rows of the container's subtree when expanded,
  // 0 when it is not
  final Int32List _rows;

  // by jump entry (the one of the entry `j * 256` of a container is at
  // `jumpStart + j - 1`): the rows the entries before it add to theirs
  final Int32List _extra;

  // where the last [nodeToRow] stood: the entry and the rows before it
  var _k = 0;
  var _before = 0;

  /// Whether the container [n] is expanded.
  bool isExpanded(int n) => doc.isContainer(n) && _rows[doc.containerId(n)] > 0;

  /// The rows of the subtree of [n]: its own when collapsed or not a
  /// container.
  int rowsOf(int n) => isExpanded(n) ? _rows[doc.containerId(n)] : 1;

  /// How many rows there are.
  int get rowCount => rowsOf(0);

  /// How many containers are expanded.
  int get expandedCount {
    var count = 0;
    for (var i = 0; i < _rows.length; i++) {
      if (_rows[i] > 0) {
        count++;
      }
    }
    return count;
  }

  /// The bytes the index takes.
  int get byteSize => _rows.lengthInBytes + _extra.lengthInBytes;

  /// The key of the row [row], `0 <= row < rowCount`.
  int keyAt(int row) {
    assert(row >= 0 && row < rowCount, 'row $row of $rowCount');
    var n = 0;
    var r = row;
    while (true) {
      if (r == 0) {
        return n;
      }
      if (r == _rows[doc.containerId(n)] - 1) {
        return ~n;
      }
      final q = r - 1;
      if (doc.isFlat(n)) {
        return doc.child(n, q);
      }
      // the entry whose rows hold q: the last jump entry at or before
      // it, then the entries on from there
      final len = doc.jumpLength(n);
      var block = 0;
      if (len > 0) {
        final start = doc.jumpStart(n);
        var lo = 0;
        var hi = len;
        while (lo < hi) {
          final mid = (lo + hi) >> 1;
          if (jsonJumpStride * (mid + 1) + _extra[start + mid] <= q) {
            lo = mid + 1;
          } else {
            hi = mid;
          }
        }
        block = lo;
      }
      var at =
          block * jsonJumpStride +
          (block == 0 ? 0 : _extra[doc.jumpStart(n) + block - 1]);
      var c = doc.blockStartNode(n, block);
      final obj = doc.isObject(n);
      while (true) {
        final size = rowsOf(c);
        if (q < at + size) {
          r = q - at;
          n = c;
          break;
        }
        at += size;
        c = obj ? doc.end(c) + 1 : doc.end(c);
      }
    }
  }

  /// The row of the key [key]; null where it is not shown: a node below
  /// a container that is not expanded, the closing row of one that is not.
  int? rowOf(int key) {
    if (key >= 0) {
      return nodeToRow(key);
    }
    final c = ~key;
    if (!isExpanded(c)) {
      return null;
    }
    final row = nodeToRow(c);
    return row == null ? null : row + _rows[doc.containerId(c)] - 1;
  }

  /// The row of the value [node]; null where an ancestor is not expanded.
  int? nodeToRow(int node) {
    var acc = 0;
    var cur = node;
    while (cur != 0) {
      final p = doc.parent(cur);
      if (!isExpanded(p)) {
        return null;
      }
      _locate(p, cur);
      acc += 1 + _k + _before;
      cur = p;
    }
    return acc;
  }

  /// Sets [_k] to the index of the entry [c] of [p] and [_before] to the
  /// rows the entries before it add to theirs.
  void _locate(int p, int c) {
    if (doc.isFlat(p)) {
      _k = doc.indexInParent(c);
      _before = 0;
      return;
    }
    final (block, from) = doc.blockOf(p, c);
    final obj = doc.isObject(p);
    var k = block * jsonJumpStride;
    var extra = block == 0 ? 0 : _extra[doc.jumpStart(p) + block - 1];
    for (var x = from; x != c; x = obj ? doc.end(x) + 1 : doc.end(x)) {
      k++;
      extra += rowsOf(x) - 1;
    }
    _k = k;
    _before = extra;
  }

  /// The rows the entries of [n], expanded, add to their own: the entries
  /// that are expanded containers count what is below them.
  int _entriesExtra(int n) {
    if (doc.isFlat(n)) {
      return 0;
    }
    final count = doc.childCount(n);
    final len = doc.jumpLength(n);
    final obj = doc.isObject(n);
    var extra = 0;
    var c = doc.firstChild(n);
    var left = count;
    if (len > 0) {
      extra = _extra[doc.jumpStart(n) + len - 1];
      c = doc.blockStartNode(n, len);
      left = count - len * jsonJumpStride;
    }
    for (; left > 0; left--) {
      extra += rowsOf(c) - 1;
      c = obj ? doc.end(c) + 1 : doc.end(c);
    }
    return extra;
  }

  /// Folds the container [n] when it is expanded, expands it when it is
  /// not; whether it has entries to do either to.
  bool toggle(int n) => set(n, !isExpanded(n));

  /// Expands the container [n] ([expand]) or folds it; false where it has
  /// no entries.
  bool set(int n, bool expand) {
    if (!doc.hasEntries(n)) {
      return false;
    }
    final cid = doc.containerId(n);
    final old = _rows[cid] > 0 ? _rows[cid] - 1 : 0;
    if (expand == _rows[cid] > 0) {
      return true;
    }
    _rows[cid] = expand ? 2 + doc.childCount(n) + _entriesExtra(n) : 0;
    final now = _rows[cid] > 0 ? _rows[cid] - 1 : 0;
    _propagate(n, now - old);
    return true;
  }

  /// [delta] more rows below [n] (its own extra rows changed by it): in
  /// the jump entries of its parent and the sizes of the ancestors, as far
  /// as they are expanded.
  void _propagate(int n, int delta) {
    var c = n;
    while (delta != 0) {
      final p = doc.parent(c);
      if (p < 0) {
        return;
      }
      final len = doc.jumpLength(p);
      if (len > 0) {
        final k = doc.indexInParent(c);
        final start = doc.jumpStart(p);
        for (var t = k ~/ jsonJumpStride; t < len; t++) {
          _extra[start + t] += delta;
        }
      }
      final cid = doc.containerId(p);
      if (_rows[cid] == 0) {
        return;
      }
      _rows[cid] += delta;
      c = p;
    }
  }

  /// Folds every container.
  void collapseAll() {
    _rows.fillRange(0, _rows.length, 0);
    _extra.fillRange(0, _extra.length, 0);
  }

  /// Expands every container with entries.
  void expandAll() => expandWhere(0, (_) => true);

  /// Expands the containers with entries in the subtree of [from] that
  /// [want] says yes to, and recounts the rows of those expanded already:
  /// one loop over the tape from the end of the subtree, each container
  /// after the nodes below it.
  void expandWhere(int from, bool Function(int node) want) {
    final end = doc.end(from);
    final first = doc.isContainer(from) ? doc.containerId(from) : 0;
    // what the entries of each container add, by container
    final acc = Int32List(doc.containerCount - first);
    final before = rowsOf(from) - 1;
    for (var m = end - 1; m >= from; m--) {
      if (!doc.isContainer(m)) {
        continue;
      }
      final cid = doc.containerId(m);
      if (doc.childCount(m) == 0) {
        continue;
      }
      if (want(m) || _rows[cid] > 0) {
        final rows = 2 + doc.childCount(m) + acc[cid - first];
        _rows[cid] = rows;
        if (m != from) {
          acc[doc.containerId(doc.parent(m)) - first] += rows - 1;
        }
      } else if (m != from) {
        _rows[cid] = 0;
      }
      _refreshJump(m);
    }
    final after = rowsOf(from) - 1;
    _propagate(from, after - before);
  }

  /// Recounts the jump entries of the container [n] from its entries.
  void _refreshJump(int n) {
    final len = doc.jumpLength(n);
    if (len == 0) {
      return;
    }
    final start = doc.jumpStart(n);
    final obj = doc.isObject(n);
    var c = doc.firstChild(n);
    var extra = 0;
    for (var t = 0; t < len; t++) {
      for (var s = 0; s < jsonJumpStride; s++) {
        extra += rowsOf(c) - 1;
        c = obj ? doc.end(c) + 1 : doc.end(c);
      }
      _extra[start + t] = extra;
    }
  }

  /// What is expanded now, to [restore] later.
  ExpansionSnapshot snapshot() => ExpansionSnapshot._(
    Int32List.fromList(_rows),
    Int32List.fromList(_extra),
  );

  /// Puts back what [snapshot] held.
  void restore(ExpansionSnapshot snapshot) {
    _rows.setAll(0, snapshot._rows);
    _extra.setAll(0, snapshot._extra);
  }

  /// The nodes of the containers expanded, in document order.
  List<int> expandedNodes() => [
    for (var cid = 0; cid < _rows.length; cid++)
      if (_rows[cid] > 0) doc.containerNode(cid),
  ];
}

/// What an [ExpansionIndex] had expanded.
final class ExpansionSnapshot {
  const ExpansionSnapshot._(this._rows, this._extra);

  final Int32List _rows;
  final Int32List _extra;
}
