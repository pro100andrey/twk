/// Where two lists of lines differ, as git's `--histogram` finds it:
/// [diffLines].
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../source/source_document.dart';
import 'myers.dart';

/// How [diffLines] finds the changes.
enum DiffAlgorithm {
  /// Histogram diff: the rarest lines both sides have anchor the match,
  /// each side of an anchor is matched the same way, and Myers' algorithm
  /// takes what has no anchor. It does not pair a `}` or a blank line with
  /// one far from it.
  histogram,

  /// Myers' shortest edit script, as [diffLists] finds it.
  myers,
}

/// The changes that make the lines [a] into those of [b], in order, apart by
/// at least one line both keep, as `git diff --histogram
/// --indent-heuristic` finds them ([DiffAlgorithm.histogram]), or by
/// Myers' algorithm ([DiffAlgorithm.myers], to compare with).
///
/// Histogram diff matches the lists by the longest run of lines both have
/// that holds the line standing fewest times in [a] (a line that stands
/// more than 64 times is no anchor); what lies before and after the run
/// is matched the same way, and what has no anchor by Myers' algorithm.
/// Then a change
/// of lines that could stand elsewhere as well, as an inserted function's
/// lines can slide through the text around, is put where its boundaries
/// read best by the indentation of the lines around ([indentHeuristic],
/// git's `--indent-heuristic`: a change is put after a blank line and at
/// the foot of a block, not between the lines of one).
///
/// Without [indentHeuristic] a change still slides as far down as it can,
/// as git's does.
///
/// Lines are numbered by 64-bit hashes of their code units, as two
/// 32-bit halves (so as to be the same on the web, where an `int` has no
/// 64 bits), and a line is equal to another only after its text is
/// compared: no map of lines to numbers, and nothing allocated per line
/// but those numbers. Memory is O(N+M) in typed lists.
List<DiffChange> diffLines(
  List<String> a,
  List<String> b, {
  DiffAlgorithm algorithm = DiffAlgorithm.histogram,
  bool indentHeuristic = true,
}) => diffLineLists(
  StringLines(a),
  StringLines(b),
  algorithm: algorithm,
  indentHeuristic: indentHeuristic,
);

/// [diffLines] over any [DiffLines]: the same changes for the same text.
List<DiffChange> diffLineLists(
  DiffLines a,
  DiffLines b, {
  DiffAlgorithm algorithm = DiffAlgorithm.histogram,
  bool indentHeuristic = true,
}) {
  // git does not set the head and the tail the lists share aside: they
  // are matched like the rest, and a change that could stand elsewhere
  // there may stand where the shared lines are not trimmed away.
  const head = 0;
  final n = a.length;
  final m = b.length;
  if (n == m) {
    var same = 0;
    while (same < n && a.same(same, b, same)) {
      same++;
    }
    if (same == n) {
      return const [];
    }
  }

  // A byte for each line, 1 where it is changed, with one more at each
  // end, to read past them.
  final changedA = Uint8List(n + 2);
  final changedB = Uint8List(m + 2);
  if (n == 0) {
    changedB.fillRange(head + 1, head + m + 1, 1);
  } else if (m == 0) {
    changedA.fillRange(head + 1, head + n + 1, 1);
  } else {
    final ids = _LineIds(a, b, head, n, m);
    final idsA = ids.idsA;
    final idsB = ids.idsB;
    if (algorithm == DiffAlgorithm.myers) {
      final search = MyersSearch(idsA, idsB, _myersCost(n + m))..run();
      for (var i = 0; i < n; i++) {
        changedA[head + 1 + i] = search.changedX[i];
      }
      for (var j = 0; j < m; j++) {
        changedB[head + 1 + j] = search.changedY[j];
      }
    } else {
      _Histogram(idsA, idsB, ids.count, changedA, changedB, head + 1).run(n, m);
    }
  }
  _compact(a, changedA, changedB, indentHeuristic);
  _compact(b, changedB, changedA, indentHeuristic);
  return _changes(changedA, changedB);
}

int _myersCost(int size) => math.max(256, math.sqrt(size).toInt());

/// The runs of changed lines, side by side, from the marks of both.
List<DiffChange> _changes(Uint8List changedA, Uint8List changedB) {
  final n = changedA.length - 2;
  final m = changedB.length - 2;
  final changes = <DiffChange>[];
  var i = 0;
  var j = 0;
  while (i < n || j < m) {
    if (i < n && j < m && changedA[i + 1] == 0 && changedB[j + 1] == 0) {
      i++;
      j++;
      continue;
    }
    final i0 = i;
    final j0 = j;
    while (i < n && changedA[i + 1] == 1) {
      i++;
    }
    while (j < m && changedB[j + 1] == 1) {
      j++;
    }
    changes.add(DiffChange(i0, i, j0, j));
  }
  return changes;
}

/// The lines of the two sides between their shared head and tail as
/// numbers, equal for equal lines.
final class _LineIds {
  _LineIds(DiffLines a, DiffLines b, int head, int n, int m)
    : idsA = Int32List(n),
      idsB = Int32List(m) {
    final total = n + m;
    var size = 16;
    while (size < total * 2) {
      size <<= 1;
    }
    final mask = size - 1;
    // the table: 1 + the number of the line there, 0 for none
    final table = Int32List(size);
    final highs = Uint32List(total);
    final lows = Uint32List(total);
    // where the line of each number is: from the start of a, then of b
    final where = Int32List(total);
    var next = 0;
    for (var k = 0; k < total; k++) {
      final inA = k < n;
      final list = inA ? a : b;
      final at0 = inA ? head + k : head + k - n;
      final high = list.hashHigh(at0);
      final low = list.hashLow(at0);
      var slot = (high ^ (low * 31)) & mask;
      var id = -1;
      while (true) {
        final at = table[slot];
        if (at == 0) {
          break;
        }
        if (highs[at - 1] == high && lows[at - 1] == low) {
          // the same hash: the same line only if the text is
          final w = where[at - 1];
          final bool equal;
          if (w < n) {
            equal = a.same(head + w, list, at0);
          } else {
            equal = b.same(head + w - n, list, at0);
          }
          if (equal) {
            id = at - 1;
            break;
          }
        }
        slot = (slot + 1) & mask;
      }
      if (id < 0) {
        id = next++;
        table[slot] = id + 1;
        highs[id] = high;
        lows[id] = low;
        where[id] = k;
      }
      if (inA) {
        idsA[k] = id;
      } else {
        idsB[k - n] = id;
      }
    }
    count = next;
  }

  final Int32List idsA;
  final Int32List idsB;

  /// How many different lines there are.
  late final int count;

  // two FNV-1a hashes of 32 bits, of other offsets and primes, are one of
  // 64
  static const _basisHigh = 0x811c9dc5;
  static const _primeHigh = 0x01000193;
  static const _basisLow = 0x9e3779b9;
  static const _primeLow = 0x85ebca6b;

  /// [x] times [y] modulo 2^32, both below 2^32, exact where an `int` is a
  /// double too: no product past 2^48.
  static int _mul32(int x, int y) {
    final low = x * (y & 0xffff);
    final high = (x * (y >> 16)) & 0xffff;
    return (low + (high << 16)) & 0xffffffff;
  }
}

/// Histogram diff of line numbers [a] and [b], as git's `xhistogram.c`.
final class _Histogram {
  _Histogram(
    this.a,
    this.b,
    int count,
    this.changedA,
    this.changedB,
    this.base,
  ) : _count = Int32List(count),
      _first = Int32List(count),
      _next = Int32List(a.length);

  /// A line standing more than this many times in the region of [a] is no
  /// anchor.
  static const _maxChain = 64;

  final Int32List a;
  final Int32List b;
  final Uint8List changedA;
  final Uint8List changedB;

  /// Where index 0 of [a] and [b] stands in [changedA] and [changedB].
  final int base;

  /// How many times each line stands in the region of [a] searched, 0 for
  /// none, more than [_maxChain] for too many.
  final Int32List _count;

  /// Where the lines first stand in that region, and the next place of the
  /// line that stands at one.
  final Int32List _first;
  final Int32List _next;

  var _a1 = 0;
  var _a2 = 0;
  var _b1 = 0;
  var _b2 = 0;

  void run(int n, int m) {
    final regions = <int>[0, n, 0, m];
    while (regions.isNotEmpty) {
      final b2 = regions.removeLast();
      final b1 = regions.removeLast();
      final a2 = regions.removeLast();
      final a1 = regions.removeLast();
      if (a1 == a2) {
        changedB.fillRange(base + b1, base + b2, 1);
        continue;
      }
      if (b1 == b2) {
        changedA.fillRange(base + a1, base + a2, 1);
        continue;
      }
      if (_anchor(a1, a2, b1, b2)) {
        // the run found is [_a1, _a2) of a and [_b1, _b2) of b
        final ae = _a2;
        final be = _b2;
        final as = _a1;
        final bs = _b1;
        regions
          ..addAll([a1, as, b1, bs])
          ..addAll([ae, a2, be, b2]);
      } else if (_tooCommon) {
        _myers(a1, a2, b1, b2);
      } else {
        changedA.fillRange(base + a1, base + a2, 1);
        changedB.fillRange(base + b1, base + b2, 1);
      }
    }
  }

  var _tooCommon = false;

  /// Finds the longest run of lines both regions have that holds the
  /// rarest line, into [_a1]..[_b2]; false for none.
  bool _anchor(int a1, int a2, int b1, int b2) {
    _tooCommon = false;
    for (var i = a2 - 1; i >= a1; i--) {
      final id = a[i];
      final c = _count[id];
      if (c > _maxChain) {
        continue;
      }
      if (c == _maxChain) {
        _count[id] = _maxChain + 1;
        _tooCommon = true;
        continue;
      }
      _next[i] = c == 0 ? -1 : _first[id];
      _first[id] = i;
      _count[id] = c + 1;
    }
    var bestLength = 0;
    var bestCount = _maxChain + 1;
    var found = false;
    var j = b1;
    while (j < b2) {
      final c = _count[b[j]];
      if (c == 0 || c > _maxChain || c > bestCount) {
        j++;
        continue;
      }
      var nextJ = j + 1;
      for (var at = _first[b[j]]; at >= 0; at = _next[at]) {
        var as = at;
        var bs = j;
        var rare = c;
        while (as > a1 && bs > b1 && a[as - 1] == b[bs - 1]) {
          as--;
          bs--;
          final k = _count[a[as]];
          if (k < rare) {
            rare = k;
          }
        }
        var ae = at + 1;
        var be = j + 1;
        while (ae < a2 && be < b2 && a[ae] == b[be]) {
          final k = _count[a[ae]];
          if (k < rare) {
            rare = k;
          }
          ae++;
          be++;
        }
        if (be > nextJ) {
          nextJ = be;
        }
        if (be - bs > bestLength || rare < bestCount) {
          bestLength = be - bs;
          bestCount = rare;
          _a1 = as;
          _a2 = ae;
          _b1 = bs;
          _b2 = be;
          found = true;
        }
      }
      j = nextJ;
    }
    for (var i = a1; i < a2; i++) {
      _count[a[i]] = 0;
    }
    return found;
  }

  void _myers(int a1, int a2, int b1, int b2) {
    final search = MyersSearch(
      Int32List.sublistView(a, a1, a2),
      Int32List.sublistView(b, b1, b2),
      _myersCost(a2 - a1 + b2 - b1),
    )..run();
    for (var i = 0; i < a2 - a1; i++) {
      changedA[base + a1 + i] = search.changedX[i];
    }
    for (var j = 0; j < b2 - b1; j++) {
      changedB[base + b1 + j] = search.changedY[j];
    }
  }
}

// ---- git's indent heuristic: xdiff/xdiffi.c, xdl_change_compact ----

const _maxIndent = 200;
const _maxBlanks = 20;
const _startOfFilePenalty = 1;
const _endOfFilePenalty = 21;
const _totalBlankWeight = -30;
const _postBlankWeight = 6;
const _relativeIndentPenalty = -4;
const _relativeIndentWithBlankPenalty = 10;
const _relativeOutdentPenalty = 24;
const _relativeOutdentWithBlankPenalty = 17;
const _relativeDedentPenalty = 23;
const _relativeDedentWithBlankPenalty = 17;
const _indentWeight = 60;
const _maxSliding = 100;

/// A run of changed lines [start]..[end] (the line after it unchanged).
final class _Group {
  var start = 0;
  var end = 0;
}

bool _groupNext(Uint8List r, _Group g) {
  if (g.end == r.length - 2) {
    return false;
  }
  g.start = g.end + 1;
  g.end = g.start;
  while (r[g.end + 1] == 1) {
    g.end++;
  }
  return true;
}

bool _groupPrevious(Uint8List r, _Group g) {
  if (g.start == 0) {
    return false;
  }
  g.end = g.start - 1;
  g.start = g.end;
  while (r[g.start] == 1) {
    g.start--;
  }
  return true;
}

bool _slideDown(DiffLines lines, Uint8List r, _Group g) {
  if (g.end < lines.length && lines.same(g.start, lines, g.end)) {
    r[g.start + 1] = 0;
    g.start++;
    r[g.end + 1] = 1;
    g.end++;
    while (r[g.end + 1] == 1) {
      g.end++;
    }
    return true;
  }
  return false;
}

bool _slideUp(DiffLines lines, Uint8List r, _Group g) {
  if (g.start > 0 && lines.same(g.start - 1, lines, g.end - 1)) {
    g.start--;
    r[g.start + 1] = 1;
    g.end--;
    r[g.end + 1] = 0;
    while (r[g.start] == 1) {
      g.start--;
    }
    return true;
  }
  return false;
}

/// The indentation of [length] code units, read by [unit], in columns (tabs
/// to 8), -1 for a blank one.
int _indentOf(int length, int Function(int) unit) {
  var indent = 0;
  for (var i = 0; i < length; i++) {
    final c = unit(i);
    if (c == 0x20) {
      indent++;
    } else if (c == 0x09) {
      indent += 8 - indent % 8;
    } else if (c == 0x0a || c == 0x0d || c == 0x0b || c == 0x0c) {
      // other white space does not count
    } else {
      return indent;
    }
    if (indent >= _maxIndent) {
      return _maxIndent;
    }
  }
  return -1;
}

/// What lies around a split before a line of a list of lines.
final class _Split {
  var endOfFile = false;
  var indent = 0;
  var preBlank = 0;
  var preIndent = 0;
  var postBlank = 0;
  var postIndent = 0;

  void measure(DiffLines lines, int split) {
    if (split >= lines.length) {
      endOfFile = true;
      indent = -1;
    } else {
      endOfFile = false;
      indent = lines.indent(split);
    }
    preBlank = 0;
    preIndent = -1;
    for (var i = split - 1; i >= 0; i--) {
      preIndent = lines.indent(i);
      if (preIndent != -1) {
        break;
      }
      preBlank++;
      if (preBlank == _maxBlanks) {
        preIndent = 0;
        break;
      }
    }
    postBlank = 0;
    postIndent = -1;
    for (var i = split + 1; i < lines.length; i++) {
      postIndent = lines.indent(i);
      if (postIndent != -1) {
        break;
      }
      postBlank++;
      if (postBlank == _maxBlanks) {
        postIndent = 0;
        break;
      }
    }
  }
}

/// How bad the splits of a placement are: the lower the better.
final class _Score {
  var effectiveIndent = 0;
  var penalty = 0;

  void add(_Split m) {
    if (m.preIndent == -1 && m.preBlank == 0) {
      penalty += _startOfFilePenalty;
    }
    if (m.endOfFile) {
      penalty += _endOfFilePenalty;
    }
    final postBlank = m.indent == -1 ? 1 + m.postBlank : 0;
    final totalBlank = m.preBlank + postBlank;
    penalty += _totalBlankWeight * totalBlank;
    penalty += _postBlankWeight * postBlank;
    final indent = m.indent != -1 ? m.indent : m.postIndent;
    final anyBlanks = totalBlank != 0;
    effectiveIndent += indent;
    if (indent == -1 || m.preIndent == -1) {
      // no adjustment
    } else if (indent > m.preIndent) {
      penalty += anyBlanks
          ? _relativeIndentWithBlankPenalty
          : _relativeIndentPenalty;
    } else if (indent == m.preIndent) {
      // no adjustment
    } else if (m.postIndent != -1 && m.postIndent > indent) {
      penalty += anyBlanks
          ? _relativeOutdentWithBlankPenalty
          : _relativeOutdentPenalty;
    } else {
      penalty += anyBlanks
          ? _relativeDedentWithBlankPenalty
          : _relativeDedentPenalty;
    }
  }

  int compareTo(_Score other) {
    final byIndent = effectiveIndent > other.effectiveIndent
        ? 1
        : (effectiveIndent < other.effectiveIndent ? -1 : 0);
    return _indentWeight * byIndent + (penalty - other.penalty);
  }
}

/// Slides each group of changed lines of [lines] (marked in [r]) up and
/// down as far as the lines around it equal the lines it covers, merging
/// with groups it meets, lines it lines up with a group of the other side
/// [ro] kept there, and else to where the indent heuristic scores it best.
void _compact(DiffLines lines, Uint8List r, Uint8List ro, bool heuristic) {
  final g = _Group();
  while (r[g.end + 1] == 1) {
    g.end++;
  }
  final go = _Group();
  while (ro[go.end + 1] == 1) {
    go.end++;
  }
  final split = _Split();
  while (true) {
    if (g.end != g.start) {
      var groupSize = 0;
      var earliestEnd = 0;
      var endMatchingOther = -1;
      do {
        groupSize = g.end - g.start;
        endMatchingOther = -1;
        while (_slideUp(lines, r, g)) {
          _groupPrevious(ro, go);
        }
        earliestEnd = g.end;
        if (go.end > go.start) {
          endMatchingOther = g.end;
        }
        while (_slideDown(lines, r, g)) {
          _groupNext(ro, go);
          if (go.end > go.start) {
            endMatchingOther = g.end;
          }
        }
      } while (groupSize != g.end - g.start);

      if (g.end == earliestEnd) {
        // no shifting was possible
      } else if (endMatchingOther != -1) {
        // line the group up with the last group of the other side it can
        while (go.end == go.start) {
          _slideUp(lines, r, g);
          _groupPrevious(ro, go);
        }
      } else if (heuristic) {
        var shift = earliestEnd;
        if (g.end - groupSize - 1 > shift) {
          shift = g.end - groupSize - 1;
        }
        if (g.end - _maxSliding > shift) {
          shift = g.end - _maxSliding;
        }
        var bestShift = -1;
        var best = _Score();
        for (; shift <= g.end; shift++) {
          final score = _Score();
          split.measure(lines, shift);
          score.add(split);
          split.measure(lines, shift - groupSize);
          score.add(split);
          if (bestShift == -1 || score.compareTo(best) <= 0) {
            best = score;
            bestShift = shift;
          }
        }
        while (g.end > bestShift) {
          _slideUp(lines, r, g);
          _groupPrevious(ro, go);
        }
      }
    }
    if (!_groupNext(r, g)) {
      break;
    }
    _groupNext(ro, go);
  }
}

/// Lines of text as [diffLines] reads them: counted, hashed, compared and
/// measured for their indentation, without a string made per line where the
/// source can do without.
abstract interface class DiffLines {
  /// How many lines there are.
  int get length;

  /// Two 32-bit halves of a hash of line [index]'s code units, equal for
  /// equal text.
  int hashHigh(int index);

  /// See [hashHigh].
  int hashLow(int index);

  /// Whether line [index] is the text of line [otherIndex] of [other], which
  /// is of the same kind.
  bool same(int index, DiffLines other, int otherIndex);

  /// The indentation of line [index] in columns (tabs to 8), -1 for a blank
  /// line.
  int indent(int index);
}

/// A [List] of strings as [DiffLines].
final class StringLines implements DiffLines {
  /// The lines [lines].
  const StringLines(this.lines);

  /// The lines.
  final List<String> lines;

  @override
  int get length => lines.length;

  @override
  int hashHigh(int index) =>
      _fnv(lines[index], _LineIds._basisHigh, _LineIds._primeHigh);

  @override
  int hashLow(int index) =>
      _fnv(lines[index], _LineIds._basisLow, _LineIds._primeLow);

  static int _fnv(String line, int basis, int prime) {
    var h = basis;
    for (var u = 0; u < line.length; u++) {
      h = _LineIds._mul32(h ^ line.codeUnitAt(u), prime);
    }
    return h;
  }

  @override
  bool same(int index, DiffLines other, int otherIndex) =>
      lines[index] == (other as StringLines).lines[otherIndex];

  @override
  int indent(int index) {
    final line = lines[index];
    return _indentOf(line.length, line.codeUnitAt);
  }
}

/// The first [length] lines of a [SourceDocument] as [DiffLines]: a line of
/// ASCII is hashed, compared and measured on its bytes.
final class SourceLines implements DiffLines {
  /// The first [length] lines of [document].
  const SourceLines(this.document, this.length);

  /// The text.
  final SourceDocument document;

  @override
  final int length;

  @override
  int hashHigh(int index) => document.lineHash(index);

  @override
  int hashLow(int index) => 0;

  @override
  bool same(int index, DiffLines other, int otherIndex) =>
      document.lineEquals(index, (other as SourceLines).document, otherIndex);

  @override
  int indent(int index) {
    final bytes = document.asciiBytes(index);
    if (bytes != null) {
      return _indentOf(bytes.length, (i) => bytes[i]);
    }
    final line = document.line(index);
    return _indentOf(line.length, line.codeUnitAt);
  }
}
