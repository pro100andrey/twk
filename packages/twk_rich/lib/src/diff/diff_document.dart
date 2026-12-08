/// The rows of a [DiffView] as a document of a viewport.
///
/// @docImport 'diff_view.dart';
library;

import 'dart:math' as math;

import 'package:twk/twk.dart';

import '../document/document.dart';
import '../highlight/highlight.dart';
import 'diff_theme.dart';
import 'diff_view.dart' show DiffLayout;
import 'model.dart';
import 'words.dart';

/// What a line of a diff is known by: its file, its hunk, and its place in
/// the hunk.
typedef DiffLineId = (int, int, int);

/// The pane of the old side of a row, side by side.
const _oldPane = 0;

/// The pane of the new side of a row, side by side.
const _newPane = 1;

/// The pane that stands for the side a row has no line in (and the
/// separator beside it): no text, never copied.
const _blankPane = 2;

/// What the items are made with.
final class DiffPaint {
  /// A paint of [theme] and [syntax].
  const DiffPaint({
    required this.theme,
    required this.syntax,
    required this.tabWidth,
    required this.wrap,
    required this.glyphs,
    required this.marks,
    required this.segmenter,
  });

  /// The styles of the parts.
  final DiffTheme theme;

  /// The colors of the code.
  final SyntaxTheme syntax;

  /// Columns between tab stops.
  final int tabWidth;

  /// How a line breaks.
  final TextWrap wrap;

  /// The glyphs of the theme.
  final Glyphs glyphs;

  /// The marks of the theme as the terminal draws them.
  final ThemeMarks marks;

  /// What measures the columns of a text.
  final TextSegmenter segmenter;
}

/// The rows of a diff in a layout, one item for each: the name of a file,
/// the unchanged lines left out before a hunk, and a line (unified) or a
/// line on each side (side by side). Built into items only while they are
/// in view; each side of a file lexed as one source, as far as the rows
/// shown need.
final class DiffRowDocument extends RichDocument {
  /// An empty document.
  DiffRowDocument();

  final _log = DocChangeLog(capacity: 16);
  var _rows = const <_Row>[];
  Map<Object, int>? _index;
  Map<DiffLineId, int>? _lines;

  Diff? _diff;
  Language? _language;
  var _sideBySide = false;
  Object? _madeWith;
  late DiffPaint _paint;

  /// The digits of the largest line number.
  var _digits = 1;
  var _hunkStarts = const <int>[];
  var _fileStarts = const <int>[];
  var _expandable = false;

  /// The row each hunk starts at: the row of the lines left out before it,
  /// or its first line.
  List<int> get hunkStarts => _hunkStarts;

  /// The row each file starts at: the row that names it, or its first.
  List<int> get fileStarts => _fileStarts;

  /// Whether a row of lines left out has the lines it stands for (the diff
  /// was found between two texts).
  bool get canExpandGap => _expandable;

  /// Makes the rows of [diff] in [layout]; the items are made again when
  /// [madeWith] is not what the last call had.
  void update(
    Diff diff, {
    required DiffLayout layout,
    required Language? language,
    required DiffPaint paint,
    required Object madeWith,
  }) {
    final sideBySide = layout == DiffLayout.sideBySide;
    final relay =
        !identical(diff, _diff) ||
        sideBySide != _sideBySide ||
        !identical(language, _language);
    final repaint = madeWith != _madeWith;
    _paint = paint;
    _madeWith = madeWith;
    if (relay) {
      _diff = diff;
      _language = language;
      _sideBySide = sideBySide;
      _layOut(diff, sideBySide, language);
    }
    if (relay || repaint) {
      _index = null;
      _lines = null;
      _log.reset();
      notifyListeners();
    }
  }

  /// The row that has the line [id], null for none.
  int? indexOfLine(DiffLineId id) {
    final lines = _lines ??= _lineIndex();
    return lines[id];
  }

  Map<DiffLineId, int> _lineIndex() {
    final lines = <DiffLineId, int>{};
    for (var i = 0; i < _rows.length; i++) {
      for (final id in _rows[i].lineIds) {
        lines[id] = i;
      }
    }
    return lines;
  }

  /// What row [index] is known by in any layout: a line of it, or the key
  /// of a row that names a file or leaves lines out.
  Object anchorOf(int index) {
    final row = _rows[index];
    final ids = row.lineIds;
    return ids.isEmpty ? row.key : ids.first;
  }

  /// The row [anchor] ([anchorOf]) is in, null for none.
  int? indexOfAnchor(Object anchor) =>
      anchor is DiffLineId ? indexOfLine(anchor) : indexOfKey(anchor);

  // ------------------------------------------------------------ rows --

  void _layOut(Diff diff, bool sideBySide, Language? given) {
    final rows = <_Row>[];
    final hunkStarts = <int>[];
    final fileStarts = <int>[];
    var largest = 1;
    var expandable = false;
    for (var fi = 0; fi < diff.files.length; fi++) {
      final file = diff.files[fi];
      final language = given ?? _languageOf(file.path);
      final oldWhole = file.oldLines;
      final newWhole = file.newLines;
      var old = _Side(language, oldWhole ?? []);
      var now = _Side(language, newWhole ?? []);
      // where a line is in the lines of its side
      int oldIndex(_Side side, DiffLine line) {
        if (oldWhole != null) {
          return line.oldNumber! - 1;
        }
        side.lines.add(line.text);
        return side.lines.length - 1;
      }

      int newIndex(_Side side, DiffLine line) {
        if (newWhole != null) {
          return line.newNumber! - 1;
        }
        side.lines.add(line.text);
        return side.lines.length - 1;
      }

      fileStarts.add(rows.length);
      if (file.path != null) {
        rows.add(_FileRow(('file', fi), file));
      }
      // the numbers of the lines after those shown so far
      var nextOld = 1;
      var nextNew = 1;
      for (var hi = 0; hi < file.hunks.length; hi++) {
        final hunk = file.hunks[hi];
        final lines = hunk.lines;
        assert(_countsMatch(hunk), _countsMessage(file, hunk));
        if (lines.isEmpty) {
          continue;
        }
        final first = lines.first;
        final gap = switch (first.oldNumber) {
          final number? => number - nextOld,
          null => first.newNumber! - nextNew,
        };
        hunkStarts.add(rows.length);
        if (gap > 0) {
          rows.add(_GapRow(('gap', fi, hi), gap, hunk.section));
          expandable = expandable || oldWhole != null;
          // Disjoint hunks of a parsed diff lack the lines between them, so
          // unclosed strings or block comments in one hunk do not bleed into
          // the next.
          if (oldWhole == null && old.lines.isNotEmpty) {
            old = _Side(language, []);
          }
          if (newWhole == null && now.lines.isNotEmpty) {
            now = _Side(language, []);
          }
        }
        nextOld += gap;
        nextNew += gap;
        for (var k = 0; k < lines.length;) {
          final line = lines[k];
          if (line.kind == DiffLineKind.context) {
            final o = oldIndex(old, line);
            final n = newIndex(now, line);
            final id = (fi, hi, k);
            rows.add(
              sideBySide
                  ? _PairRow(
                      id,
                      _Half(line, old, o, id),
                      _Half(line, now, n, id),
                      null,
                    )
                  : _LineRow(id, _Half(line, now, n, id), null),
            );
            k++;
            continue;
          }
          // a run of lines removed and added, each removed line paired
          // with the added line in its place
          final removed = <_Half>[];
          final added = <_Half>[];
          final unified = <_Half>[];
          for (
            ;
            k < lines.length && lines[k].kind != DiffLineKind.context;
            k++
          ) {
            final line = lines[k];
            final id = (fi, hi, k);
            final half = line.kind == DiffLineKind.removed
                ? _Half(line, old, oldIndex(old, line), id)
                : _Half(line, now, newIndex(now, line), id);
            (line.kind == DiffLineKind.removed ? removed : added).add(half);
            unified.add(half);
          }
          final pairs = [
            for (var i = 0; i < math.min(removed.length, added.length); i++)
              _Pair(removed[i].line.text, added[i].line.text),
          ];
          if (sideBySide) {
            for (var i = 0; i < math.max(removed.length, added.length); i++) {
              final left = i < removed.length ? removed[i] : null;
              final right = i < added.length ? added[i] : null;
              rows.add(
                _PairRow(
                  (left ?? right)!.id,
                  left,
                  right,
                  i < pairs.length ? pairs[i] : null,
                ),
              );
            }
          } else {
            // the how-manyth line removed or added each is
            var r = 0;
            var a = 0;
            for (final half in unified) {
              final i = half.line.kind == DiffLineKind.removed ? r++ : a++;
              rows.add(
                _LineRow(half.id, half, i < pairs.length ? pairs[i] : null),
              );
            }
          }
        }
        for (final line in lines) {
          if (line.oldNumber case final number?) {
            nextOld = number + 1;
            largest = math.max(largest, number);
          }
          if (line.newNumber case final number?) {
            nextNew = number + 1;
            largest = math.max(largest, number);
          }
        }
      }
      if (oldWhole != null && oldWhole.length >= nextOld) {
        rows.add(_GapRow(('gap', fi, -1), oldWhole.length + 1 - nextOld, ''));
        expandable = true;
      }
      if (fileStarts.last == rows.length) {
        // a file with no row at all has no start
        fileStarts.removeLast();
      }
    }
    _rows = rows;
    _digits = '$largest'.length;
    _hunkStarts = hunkStarts;
    _fileStarts = fileStarts;
    _expandable = expandable;
  }

  // ------------------------------------------------------- RichDocument --

  @override
  int get itemCount => _rows.length;

  @override
  int get version => _log.version;

  @override
  List<DocChange>? changesSince(int sinceVersion) => _log.since(sinceVersion);

  @override
  DocItemKey keyAt(int index) => _rows[index].key;

  @override
  int? indexOfKey(DocItemKey key) {
    final index = _index ??= {
      for (var i = 0; i < _rows.length; i++) _rows[i].key: i,
    };
    return index[key];
  }

  @override
  int estimateHeight(int index, int width) {
    if (_paint.wrap == TextWrap.none) {
      return 1;
    }
    final row = _rows[index];
    final gutter = _digits + 3;
    switch (row) {
      case _FileRow() || _GapRow():
        return 1;
      case _LineRow(:final half):
        return _rowsOf(half.line.text.length, width - 2 * _digits - 4);
      case _PairRow(:final left, :final right):
        final (leftWidth, rightWidth) = _widths(width);
        return math.max(
          left == null ? 1 : _rowsOf(left.line.text.length, leftWidth - gutter),
          right == null
              ? 1
              : _rowsOf(right.line.text.length, rightWidth - gutter),
        );
    }
  }

  static int _rowsOf(int length, int room) {
    final r = math.max(1, room);
    return length <= r ? 1 : (length + r - 1) ~/ r;
  }

  @override
  DocItem buildItem(int index, DocBuildContext ctx) =>
      _item(_rows[index], ctx.width);

  @override
  void writePlainText(
    int index,
    int startOffset,
    int endOffset,
    StringSink out, {
    int? paneId,
  }) {
    final row = _rows[index];
    final panes = row.raws(_paint);
    if (paneId != null && row is _PairRow) {
      for (final (id, text) in panes) {
        if (id == paneId) {
          _write(text, startOffset, endOffset, out);
        }
      }
      return;
    }
    // the panes joined by a tab, offsets running through the tabs
    var base = 0;
    for (var i = 0; i < panes.length; i++) {
      if (i > 0) {
        _write('\t', startOffset - base, endOffset - base, out);
        base++;
      }
      final text = panes[i].$2;
      _write(text, startOffset - base, endOffset - base, out);
      base += text.length;
    }
  }

  static void _write(String text, int start, int end, StringSink out) {
    final s = start < 0 ? 0 : start;
    final e = end > text.length ? text.length : end;
    if (s < e) {
      out.write(text.substring(s, e));
    }
  }

  @override
  void searchItem(int index, DocSearchMatcher matcher, MatchSink out) {
    for (final (id, text) in _rows[index].raws(_paint)) {
      matcher.scan(text, index, id, out);
    }
  }

  // ----------------------------------------------------------- items --

  /// The columns of the old side and of the new in a row [width] columns
  /// wide, the separator between them left out.
  (int, int) _widths(int width) {
    final free = math.max(0, width - _separatorWidth);
    final left = (free + 1) ~/ 2;
    return (left, free - left);
  }

  int get _separatorWidth =>
      _paint.segmenter.width(_paint.marks.text(Marks.separator));

  DocItem _item(_Row row, int width) => switch (row) {
    _FileRow() => _fileItem(row, width),
    _GapRow() => _gapItem(row, width),
    _LineRow() => _lineItem(row),
    _PairRow() => _pairItem(row, width),
  };

  /// The pen of [style] merged over [base], the style of the row.
  static Pen _pen(Style? base, Style style) =>
      (base == null ? style : base.merge(style)).pen;

  /// The pane of a row that spans both sides, side by side: the whole
  /// row's, and a pane of the new side beside it with no room and no text,
  /// so that a copy locked to either side has the row (see [_wholeRow]).
  List<DocPane> _spanning(DocPane pane) => _sideBySide
      ? [
          pane,
          DocPane(
            id: _newPane,
            content: const SpanDocContent([]),
            rawText: '',
          ),
        ]
      : [pane];

  TextDocItem _wholeRow(
    _Row row,
    DocPane pane,
    int width, {
    required TextWrap wrap,
    required Pen fill,
  }) => TextDocItem(
    key: row.key,
    panes: _spanning(pane),
    // the room of the second pane is none: the first has it all
    paneWidths: _sideBySide ? [width, 0] : null,
    wrap: wrap,
    lockPanes: false,
    rowFill: fill,
  );

  TextDocItem _fileItem(_FileRow row, int width) {
    final theme = _paint.theme;
    final text = row.text(_paint);
    return _wholeRow(
      row,
      DocPane(
        id: _oldPane,
        content: SpanDocContent([(text, theme.file.pen)]),
        rawText: text,
      ),
      width,
      wrap: TextWrap.grapheme,
      fill: theme.file.pen,
    );
  }

  TextDocItem _gapItem(_GapRow row, int width) {
    final theme = _paint.theme;
    final text = row.text(_paint);
    final indent = _sideBySide ? _digits + 1 : 2 * _digits + 2;
    return _wholeRow(
      row,
      DocPane(
        id: _oldPane,
        content: SpanDocContent([(text, theme.collapsed.pen)]),
        rawText: text,
        gutterWidth: indent,
      ),
      width,
      wrap: TextWrap.word,
      fill: theme.collapsed.pen,
    );
  }

  /// What the text of [style] draws, without its background: that fills the
  /// row, and a blended one drawn on the text again would be blended twice.
  static Style? _textOf(Style? style) => style == null
      ? null
      : Style(
          fg: style.fg,
          fgAlpha: style.fgAlpha,
          underlineColor: style.underlineColor,
          attrs: style.attrs,
          attrsOff: style.attrsOff,
          link: style.link,
        );

  /// The style of the row of [line], null for a line of context.
  Style? _styleOf(DiffLine line) => switch (line.kind) {
    DiffLineKind.context => null,
    DiffLineKind.removed => _paint.theme.removed,
    DiffLineKind.added => _paint.theme.added,
  };

  /// The runs of the gutter of [line]: the numbers in [numbers], then its
  /// sign and a blank.
  List<(String, Pen)> _gutter(
    DiffLine line,
    Style? fill,
    List<int?> numbers,
  ) {
    final theme = _paint.theme;
    final style = _textOf(fill);
    final (sign, signStyle) = switch (line.kind) {
      DiffLineKind.context => (' ', theme.lineNumbers),
      DiffLineKind.removed => ('-', theme.removedSign),
      DiffLineKind.added => ('+', theme.addedSign),
    };
    return [
      for (final n in numbers)
        ('${'${n ?? ''}'.padLeft(_digits)} ', _pen(style, theme.lineNumbers)),
      (sign, _pen(style, signStyle)),
      (' ', _pen(style, const Style())),
    ];
  }

  /// The tokens of [half] as runs in the styles of the syntax, those within
  /// [words] in [wordStyle] over them, the text of [fill] under them.
  SpanDocContent _code(
    _Half half,
    Style? fill,
    List<(int, int)> words,
    Style wordStyle,
  ) {
    final spans = <(String, Pen)>[];
    var at = 0;
    var w = 0;
    final syntax = _paint.syntax;
    final style = _textOf(fill);
    for (final token in half.side.tokens(half.index)) {
      final tokenStyle = syntax.styleOf(token.kind);
      final text = token.text;
      for (var from = 0; from < text.length;) {
        while (w < words.length && words[w].$2 <= at + from) {
          w++;
        }
        final inWord = w < words.length && words[w].$1 <= at + from;
        final end = w < words.length
            ? math.min((inWord ? words[w].$2 : words[w].$1) - at, text.length)
            : text.length;
        spans.add((
          text.substring(from, end),
          _pen(style, inWord ? tokenStyle.merge(wordStyle) : tokenStyle),
        ));
        from = end;
      }
      at += text.length;
    }
    if (at != half.line.text.length) {
      // the tokens are not the line (never a lexer's doing): the line, plain
      return SpanDocContent([(half.line.text, _pen(style, const Style()))]);
    }
    return SpanDocContent(spans);
  }

  DocPane _halfPane(
    int id,
    _Half half,
    _Pair? pair, {
    required List<int?> numbers,
    bool fill = false,
  }) {
    final theme = _paint.theme;
    final style = _styleOf(half.line);
    final removed = half.line.kind == DiffLineKind.removed;
    final words = switch (pair?.words) {
      null => null,
      (final b, final a) => removed ? b : a,
    };
    final wordStyle = switch (half.line.kind) {
      DiffLineKind.context => theme.lineNumbers,
      DiffLineKind.removed => theme.removedWords,
      DiffLineKind.added => theme.addedWords,
    };
    final content = _code(half, style, words ?? const [], wordStyle);
    return DocPane(
      id: id,
      content: content,
      rawText: half.line.text,
      tabWidth: _paint.tabWidth,
      gutterWidth: numbers.length * (_digits + 1) + 2,
      gutterSpans: _gutter(half.line, style, numbers),
      background: fill ? style?.pen : null,
    );
  }

  TextDocItem _lineItem(_LineRow row) {
    final half = row.half;
    final line = half.line;
    return TextDocItem(
      key: row.key,
      panes: [
        _halfPane(
          0,
          half,
          row.pair,
          numbers: [line.oldNumber, line.newNumber],
        ),
      ],
      wrap: _paint.wrap,
      rowFill: _styleOf(line)?.pen,
    );
  }

  TextDocItem _pairItem(_PairRow row, int width) {
    final separator = _paint.marks.text(Marks.separator);
    final (leftWidth, rightWidth) = _widths(width);
    final left = row.left;
    final right = row.right;
    // the line between the sides is a pane of its own, drawn on every row
    // of the item, wrapped or not: it is none of the sides' to copy
    final between = DocPane(
      id: _blankPane,
      content: const SpanDocContent([]),
      rawText: '',
      gutterWidth: _separatorWidth,
      gutterSpans: [(separator, _paint.theme.divider.pen)],
      gutterEveryRow: true,
      selectable: false,
    );
    return TextDocItem(
      key: row.key,
      panes: [
        ?left == null
            ? null
            : _halfPane(
                _oldPane,
                left,
                row.pair,
                numbers: [left.line.oldNumber],
                fill: true,
              ),
        between,
        ?right == null
            ? null
            : _halfPane(
                _newPane,
                right,
                row.pair,
                numbers: [right.line.newNumber],
                fill: true,
              ),
      ],
      // a side with no line is left blank: the room of the old side is
      // left before the separator and the new side
      indentLeft: left == null ? leftWidth : 0,
      paneWidths: [
        if (left != null) leftWidth,
        _separatorWidth,
        if (right != null) rightWidth,
      ],
      wrap: _paint.wrap,
    );
  }
}

// ------------------------------------------------------------- the rows --

/// The language the extension of [path] names; plain text without one.
Language _languageOf(String? path) {
  final name = path?.substring(path.lastIndexOf('/') + 1) ?? '';
  final dot = name.lastIndexOf('.');
  return dot < 0 ? Language.plain : languageNamed(name.substring(dot + 1));
}

/// A side of a file: its [lines] in [language], lexed from the first down
/// as far as [tokens] has been asked for, and a few more.
final class _Side {
  _Side(this.language, this.lines);

  final Language language;
  final List<String> lines;

  /// How many lines past the one asked for are lexed with it.
  static const _ahead = 256;

  /// [lines] lexed so far: the first [_lexed] of them.
  late final _code = Highlighter(language);
  var _lexed = 0;

  /// The tokens of line [index].
  List<Token> tokens(int index) {
    if (index >= _lexed) {
      final to = math.min(lines.length, index + _ahead);
      // the first lines take the place of the empty line it starts with
      _code.replaceLines(
        _lexed,
        _lexed == 0 ? 1 : _lexed,
        lines.sublist(_lexed, to),
      );
      _lexed = to;
    }
    return _code.tokens(index);
  }
}

/// A line removed and the line added that pairs with it, and the [words]
/// they changed, found when first asked for.
final class _Pair {
  _Pair(this.before, this.after);

  final String before;
  final String after;

  late final (List<(int, int)>, List<(int, int)>)? words = changedWords(
    before,
    after,
  );
}

/// A line as one side shows it: [line], line [index] of [side], known as
/// [id].
final class _Half {
  _Half(this.line, this.side, this.index, this.id);

  final DiffLine line;
  final _Side side;
  final int index;
  final DiffLineId id;
}

/// A row of a [DiffRowDocument], known by [key].
sealed class _Row {
  _Row(this.key);

  final Object key;

  /// The lines it shows.
  List<DiffLineId> get lineIds => const [];

  /// The text of each pane it has that is copied and searched, by pane id.
  List<(int, String)> raws(DiffPaint paint);
}

/// The row that names [file].
final class _FileRow extends _Row {
  _FileRow(super.key, this.file);

  final FileDiff file;

  String text(DiffPaint paint) {
    final FileDiff(:oldPath, :newPath) = file;
    return oldPath != null && newPath != null && oldPath != newPath
        ? '$oldPath ${paint.marks.text(Marks.arrowRight)} $newPath'
        : file.path!;
  }

  @override
  List<(int, String)> raws(DiffPaint paint) => [(0, text(paint))];
}

/// The row that stands for [count] unchanged lines left out before a hunk
/// in [section].
final class _GapRow extends _Row {
  _GapRow(super.key, this.count, this.section);

  final int count;
  final String section;

  String text(DiffPaint paint) =>
      '${paint.glyphs.omitted} $count unchanged '
      '${count == 1 ? 'line' : 'lines'}'
      '${section.isEmpty ? '' : '  $section'}';

  @override
  List<(int, String)> raws(DiffPaint paint) => [(0, text(paint))];
}

/// A line of the unified layout.
final class _LineRow extends _Row {
  _LineRow(super.key, this.half, this.pair);

  final _Half half;
  final _Pair? pair;

  @override
  List<DiffLineId> get lineIds => [half.id];

  @override
  List<(int, String)> raws(DiffPaint paint) => [(0, half.line.text)];
}

/// A row of the side-by-side layout: [left] on the old side, [right] on the
/// new one, either blank when null.
final class _PairRow extends _Row {
  _PairRow(super.key, this.left, this.right, this.pair);

  final _Half? left;
  final _Half? right;
  final _Pair? pair;

  @override
  List<DiffLineId> get lineIds => [?left?.id, ?right?.id];

  @override
  List<(int, String)> raws(DiffPaint paint) => [
    if (left case final half?) (_oldPane, half.line.text),
    if (right case final half?) (_newPane, half.line.text),
  ];
}

// the old and new lines a hunk's lines make: the old side has the context
// and removed lines, the new side the context and added
(int, int) _linesOf(DiffHunk hunk) {
  var old = 0;
  var now = 0;
  for (final line in hunk.lines) {
    if (line.kind != DiffLineKind.added) {
      old++;
    }
    if (line.kind != DiffLineKind.removed) {
      now++;
    }
  }
  return (old, now);
}

bool _countsMatch(DiffHunk hunk) =>
    _linesOf(hunk) == (hunk.oldCount, hunk.newCount);

String _countsMessage(FileDiff file, DiffHunk hunk) {
  final (old, now) = _linesOf(hunk);
  return 'The hunk @@ -${hunk.oldStart},${hunk.oldCount} '
      '+${hunk.newStart},${hunk.newCount} @@ of ${file.path ?? 'a diff'} '
      'has $old old and $now new lines, not ${hunk.oldCount} and '
      '${hunk.newCount}; the line numbers after it would drift.';
}
