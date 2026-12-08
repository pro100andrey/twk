/// The lines of an editable document as a B-tree of chunks: [LineTree].
library;

import 'dart:typed_data';

import 'checkpoints.dart';

/// The lines of a text, each as its length, in a tree whose leaves hold 32
/// to 64 lines ([leafMin], [leafMax]) and whose nodes know how many lines,
/// code units and leaves they hold below them, so that a line, an offset or
/// a leaf is found by a descent of a few nodes.
///
/// The leaves also hold what a [CheckpointStore] keeps for each of them, a
/// state per store ([slots]): an edit replaces the leaves it reaches with
/// new ones, the first inheriting the states of the first it replaced, and
/// the leaves after them keep theirs and are moved by no copy, wherever
/// their lines come to be in the text. [nodesTouched] counts the nodes an
/// operation looks at.
final class LineTree {
  /// The tree of lines of the lengths [lengths] (without their line breaks),
  /// with [slots] states to a leaf.
  LineTree(Int32List lengths, this.slots) {
    _root = _build(lengths);
  }

  /// The fewest lines a leaf has, unless it is the only one.
  static const leafMin = 32;

  /// The most lines a leaf has.
  static const leafMax = 64;

  /// The most children a node has.
  static const fanOut = 16;

  /// How many states each leaf has: one for each store of checkpoints.
  int slots;

  late _Node _root;

  /// How many nodes the last [replace] looked at, and everything since the
  /// counter was [resetTouched].
  var nodesTouched = 0;

  /// Sets [nodesTouched] to zero.
  void resetTouched() => nodesTouched = 0;

  /// How many lines there are.
  int get lineCount => _root.lines;

  /// How many code units the text has: the lines and a line break between
  /// each two.
  int get length => _root.chars - 1;

  /// How many leaves there are.
  int get leafCount => _root.leaves;

  // the first line, first code unit and index of the leaf a descent found
  var _line = 0;
  var _char = 0;
  var _leaf = 0;

  _Node _build(Int32List lengths) {
    final count = lengths.length;
    final leaves = <_Node>[];
    final n = (count + leafMax - 1) ~/ leafMax;
    var at = 0;
    for (var i = 0; i < n; i++) {
      final size = count ~/ n + (i < count % n ? 1 : 0);
      leaves.add(
        _Leaf(
          Int32List.sublistView(lengths, at, at + size),
          _fresh(i == 0 ? 0 : -1),
        ),
      );
      at += size;
    }
    return _top(leaves);
  }

  Int32List _fresh(int state) => Int32List(slots)..fillRange(0, slots, state);

  _Node _top(List<_Node> nodes) {
    var level = nodes;
    while (level.length > 1) {
      level = _pack(level);
    }
    return level.single;
  }

  // the nodes that stand for [kids] below one parent: one, or as many as
  // [fanOut] asks for, splitting evenly; a single child stands for itself
  List<_Node> _pack(List<_Node> kids) {
    if (kids.isEmpty) {
      return const [];
    }
    if (kids.length == 1) {
      return kids;
    }
    final n = (kids.length + fanOut - 1) ~/ fanOut;
    final out = <_Node>[];
    var at = 0;
    for (var i = 0; i < n; i++) {
      final size = kids.length ~/ n + (i < kids.length % n ? 1 : 0);
      out.add(_Inner(kids.sublist(at, at + size)));
      at += size;
    }
    return out;
  }

  /// The length of line [line].
  int lineLength(int line) {
    final leaf = _byLine(line);
    return leaf.lengths[line - _line];
  }

  /// The offset line [line] starts at.
  int lineStart(int line) {
    final leaf = _byLine(line);
    var at = _char;
    for (var i = 0, j = line - _line; i < j; i++) {
      at += leaf.lengths[i] + 1;
    }
    return at;
  }

  /// The line [offset] is in, which is the one whose line break it is at, and
  /// the offset it starts at ([lineStarted]) and its length ([lineLengthOf]).
  int lineAt(int offset) {
    var node = _root;
    var line = 0;
    var char = 0;
    while (node is _Inner) {
      nodesTouched++;
      _Node? found;
      for (final kid in node.kids) {
        if (offset < char + kid.chars) {
          found = kid;
          break;
        }
        line += kid.lines;
        char += kid.chars;
      }
      node = found ?? node.kids.last;
    }
    nodesTouched++;
    final leaf = node as _Leaf;
    var i = 0;
    while (i < leaf.lengths.length - 1 &&
        offset >= char + leaf.lengths[i] + 1) {
      char += leaf.lengths[i] + 1;
      i++;
    }
    lineStarted = char;
    lineLengthOf = leaf.lengths[i];
    return line + i;
  }

  /// Where the line [lineAt] found starts.
  var lineStarted = 0;

  /// How long the line [lineAt] found is.
  var lineLengthOf = 0;

  _Leaf _byLine(int line) {
    var node = _root;
    var base = 0;
    var char = 0;
    var leaves = 0;
    while (node is _Inner) {
      nodesTouched++;
      _Node? found;
      for (final kid in node.kids) {
        if (line < base + kid.lines) {
          found = kid;
          break;
        }
        base += kid.lines;
        char += kid.chars;
        leaves += kid.leaves;
      }
      node = found ?? node.kids.last;
    }
    nodesTouched++;
    _line = base;
    _char = char;
    _leaf = leaves;
    return node as _Leaf;
  }

  _Leaf _byIndex(int index) {
    var node = _root;
    var base = 0;
    var char = 0;
    var leaves = 0;
    while (node is _Inner) {
      nodesTouched++;
      _Node? found;
      for (final kid in node.kids) {
        if (index < leaves + kid.leaves) {
          found = kid;
          break;
        }
        base += kid.lines;
        char += kid.chars;
        leaves += kid.leaves;
      }
      node = found ?? node.kids.last;
    }
    nodesTouched++;
    _line = base;
    _char = char;
    _leaf = leaves;
    return node as _Leaf;
  }

  /// The first line of leaf [index].
  int leafLine(int index) {
    _byIndex(index);
    return _line;
  }

  /// The index of the leaf line [line] is in.
  int leafOf(int line) {
    _byLine(line);
    return _leaf;
  }

  /// The state leaf [index] has in [slot].
  int state(int index, int slot) => _byIndex(index).states[slot];

  /// Sets the state leaf [index] has in [slot].
  void setState(int index, int slot, int state) {
    _byIndex(index).states[slot] = state;
  }

  /// Makes room for another slot, which every leaf has as none known but
  /// the first's; returns it. [reuse] is a slot to take over instead.
  int addSlot([int? reuse]) {
    final slot = reuse ?? slots++;
    void each(_Node node, bool first) {
      if (node is _Inner) {
        for (var i = 0; i < node.kids.length; i++) {
          each(node.kids[i], first && i == 0);
        }
        return;
      }
      final leaf = node as _Leaf;
      if (leaf.states.length < slots) {
        leaf.states = Int32List(slots)
          ..fillRange(0, slots, -1)
          ..setRange(0, leaf.states.length, leaf.states);
      }
      leaf.states[slot] = first ? 0 : -1;
    }

    each(_root, true);
    return slot;
  }

  /// Replaces the lines from [start] up to [end] (at least one) by lines of
  /// the lengths [lengths] (at least one), and says what happened to the
  /// leaves.
  LeafSplice replace(int start, int end, Int32List lengths) {
    final first = _byLine(start);
    var ia = _leaf;
    var ib = ia;
    var run = <_Leaf>[first];
    var runLine = _line;
    var runEnd = _line + first.lengths.length;
    if (end > runEnd) {
      ib = leafOf(end - 1);
      run = [];
      _collect(_root, ia, ib, run);
      runEnd = _line + run.last.lengths.length;
    }
    var total = runEnd - runLine - (end - start) + lengths.length;
    if (total < leafMin) {
      if (ib + 1 < leafCount) {
        final next = _byIndex(ib + 1);
        run.add(next);
        ib++;
        total += next.lengths.length;
      } else if (ia > 0) {
        final before = _byIndex(ia - 1);
        run.insert(0, before);
        ia--;
        runLine -= before.lengths.length;
        total += before.lengths.length;
      }
    }
    final merged = Int32List(total);
    var at = 0;
    var line = runLine;
    for (final leaf in run) {
      for (final length in leaf.lengths) {
        if (line < start || line >= end) {
          merged[at++] = length;
        } else if (line == start) {
          merged.setRange(at, at + lengths.length, lengths);
          at += lengths.length;
        }
        line++;
      }
    }
    final n = (total + leafMax - 1) ~/ leafMax;
    final made = <_Leaf>[];
    at = 0;
    for (var i = 0; i < n; i++) {
      final size = total ~/ n + (i < total % n ? 1 : 0);
      made.add(
        _Leaf(
          Int32List.sublistView(merged, at, at + size),
          i == 0 ? Int32List.fromList(run.first.states) : _fresh(-1),
        ),
      );
      at += size;
    }
    _root = _top(_replaceRun(_root, ia, ib, made));
    return LeafSplice(ia, run.length, n);
  }

  void _collect(_Node node, int a, int b, List<_Leaf> out) {
    nodesTouched++;
    if (node is _Leaf) {
      out.add(node);
      return;
    }
    var off = 0;
    for (final kid in (node as _Inner).kids) {
      final end = off + kid.leaves;
      if (end > a && off <= b) {
        _collect(kid, a > off ? a - off : 0, b - off, out);
      }
      off = end;
      if (off > b) {
        break;
      }
    }
  }

  // the nodes that stand for [node] once its leaves from [a] to [b] (its own
  // numbers) are [news]
  List<_Node> _replaceRun(_Node node, int a, int b, List<_Leaf> news) {
    nodesTouched++;
    if (node is _Leaf) {
      return news;
    }
    final out = <_Node>[];
    var placed = false;
    var off = 0;
    for (final kid in (node as _Inner).kids) {
      final end = off + kid.leaves;
      if (end <= a || off > b) {
        out.add(kid);
      } else if (a <= off && b >= end - 1) {
        if (!placed) {
          out.addAll(news);
          placed = true;
        }
      } else {
        out.addAll(
          _replaceRun(
            kid,
            a > off ? a - off : 0,
            b < end - 1 ? b - off : kid.leaves - 1,
            placed ? const [] : news,
          ),
        );
        placed = true;
      }
      off = end;
    }
    return _pack(out);
  }

  /// Throws a [StateError] where the tree is not what it says it is: the
  /// counts of a node are not those of its children, a leaf is empty or has
  /// more than [leafMax] lines, or has not a state for each slot.
  void check() {
    void each(_Node node) {
      if (node is _Leaf) {
        final n = node.lengths.length;
        if (n < 1 || n > leafMax) {
          throw StateError('a leaf of $n lines');
        }
        var chars = n;
        for (final length in node.lengths) {
          chars += length;
        }
        if (node.lines != n || node.chars != chars || node.leaves != 1) {
          throw StateError('a leaf with wrong counts');
        }
        if (node.states.length != slots) {
          throw StateError('a leaf with ${node.states.length} of $slots slots');
        }
        return;
      }
      final inner = node as _Inner;
      var lines = 0;
      var chars = 0;
      var leaves = 0;
      if (inner.kids.isEmpty || inner.kids.length > fanOut) {
        throw StateError('a node of ${inner.kids.length} children');
      }
      for (final kid in inner.kids) {
        each(kid);
        lines += kid.lines;
        chars += kid.chars;
        leaves += kid.leaves;
      }
      if (inner.lines != lines ||
          inner.chars != chars ||
          inner.leaves != leaves) {
        throw StateError('a node with wrong counts');
      }
    }

    each(_root);
  }

  /// How many levels of nodes there are, a leaf's being the first.
  int get height {
    var n = 1;
    var node = _root;
    while (node is _Inner) {
      n++;
      node = node.kids.first;
    }
    return n;
  }
}

sealed class _Node {
  var lines = 0;
  var chars = 0;
  var leaves = 0;
}

final class _Leaf extends _Node {
  _Leaf(this.lengths, this.states) {
    lines = lengths.length;
    var sum = lines;
    for (final length in lengths) {
      sum += length;
    }
    chars = sum;
    leaves = 1;
  }

  final Int32List lengths;
  Int32List states;
}

final class _Inner extends _Node {
  _Inner(this.kids) {
    for (final kid in kids) {
      lines += kid.lines;
      chars += kid.chars;
      leaves += kid.leaves;
    }
  }

  final List<_Node> kids;
}
