/// Find in the scrollback: a search over the cells of the emulator's lines,
/// so a match is exact on wide glyphs and across soft wraps, with no DOM.
library;

import 'package:twk_core/twk_core.dart' show kCont;
import 'package:twk_term/emulator.dart';

import 'selection.dart';

/// What a search matches.
final class FindOptions {
  /// Options of a search: plain text, ignoring case, anywhere in a word.
  const FindOptions({
    this.caseSensitive = false,
    this.regex = false,
    this.wholeWord = false,
  });

  /// Whether case matters.
  final bool caseSensitive;

  /// Whether the query is a regular expression.
  final bool regex;

  /// Whether a match must not touch a letter, digit or underscore on either
  /// side.
  final bool wholeWord;

  @override
  bool operator ==(Object other) =>
      other is FindOptions &&
      other.caseSensitive == caseSensitive &&
      other.regex == regex &&
      other.wholeWord == wholeWord;

  @override
  int get hashCode => Object.hash(caseSensitive, regex, wholeWord);
}

/// A match: the cells from ([startRow], [startCol]) up to, not including,
/// ([endRow], [endCol]); the rows are absolute (see [CellPos]).
final class FindMatch {
  /// A match of the given cells.
  const FindMatch(this.startRow, this.startCol, this.endRow, this.endCol);

  /// The absolute row of the first cell.
  final int startRow;

  /// The column of the first cell.
  final int startCol;

  /// The absolute row of the last cell.
  final int endRow;

  /// The column after the last cell (a wide glyph's two count).
  final int endCol;

  /// The runs of the match in the viewport of [rows] rows whose top row is
  /// the absolute row [topRow], clipped to [columns].
  List<CellSpan> spans(int topRow, int rows, int columns) {
    final out = <CellSpan>[];
    for (var r = startRow; r <= endRow; r++) {
      final y = r - topRow;
      if (y < 0 || y >= rows) {
        continue;
      }
      final x0 = r == startRow ? startCol : 0;
      var x1 = r == endRow ? endCol : columns;
      x1 = x1 > columns ? columns : x1;
      if (x0 < x1) {
        out.add((y: y, x0: x0, x1: x1));
      }
    }
    return out;
  }

  @override
  bool operator ==(Object other) =>
      other is FindMatch &&
      other.startRow == startRow &&
      other.startCol == startCol &&
      other.endRow == endRow &&
      other.endCol == endCol;

  @override
  int get hashCode => Object.hash(startRow, startCol, endRow, endCol);

  @override
  String toString() => 'Match($startRow:$startCol-$endRow:$endCol)';
}

/// The most matches a search returns: the rest are not looked for.
const maxFindMatches = 10000;

/// Searches the lines of [emulator], the scrollback and the screen (the
/// screen alone on the alternate one).
///
/// A line of text is the rows a soft wrap joins, its cells' text with the
/// blanks at its end dropped; a match may run across the wraps.
List<FindMatch> findInScrollback(
  TerminalEmulator emulator,
  String query, {
  FindOptions options = const FindOptions(),
  int limit = maxFindMatches,
}) {
  if (query.isEmpty) {
    return const [];
  }
  final RegExp pattern;
  try {
    pattern = RegExp(
      options.regex ? query : RegExp.escape(query),
      caseSensitive: options.caseSensitive,
      unicode: true,
    );
  } on FormatException {
    return const [];
  }
  final matches = <FindMatch>[];
  final first = emulator.alternateScreen
      ? emulator.screenAbsoluteRow
      : emulator.firstAbsoluteRow;
  final last = emulator.screenAbsoluteRow + emulator.height - 1;
  var row = first;
  // the cell of each UTF-16 unit of the text being built
  final rows = <int>[];
  final cols = <int>[];
  final widths = <int>[];
  while (row <= last && matches.length < limit) {
    final text = StringBuffer();
    rows.clear();
    cols.clear();
    widths.clear();
    var r = row;
    while (true) {
      final line = emulator.lineAtAbsolute(r);
      if (line == null) {
        break;
      }
      var end = line.width;
      if (!line.wrapped) {
        while (end > 0 && _blank(emulator, line, end - 1)) {
          end--;
        }
      }
      for (var x = 0; x < end; x++) {
        final word = line.words[x];
        if ((word & kCont) != 0) {
          continue;
        }
        final s = _blank(emulator, line, x)
            ? ' '
            : emulator.glyphs.stringOf(word);
        final w = x + 1 < line.width && (line.words[x + 1] & kCont) != 0
            ? 2
            : 1;
        text.write(s);
        for (var i = 0; i < s.length; i++) {
          rows.add(r);
          cols.add(x);
          widths.add(w);
        }
      }
      if (!line.wrapped || r >= last) {
        break;
      }
      r++;
    }
    row = r + 1;
    final s = text.toString();
    for (final m in pattern.allMatches(s)) {
      if (m.end == m.start) {
        continue;
      }
      if (options.wholeWord && !_wholeWord(s, m.start, m.end)) {
        continue;
      }
      final e = m.end - 1;
      matches.add(
        FindMatch(rows[m.start], cols[m.start], rows[e], cols[e] + widths[e]),
      );
      if (matches.length >= limit) {
        break;
      }
    }
  }
  return matches;
}

bool _blank(TerminalEmulator em, TerminalLine line, int x) {
  final g = line.words[x] & 0xFFFFFF;
  return g == 0 || g == 0x20;
}

bool _word(int unit) =>
    unit == 0x5F ||
    (unit >= 0x30 && unit <= 0x39) ||
    (unit >= 0x41 && unit <= 0x5A) ||
    (unit >= 0x61 && unit <= 0x7A) ||
    unit > 0x7F && unit != 0xA0;

bool _wholeWord(String s, int start, int end) =>
    (start == 0 || !_word(s.codeUnitAt(start - 1))) &&
    (end == s.length || !_word(s.codeUnitAt(end)));

/// A search kept up to date: the matches of [query], the current one and
/// the move between them.
final class FindSession {
  /// A search of [emulator].
  FindSession(this.emulator);

  /// The emulator searched.
  final TerminalEmulator emulator;

  var _query = '';
  var _options = const FindOptions();
  var _matches = const <FindMatch>[];
  var _current = -1;

  /// What is searched for ('' for nothing).
  String get query => _query;

  /// How it is matched.
  FindOptions get options => _options;

  /// Every match, in reading order.
  List<FindMatch> get matches => _matches;

  /// The index of the current match, -1 where there is none.
  int get currentIndex => _current;

  /// The current match, null where there is none.
  FindMatch? get current => _current < 0 ? null : _matches[_current];

  /// Whether a search is on.
  bool get active => _query.isNotEmpty;

  /// Searches for [query] and makes the last match, the newest, the current:
  /// a terminal's find starts from the end.
  FindMatch? search(
    String query, {
    FindOptions options = const FindOptions(),
  }) {
    _query = query;
    _options = options;
    _matches = findInScrollback(emulator, query, options: options);
    _current = _matches.isEmpty ? -1 : _matches.length - 1;
    return current;
  }

  /// Searches again as the lines are now (output came), keeping the current
  /// match where it still is one, else the nearest after it.
  void refresh() {
    if (!active) {
      return;
    }
    final was = current;
    _matches = findInScrollback(emulator, _query, options: _options);
    if (_matches.isEmpty) {
      _current = -1;
      return;
    }
    if (was != null) {
      final i = _matches.indexOf(was);
      if (i >= 0) {
        _current = i;
        return;
      }
      final next = _matches.indexWhere((m) => m.startRow >= was.startRow);
      _current = next >= 0 ? next : _matches.length - 1;
      return;
    }
    _current = _matches.length - 1;
  }

  /// Moves to the next match, the first after the last.
  FindMatch? next() {
    if (_matches.isEmpty) {
      return null;
    }
    _current = (_current + 1) % _matches.length;
    return current;
  }

  /// Moves to the previous match, the last before the first.
  FindMatch? previous() {
    if (_matches.isEmpty) {
      return null;
    }
    _current = (_current - 1 + _matches.length) % _matches.length;
    return current;
  }

  /// Ends the search.
  void clear() {
    _query = '';
    _matches = const [];
    _current = -1;
  }
}
