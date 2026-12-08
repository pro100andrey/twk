import 'dart:typed_data';

/// Where the matches of a search are written, with no object for one.
abstract interface class MatchSink {
  /// A match of [utf16Length] code units from [utf16Start] in the pane
  /// [paneId] of the item [itemIndex].
  void add(int itemIndex, int paneId, int utf16Start, int utf16Length);
}

/// A [MatchSink] that keeps the matches as four words each, `[item, pane,
/// start, length]`, in a list that grows by doubling.
final class MatchBuffer implements MatchSink {
  /// An empty buffer with room for [initialCapacity] matches.
  MatchBuffer({int initialCapacity = 64})
    : _data = Uint32List((initialCapacity < 1 ? 1 : initialCapacity) * 4);

  Uint32List _data;
  var _length = 0;

  /// How many matches it holds.
  int get length => _length;

  /// How many it has room for before it grows.
  int get capacity => _data.length ~/ 4;

  /// The words of the matches: four to a match, [length] of them used.
  Uint32List get data => _data;

  /// The item of the match [i].
  int itemAt(int i) => _data[i * 4];

  /// The pane of the match [i].
  int paneAt(int i) => _data[i * 4 + 1];

  /// Where the match [i] starts.
  int startAt(int i) => _data[i * 4 + 2];

  /// How long the match [i] is.
  int lengthAt(int i) => _data[i * 4 + 3];

  @override
  void add(int itemIndex, int paneId, int utf16Start, int utf16Length) {
    if (_length * 4 == _data.length) {
      _data = Uint32List(_data.length * 2)..setRange(0, _data.length, _data);
    }
    final at = _length * 4;
    _data[at] = itemIndex;
    _data[at + 1] = paneId;
    _data[at + 2] = utf16Start;
    _data[at + 3] = utf16Length;
    _length++;
  }

  /// Forgets the matches, keeping the room.
  void clear() => _length = 0;

  /// Keeps the first [length] matches only.
  void truncate(int length) {
    RangeError.checkValueInInterval(length, 0, _length, 'length');
    _length = length;
  }
}

/// How the text of a search is compared with a document's.
enum SearchMode {
  /// Case-insensitive, unless the pattern has an upper-case letter.
  smartcase,

  /// Letters of the case the pattern has.
  caseSensitive,

  /// Letters of either case.
  caseInsensitive,

  /// A regular expression (the scan of it is the search's own).
  regex,
}

/// What is searched for.
final class DocSearchQuery {
  /// A search for [pattern] in [mode].
  const DocSearchQuery(this.pattern, {this.mode = SearchMode.smartcase});

  /// The search for nothing.
  static const empty = DocSearchQuery('');

  /// The text (or the expression of [SearchMode.regex]).
  final String pattern;

  /// How it is compared.
  final SearchMode mode;

  /// Whether it matches nothing.
  bool get isEmpty => pattern.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is DocSearchQuery && other.pattern == pattern && other.mode == mode;

  @override
  int get hashCode => Object.hash(pattern, mode);

  @override
  String toString() => 'DocSearchQuery($pattern, $mode)';
}

/// A [DocSearchQuery] ready to scan texts with: made once for a search,
/// used for every item.
final class DocSearchMatcher {
  /// The matcher of [query].
  DocSearchMatcher(DocSearchQuery query) : this._(query, _isSensitive(query));

  DocSearchMatcher._(this.query, this.caseSensitive)
    : isRegex = query.mode == SearchMode.regex,
      _needle = caseSensitive ? query.pattern : _fold(query.pattern);

  /// What it was made of.
  final DocSearchQuery query;

  /// Whether it is a regular expression, which [scan] does not handle.
  final bool isRegex;

  /// Whether the case of letters counts, as [DocSearchQuery.mode] and the
  /// pattern say.
  final bool caseSensitive;

  final String _needle;

  /// Writes the matches of the pattern in [text] to [out], as the pane
  /// [paneId] of the item [itemIndex], in order and not overlapping.
  void scan(String text, int itemIndex, int paneId, MatchSink out) {
    if (isRegex) {
      throw UnsupportedError('a regular expression is scanned by the search');
    }
    final n = _needle.length;
    if (n == 0) {
      return;
    }
    var from = 0;
    if (caseSensitive) {
      while (true) {
        final at = text.indexOf(_needle, from);
        if (at < 0) {
          return;
        }
        out.add(itemIndex, paneId, at, n);
        from = at + n;
      }
    }
    final first = _needle.codeUnitAt(0);
    final last = text.length - n;
    var i = 0;
    while (i <= last) {
      if (_foldUnit(text.codeUnitAt(i)) != first) {
        i++;
        continue;
      }
      var k = 1;
      while (k < n &&
          _foldUnit(text.codeUnitAt(i + k)) == _needle.codeUnitAt(k)) {
        k++;
      }
      if (k == n) {
        out.add(itemIndex, paneId, i, n);
        i += n;
      } else {
        i++;
      }
    }
  }
}

bool _hasUpper(String s) {
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c < 0x80) {
      if (c >= 0x41 && c <= 0x5A) {
        return true;
      }
    } else {
      final ch = String.fromCharCode(c);
      if (ch.toLowerCase() != ch) {
        return true;
      }
    }
  }
  return false;
}

/// [c] in lower case, where that is one code unit; else [c].
int _foldUnit(int c) {
  if (c < 0x80) {
    return c >= 0x41 && c <= 0x5A ? c + 0x20 : c;
  }
  final lower = String.fromCharCode(c).toLowerCase();
  return lower.length == 1 ? lower.codeUnitAt(0) : c;
}

String _fold(String s) {
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    out.writeCharCode(_foldUnit(s.codeUnitAt(i)));
  }
  return out.toString();
}

bool _isSensitive(DocSearchQuery q) => switch (q.mode) {
  SearchMode.caseSensitive => true,
  SearchMode.smartcase => _hasUpper(q.pattern),
  SearchMode.caseInsensitive || SearchMode.regex => false,
};
