/// Which removed line of a hunk sits beside which added one: [HunkAligner].
library;

import 'dart:typed_data';

/// Pairs the removed and the added lines of a change by what they say.
///
/// The lines are cut into words (or, for a short line, into groups of three
/// characters) once, each line's hashes sorted in one reused `Int32List`;
/// the similarity of two of them is then the Dice coefficient of two sorted
/// runs, found by merging, without an allocation. Lines whose trimmed
/// lengths differ by more than three times are not alike at all.
///
/// A change of up to [exactCells] pairs of lines is aligned by an exact
/// Needleman-Wunsch table in one `Float32List` of `(R + 1) * (A + 1)` floats. A
/// larger one is first cut where a line that is in both sides once and is
/// the same in both (a rare anchor, similarity 1) lies between them in the
/// same order; each piece is then aligned exactly if it is small enough, or
/// in a band around the diagonal of half-width `max(24, |A - R| + 16)` if
/// its table fits [bandBudget] floats, and line by line otherwise.
///
/// The table lives in buffers the aligner keeps and grows: aligning does
/// not allocate besides the answer, whatever the number of pairs compared
/// ([growths] counts the times a buffer was made larger).
final class HunkAligner {
  /// An aligner with empty buffers.
  HunkAligner();

  /// The most pairs of lines (`R * A`) aligned by an exact table.
  static const exactCells = 4096;

  /// The most floats of the table of a band.
  static const bandBudget = 65536;

  /// The least similarity of two lines that may be placed side by side as
  /// the same line changed.
  static const minSimilarity = 0.40;

  /// The similarity from which a line is an anchor.
  static const anchorSimilarity = 0.85;

  /// The most lines of either side that are looked at; a change with more
  /// has its lines paired by place.
  static const maxLines = 16384;

  // the grams of each line, sorted, of the removed lines then the added
  var _grams = Int32List(1024);
  var _used = 0;
  var _from = Int32List(64);
  var _to = Int32List(64);
  // the trimmed length of each line, and a hash of all of it
  var _len = Int32List(64);
  var _whole = Int32List(64);
  var _table = Float32List(4096);
  // the pairs found, as removed and added line
  var _pairs = Int32List(64);
  var _pairCount = 0;

  var _removed = 0;
  var _added = 0;

  /// How many times a buffer was made larger.
  var growths = 0;

  /// How many of the pieces aligned were done by an exact table.
  var exact = 0;

  /// How many of the pieces aligned were done in a band.
  var banded = 0;

  /// How many of the pieces aligned were left to their place.
  var positional = 0;

  /// The rows of [removed] lines against [added] ones: for each row, the
  /// removed line then the added line, -1 for none. Lines are read by
  /// [removedText] and [addedText]. A row has the two lines that are alike
  /// (or, between two such rows, the lines that come in the same place
  /// without being alike), or one line and a blank.
  Int32List align(
    int removed,
    int added,
    String Function(int) removedText,
    String Function(int) addedText,
  ) {
    _removed = removed;
    _added = added;
    _pairCount = 0;
    if (removed == 0 || added == 0 || removed > maxLines || added > maxLines) {
      positional++;
      return _rows();
    }
    _prepare(removedText, addedText);
    if (removed * added <= exactCells) {
      exact++;
      _exact(0, removed, 0, added);
    } else {
      _anchored();
    }
    return _rows();
  }

  /// The similarity of removed line [i] and added line [j] of the last
  /// [align], from 0 to 1.
  double similarity(int i, int j) => _sim(i, _removed + j);

  // ------------------------------------------------------------- grams --

  void _prepare(
    String Function(int) removedText,
    String Function(int) addedText,
  ) {
    final n = _removed + _added;
    _ensure(n);
    _used = 0;
    for (var k = 0; k < n; k++) {
      final text = k < _removed ? removedText(k) : addedText(k - _removed);
      _from[k] = _used;
      _gramsOf(k, text);
      _to[k] = _used;
    }
  }

  void _ensure(int lines) {
    if (_from.length < lines + 1) {
      final size = (lines + 1) * 2;
      _from = Int32List(size);
      _to = Int32List(size);
      _len = Int32List(size);
      _whole = Int32List(size);
      growths++;
    }
  }

  void _room(int more) {
    if (_used + more > _grams.length) {
      var size = _grams.length * 2;
      while (size < _used + more) {
        size *= 2;
      }
      _grams = Int32List(size)..setRange(0, _used, _grams);
      growths++;
    }
  }

  void _gramsOf(int line, String text) {
    var start = 0;
    var end = text.length;
    while (start < end && _blank(text.codeUnitAt(start))) {
      start++;
    }
    while (end > start && _blank(text.codeUnitAt(end - 1))) {
      end--;
    }
    _len[line] = end - start;
    var whole = 0x811c9dc5;
    for (var i = start; i < end; i++) {
      whole = (whole ^ text.codeUnitAt(i)) * 0x01000193 & 0x7fffffff;
    }
    _whole[line] = whole;
    // words first: a line of four or more is compared by them
    final at = _used;
    var i = start;
    var count = 0;
    while (i < end) {
      final c = text.codeUnitAt(i);
      if (_blank(c)) {
        i++;
        continue;
      }
      final isWord = _wordUnit(c);
      var hash = 0x811c9dc5;
      if (isWord) {
        while (i < end && _wordUnit(text.codeUnitAt(i))) {
          hash = (hash ^ text.codeUnitAt(i)) * 0x01000193 & 0x7fffffff;
          i++;
        }
      } else {
        hash = (hash ^ c) * 0x01000193 & 0x7fffffff;
        i++;
      }
      _room(1);
      _grams[_used++] = hash;
      count++;
    }
    if (count >= 4) {
      _sort(at, _used);
      return;
    }
    // a short line: groups of three characters, salted apart from words
    _used = at;
    final length = end - start;
    if (length == 0) {
      return;
    }
    if (length < 3) {
      _room(1);
      _grams[_used++] = whole ^ 0x5bd1e995;
      return;
    }
    _room(length - 2);
    for (var g = start; g + 3 <= end; g++) {
      var hash = 0x9747b28c;
      for (var u = 0; u < 3; u++) {
        hash = (hash ^ text.codeUnitAt(g + u)) * 0x01000193 & 0x7fffffff;
      }
      _grams[_used++] = hash ^ 0x5bd1e995;
    }
    _sort(at, _used);
  }

  static bool _blank(int c) => c == 0x20 || c == 0x09 || c == 0x0d || c == 0x0a;

  static bool _wordUnit(int c) =>
      c >= 0x80 ||
      c == 0x5f ||
      (c >= 0x30 && c <= 0x39) ||
      ((c | 0x20) >= 0x61 && (c | 0x20) <= 0x7a);

  // an in-place sort of _grams[from, to)
  void _sort(int from, int to) {
    final a = _grams;
    // insertion sort for a short run, heap sort otherwise
    if (to - from <= 24) {
      for (var i = from + 1; i < to; i++) {
        final x = a[i];
        var j = i - 1;
        while (j >= from && a[j] > x) {
          a[j + 1] = a[j];
          j--;
        }
        a[j + 1] = x;
      }
      return;
    }
    final n = to - from;
    for (var i = n ~/ 2 - 1; i >= 0; i--) {
      _sift(from, i, n);
    }
    for (var end = n - 1; end > 0; end--) {
      final t = a[from];
      a[from] = a[from + end];
      a[from + end] = t;
      _sift(from, 0, end);
    }
  }

  void _sift(int base, int root, int n) {
    final a = _grams;
    var r = root;
    while (true) {
      var child = 2 * r + 1;
      if (child >= n) {
        return;
      }
      if (child + 1 < n && a[base + child] < a[base + child + 1]) {
        child++;
      }
      if (a[base + r] >= a[base + child]) {
        return;
      }
      final t = a[base + r];
      a[base + r] = a[base + child];
      a[base + child] = t;
      r = child;
    }
  }

  // line indices: 0..R-1 removed, R.. added
  double _sim(int x, int y) {
    final lx = _len[x];
    final ly = _len[y];
    final lo = lx < ly ? lx : ly;
    final hi = lx < ly ? ly : lx;
    if (lo * 3 < hi) {
      return 0;
    }
    if (hi == 0) {
      return 1;
    }
    final g = _grams;
    var i = _from[x];
    final ie = _to[x];
    var j = _from[y];
    final je = _to[y];
    final total = (ie - i) + (je - j);
    if (total == 0) {
      return 1;
    }
    var common = 0;
    while (i < ie && j < je) {
      final a = g[i];
      final b = g[j];
      if (a == b) {
        common++;
        i++;
        j++;
      } else if (a < b) {
        i++;
      } else {
        j++;
      }
    }
    return 2 * common / total;
  }

  // ------------------------------------------------------------ tables --

  void _tableOf(int cells) {
    if (_table.length < cells) {
      _table = Float32List(cells);
      growths++;
    }
  }

  void _addPair(int i, int j) {
    if (_pairCount * 2 + 2 > _pairs.length) {
      _pairs = Int32List(_pairs.length * 2)
        ..setRange(0, _pairCount * 2, _pairs);
      growths++;
    }
    _pairs[_pairCount * 2] = i;
    _pairs[_pairCount * 2 + 1] = j;
    _pairCount++;
  }

  /// Aligns removed lines [r0, r1) with added lines [a0, a1) by a table of
  /// all their pairs.
  void _exact(int r0, int r1, int a0, int a1) {
    final r = r1 - r0;
    final a = a1 - a0;
    if (r == 0 || a == 0) {
      return;
    }
    final w = a + 1;
    _tableOf((r + 1) * w);
    final t = _table;
    for (var j = 0; j <= a; j++) {
      t[j] = 0;
    }
    for (var i = 1; i <= r; i++) {
      t[i * w] = 0;
      for (var j = 1; j <= a; j++) {
        var best = t[(i - 1) * w + j];
        final left = t[i * w + j - 1];
        if (left > best) {
          best = left;
        }
        final s = _sim(r0 + i - 1, _removed + a0 + j - 1);
        if (s >= minSimilarity) {
          final diag = t[(i - 1) * w + j - 1] + s;
          if (diag > best) {
            best = diag;
          }
        }
        t[i * w + j] = best;
      }
    }
    // from the end back, so the pairs are found last first
    final base = _pairCount;
    var i = r;
    var j = a;
    while (i > 0 && j > 0) {
      final here = t[i * w + j];
      final s = _sim(r0 + i - 1, _removed + a0 + j - 1);
      if (s >= minSimilarity &&
          (t[(i - 1) * w + j - 1] + s - here).abs() < 1e-3) {
        _addPair(r0 + i - 1, a0 + j - 1);
        i--;
        j--;
      } else if (t[(i - 1) * w + j] == here) {
        i--;
      } else {
        j--;
      }
    }
    _reverse(base);
  }

  void _reverse(int base) {
    var lo = base;
    var hi = _pairCount - 1;
    while (lo < hi) {
      final i = _pairs[lo * 2];
      final j = _pairs[lo * 2 + 1];
      _pairs[lo * 2] = _pairs[hi * 2];
      _pairs[lo * 2 + 1] = _pairs[hi * 2 + 1];
      _pairs[hi * 2] = i;
      _pairs[hi * 2 + 1] = j;
      lo++;
      hi--;
    }
  }

  /// Aligns [r0, r1) with [a0, a1) in a band of half-width [half] about the
  /// diagonal: row i has the columns from i - half to i + half.
  void _band(int r0, int r1, int a0, int a1, int half) {
    final r = r1 - r0;
    final a = a1 - a0;
    final w = 2 * half + 1;
    _tableOf((r + 1) * w);
    final t = _table;
    const none = double.negativeInfinity;
    double at(int i, int j) {
      final d = j - i;
      return d < -half || d > half ? none : t[i * w + d + half];
    }

    for (var i = 0; i <= r; i++) {
      final lo = i - half < 0 ? 0 : i - half;
      final hi = i + half > a ? a : i + half;
      for (var j = lo; j <= hi; j++) {
        if (i == 0 || j == 0) {
          t[i * w + j - i + half] = 0;
          continue;
        }
        var best = at(i - 1, j);
        final left = at(i, j - 1);
        if (left > best) {
          best = left;
        }
        final s = _sim(r0 + i - 1, _removed + a0 + j - 1);
        if (s >= minSimilarity) {
          final diag = at(i - 1, j - 1) + s;
          if (diag > best) {
            best = diag;
          }
        }
        t[i * w + j - i + half] = best;
      }
    }
    final base = _pairCount;
    var i = r;
    var j = a;
    while (i > 0 && j > 0) {
      final here = at(i, j);
      final s = _sim(r0 + i - 1, _removed + a0 + j - 1);
      if (s >= minSimilarity && (at(i - 1, j - 1) + s - here).abs() < 1e-3) {
        _addPair(r0 + i - 1, a0 + j - 1);
        i--;
        j--;
      } else if (at(i - 1, j) == here) {
        i--;
      } else {
        j--;
      }
    }
    _reverse(base);
  }

  // ----------------------------------------------------------- anchors --

  // Cuts the change at the lines both sides have once and the same, in the
  // longest run of them in the same order, then aligns what is between.
  void _anchored() {
    final r = _removed;
    final a = _added;
    final once = <int, int>{};
    final dup = <int>{};
    for (var i = 0; i < r; i++) {
      final h = _whole[i];
      if (once.containsKey(h)) {
        dup.add(h);
      } else {
        once[h] = i;
      }
    }
    final addedOnce = <int, int>{};
    for (var j = 0; j < a; j++) {
      final h = _whole[r + j];
      if (addedOnce.containsKey(h)) {
        dup.add(h);
      } else {
        addedOnce[h] = j;
      }
    }
    // candidates in the order of the added lines
    final candR = <int>[];
    final candA = <int>[];
    for (var j = 0; j < a; j++) {
      final h = _whole[r + j];
      final i = once[h];
      if (i != null &&
          !dup.contains(h) &&
          _len[i] > 0 &&
          _sim(i, r + j) >= anchorSimilarity) {
        candR.add(i);
        candA.add(j);
      }
    }
    // the longest increasing run of removed lines (patience)
    final chain = _longestRun(candR);
    var r0 = 0;
    var a0 = 0;
    for (final k in chain) {
      _piece(r0, candR[k], a0, candA[k]);
      _addPair(candR[k], candA[k]);
      r0 = candR[k] + 1;
      a0 = candA[k] + 1;
    }
    _piece(r0, r, a0, a);
  }

  List<int> _longestRun(List<int> values) {
    final n = values.length;
    if (n == 0) {
      return const [];
    }
    // tails[k]: the index of the least value ending a run of length k + 1
    final tails = <int>[];
    final prev = List<int>.filled(n, -1);
    for (var i = 0; i < n; i++) {
      var lo = 0;
      var hi = tails.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (values[tails[mid]] < values[i]) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      if (lo > 0) {
        prev[i] = tails[lo - 1];
      }
      if (lo == tails.length) {
        tails.add(i);
      } else {
        tails[lo] = i;
      }
    }
    final out = List<int>.filled(tails.length, 0);
    var k = tails.last;
    for (var i = tails.length - 1; i >= 0; i--) {
      out[i] = k;
      k = prev[k];
    }
    return out;
  }

  void _piece(int r0, int r1, int a0, int a1) {
    final r = r1 - r0;
    final a = a1 - a0;
    if (r == 0 || a == 0) {
      return;
    }
    if (r * a <= exactCells) {
      exact++;
      _exact(r0, r1, a0, a1);
      return;
    }
    final diff = r > a ? r - a : a - r;
    final half = diff + 16 > 24 ? diff + 16 : 24;
    if ((r + 1) * (2 * half + 1) <= bandBudget) {
      banded++;
      _band(r0, r1, a0, a1, half);
    } else {
      positional++;
    }
  }

  // -------------------------------------------------------------- rows --

  /// The rows of the pairs found: between two pairs the lines that are
  /// left, side by side by place.
  Int32List _rows() {
    final r = _removed;
    final a = _added;
    var count = 0;
    var ri = 0;
    var ai = 0;
    for (var k = 0; k <= _pairCount; k++) {
      final pr = k < _pairCount ? _pairs[k * 2] : r;
      final pa = k < _pairCount ? _pairs[k * 2 + 1] : a;
      final gr = pr - ri;
      final ga = pa - ai;
      count += (gr > ga ? gr : ga) + (k < _pairCount ? 1 : 0);
      ri = pr + 1;
      ai = pa + 1;
    }
    final rows = Int32List(count * 2);
    var at = 0;
    ri = 0;
    ai = 0;
    for (var k = 0; k <= _pairCount; k++) {
      final pr = k < _pairCount ? _pairs[k * 2] : r;
      final pa = k < _pairCount ? _pairs[k * 2 + 1] : a;
      final gr = pr - ri;
      final ga = pa - ai;
      final n = gr > ga ? gr : ga;
      for (var g = 0; g < n; g++) {
        rows[at++] = g < gr ? ri + g : -1;
        rows[at++] = g < ga ? ai + g : -1;
      }
      if (k < _pairCount) {
        rows[at++] = pr;
        rows[at++] = pa;
      }
      ri = pr + 1;
      ai = pa + 1;
    }
    return rows;
  }
}
