/// The words a changed line changed: [changedWords].
library;

import 'dart:typed_data';

import 'package:twk/twk.dart' show ClusterScan, TextSegmenter;

/// Where two versions of a line differ, word by word: the ranges of code
/// units, (start, end) in order, of [before] and of [after] that the
/// fewest words removed and added take out of one and put into the other.
///
/// The characters the two lines start and end with alike are left out first
/// (cut back to the start of a word and to a grapheme boundary, so that a
/// word or a cluster is never half of what is compared). The rest is split
/// into words by the grapheme clusters of a [TextSegmenter]: a run of
/// letters, digits and `_` (any character outside ASCII counting as a
/// letter, except CJK characters, kana, general/fullwidth punctuation and
/// emoji, each a word of its own), a run of blanks, or any other cluster
/// alone, so that a ZWJ emoji, a flag or a letter with combining marks is
/// never cut. The words are kept as offsets, lengths and hashes in typed
/// lists, no string made for one, and compared by a diff that gives up
/// after 64 words changed.
///
/// Null when the lines have too little in common for the ranges to help:
/// when the characters other than blanks the two keep are fewer than 40 %
/// of those they have. Null too when what is left after the common start
/// and end is more than 4096 code units, or more than 512 words, in either
/// line, or needs more than 64 words changed: such a line is shown changed
/// whole instead. The last 128 pairs asked for are kept.
(List<(int, int)>, List<(int, int)>)? changedWords(
  String before,
  String after,
) {
  final key = (before, after);
  final kept = _cache.remove(key);
  if (kept != null) {
    _cache[key] = kept;
    return kept.$1;
  }
  final result = _changedWords(before, after);
  // a pair too long to be diffed is cheap to refuse again
  _cache[key] = (result,);
  if (_cache.length > _cacheSize) {
    _cache.remove(_cache.keys.first);
  }
  return result;
}

const _cacheSize = 128;
final _cache = <(String, String), (_Words?,)>{};

typedef _Words = (List<(int, int)>, List<(int, int)>);

/// The most code units of what two lines do not share, each, to be diffed.
const _maxUnits = 4096;

/// The most words of what two lines do not share, each, to be diffed.
const _maxTokens = 512;

/// The most words changed a diff of two lines looks for.
const _maxCost = 64;

final _words = _WordDiff();

_Words? _changedWords(
  String before,
  String after,
) {
  final lenB = before.length;
  final lenA = after.length;
  var most = lenB < lenA ? lenB : lenA;
  var p = 0;
  while (p < most && before.codeUnitAt(p) == after.codeUnitAt(p)) {
    p++;
  }
  p = _cutStart(before, after, p);
  most -= p;
  var q = 0;
  while (q < most &&
      before.codeUnitAt(lenB - 1 - q) == after.codeUnitAt(lenA - 1 - q)) {
    q++;
  }
  q = _cutEnd(before, after, q, p);
  if (lenB - p - q > _maxUnits || lenA - p - q > _maxUnits) {
    return null;
  }
  final w = _words;
  if (!w.tokenize(before, p, lenB - q, first: true) ||
      !w.tokenize(after, p, lenA - q, first: false)) {
    return null;
  }
  if (!w.diff()) {
    return null;
  }
  final rangesBefore = <(int, int)>[];
  final rangesAfter = <(int, int)>[];
  // the characters other than blanks each line has, and those of them it
  // changes
  var changed = 0;
  for (var k = 0; k < w.regions; k++) {
    final os = w.region[k * 4];
    final oe = w.region[k * 4 + 1];
    final ns = w.region[k * 4 + 2];
    final ne = w.region[k * 4 + 3];
    if (oe > os) {
      final range = (
        p + w.offsetsB[os * 3],
        p + w.offsetsB[(oe - 1) * 3] + w.offsetsB[(oe - 1) * 3 + 1],
      );
      rangesBefore.add(range);
      changed += _filled(before, range);
    }
    if (ne > ns) {
      final range = (
        p + w.offsetsA[ns * 3],
        p + w.offsetsA[(ne - 1) * 3] + w.offsetsA[(ne - 1) * 3 + 1],
      );
      rangesAfter.add(range);
      changed += _filled(after, range);
    }
  }
  final filled =
      _filled(before, (0, before.length)) + _filled(after, (0, after.length));
  // kept / filled < 40 %
  if (filled > 0 && (filled - changed) * 5 < filled * 2) {
    return null;
  }
  return (rangesBefore, rangesAfter);
}

// ------------------------------------------------------------- cutting --

/// Whether a code unit may be part of a cluster of more than itself, or of
/// a word of other characters: anything from the combining marks up.
bool _risky(int unit) => unit >= 0x300;

// the least boundary of the clusters of a string at or after the place
// `_boundary` was asked for
var _after = 0;
final _scan = ClusterScan();
final _segmenter = TextSegmenter();

/// The greatest boundary of the clusters of [s] at or before [at]; the
/// least at or after it is left in `_after`.

int _boundary(String s, int at) {
  if (at <= 0) {
    _after = 0;
    return 0;
  }
  if (at >= s.length) {
    _after = s.length;
    return s.length;
  }
  // a safe start: a place with no unit that could join to either side
  var from = at;
  while (from > 0 &&
      (_risky(s.codeUnitAt(from - 1)) || _risky(s.codeUnitAt(from)))) {
    from--;
  }
  var i = from;
  while (i < s.length) {
    _segmenter.scan(s, i, _scan);
    final end = _scan.end;
    if (end > at) {
      _after = i == at ? at : end;
      return i;
    }
    i = end;
    if (i == at) {
      _after = at;
      return at;
    }
  }
  _after = s.length;
  return s.length;
}

/// Whether the units at [i] - 1 and [i] of [s] are of one run of letters
/// or of blanks.
bool _joined(String s, int i) {
  if (i <= 0 || i >= s.length) {
    return false;
  }
  final k = _kindOf(s.codeUnitAt(i - 1));
  return k != _other && k == _kindOf(s.codeUnitAt(i));
}

/// [start], the length of the start two lines share, cut back to where a word
/// and a cluster of both lines begin.
int _cutStart(String a, String b, int start) {
  var p = start;
  while (true) {
    final before = p;
    p = _boundary(a, p);
    p = _boundary(b, p);
    while (p > 0 && (_joined(a, p) || _joined(b, p))) {
      p--;
    }
    if (p == before) {
      return p;
    }
  }
}

/// [shared], the length of the end two lines share, cut back so that what
/// is kept starts at a word and a cluster of both lines, never before [p].
int _cutEnd(String a, String b, int shared, int p) {
  var q = shared;
  final room = (a.length < b.length ? a.length : b.length) - p;
  while (true) {
    final before = q;
    _boundary(a, a.length - q);
    q = a.length - _after;
    _boundary(b, b.length - q);
    q = b.length - _after;
    while (q > 0 && (_joined(a, a.length - q) || _joined(b, b.length - q))) {
      q--;
    }
    // the kept ends must not overlap the kept starts
    if (q > room) {
      q = room;
    }
    if (q == before) {
      return q;
    }
  }
}

// ------------------------------------------------------------ the diff --

/// The words of two lines in typed lists, and the diff of them.
final class _WordDiff {
  // offset, length and hash of each word
  final offsetsB = Int32List(3 * (_maxTokens + 1));
  final offsetsA = Int32List(3 * (_maxTokens + 1));
  var _countB = 0;
  var _countA = 0;
  var _textB = '';
  var _textA = '';
  var _baseB = 0;
  var _baseA = 0;

  // the Myers state of each cost, and the words marked
  final _v = Int32List(2 * _maxCost + 3);
  final _trace = Int32List((_maxCost + 1) * (2 * _maxCost + 3));
  final _delOld = Uint8List(_maxTokens + 1);
  final _insNew = Uint8List(_maxTokens + 1);

  /// The changed regions, four words each: old start and end, new start and
  /// end.
  final region = Int32List(4 * (_maxCost + 2));
  var regions = 0;

  /// The words of [s] from [from] to [to], as offsets from [from]; false
  /// for more than [_maxTokens].
  bool tokenize(String s, int from, int to, {required bool first}) {
    final out = first ? offsetsB : offsetsA;
    var n = 0;
    var i = from;
    var kind = -1;
    var start = 0;
    var hash = 0;
    void close(int end) {
      out[n * 3] = start - from;
      out[n * 3 + 1] = end - start;
      out[n * 3 + 2] = hash;
      n++;
    }

    while (i < to) {
      _segmenter.scan(s, i, _scan);
      final end = _scan.end < to ? _scan.end : to;
      final cp = _scan.first;
      final k = cp > 0xFFFF ? _other : _kindOf(cp);
      if (k == kind && k != _other) {
        for (var u = i; u < end; u++) {
          hash = (hash ^ s.codeUnitAt(u)) * 0x01000193 & 0x7fffffff;
        }
      } else {
        if (kind >= 0) {
          close(i);
        }
        if (n >= _maxTokens) {
          return false;
        }
        kind = k;
        start = i;
        hash = 0x811c9dc5;
        for (var u = i; u < end; u++) {
          hash = (hash ^ s.codeUnitAt(u)) * 0x01000193 & 0x7fffffff;
        }
      }
      i = end;
    }
    if (kind >= 0) {
      close(i);
    }
    if (first) {
      _countB = n;
      _textB = s;
      _baseB = from;
    } else {
      _countA = n;
      _textA = s;
      _baseA = from;
    }
    return true;
  }

  bool _same(int x, int y) {
    if (offsetsB[x * 3 + 2] != offsetsA[y * 3 + 2]) {
      return false;
    }
    final len = offsetsB[x * 3 + 1];
    if (len != offsetsA[y * 3 + 1]) {
      return false;
    }
    final ob = _baseB + offsetsB[x * 3];
    final oa = _baseA + offsetsA[y * 3];
    for (var u = 0; u < len; u++) {
      if (_textB.codeUnitAt(ob + u) != _textA.codeUnitAt(oa + u)) {
        return false;
      }
    }
    return true;
  }

  /// Diffs the words; false when it takes more than [_maxCost] changed.
  bool diff() {
    final n = _countB;
    final m = _countA;
    const off = _maxCost;
    const width = 2 * _maxCost + 3;
    _v[off + 1] = 0;
    var found = -1;
    for (var d = 0; d <= _maxCost && found < 0; d++) {
      for (var k = -d; k <= d; k += 2) {
        final idx = k + off;
        int x;
        if (k == -d || (k != d && _v[idx - 1] < _v[idx + 1])) {
          x = _v[idx + 1];
        } else {
          x = _v[idx - 1] + 1;
        }
        var y = x - k;
        while (x < n && y < m && _same(x, y)) {
          x++;
          y++;
        }
        _v[idx] = x;
        if (x >= n && y >= m) {
          found = d;
          break;
        }
      }
      _trace.setRange(d * width, (d + 1) * width, _v);
    }
    if (found < 0) {
      return false;
    }
    _delOld.fillRange(0, n, 0);
    _insNew.fillRange(0, m, 0);
    var x = n;
    var y = m;
    for (var d = found; d > 0; d--) {
      final base = (d - 1) * width;
      final k = x - y;
      final int prevK;
      if (k == -d ||
          (k != d && _trace[base + k - 1 + off] < _trace[base + k + 1 + off])) {
        prevK = k + 1;
      } else {
        prevK = k - 1;
      }
      final prevX = _trace[base + prevK + off];
      final prevY = prevX - prevK;
      while (x > prevX && y > prevY) {
        x--;
        y--;
      }
      if (prevK == k + 1) {
        // a word of the new line put in
        _insNew[prevY] = 1;
      } else {
        _delOld[prevX] = 1;
      }
      x = prevX;
      y = prevY;
    }
    regions = 0;
    var i = 0;
    var j = 0;
    while (i < n || j < m) {
      final marked = (i < n && _delOld[i] == 1) || (j < m && _insNew[j] == 1);
      if (!marked) {
        i++;
        j++;
        continue;
      }
      final os = i;
      final ns = j;
      while ((i < n && _delOld[i] == 1) || (j < m && _insNew[j] == 1)) {
        if (i < n && _delOld[i] == 1) {
          i++;
        }
        if (j < m && _insNew[j] == 1) {
          j++;
        }
      }
      region[regions * 4] = os;
      region[regions * 4 + 1] = i;
      region[regions * 4 + 2] = ns;
      region[regions * 4 + 3] = j;
      regions++;
    }
    return true;
  }
}

/// How many code units of [range] of [line] are not blanks.
int _filled(String line, (int, int) range) {
  var count = 0;
  for (var i = range.$1; i < range.$2; i++) {
    if (_kindOf(line.codeUnitAt(i)) != _blank) {
      count++;
    }
  }
  return count;
}

const _letter = 0;
const _blank = 1;
const _other = 2;

/// Whether [unit] is a CJK/kana ideograph, non-ASCII punctuation, or UTF-16
/// surrogate that should form its own token rather than joining a word.
bool _isSeparate(int unit) =>
    (unit >= 0x2000 && unit <= 0x206F) ||
    (unit >= 0x3000 && unit <= 0x30FF) ||
    (unit >= 0x31F0 && unit <= 0x31FF) ||
    (unit >= 0x3400 && unit <= 0x4DBF) ||
    (unit >= 0x4E00 && unit <= 0x9FFF) ||
    (unit >= 0xD800 && unit <= 0xDFFF) ||
    (unit >= 0xF900 && unit <= 0xFAFF) ||
    (unit >= 0xFF00 && unit <= 0xFF9F) ||
    (unit >= 0xFFE0 && unit <= 0xFFEF);

/// Whether [unit] is part of a word of letters, of blanks, or neither.
int _kindOf(int unit) {
  if (unit == 0x20 || unit == 0x09) {
    return _blank;
  }
  if (_isSeparate(unit)) {
    return _other;
  }
  if (unit >= 0x80 ||
      unit == 0x5F ||
      (unit >= 0x30 && unit <= 0x39) ||
      ((unit | 0x20) >= 0x61 && (unit | 0x20) <= 0x7A)) {
    return _letter;
  }
  return _other;
}
