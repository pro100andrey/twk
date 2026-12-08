/// The rows of a [DiffView] as a document of a viewport, read from a
/// [DiffDocument].
///
/// @docImport 'diff_view.dart';
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:twk/twk.dart';

import '../document/document.dart';
import '../highlight/highlight.dart';
import 'diff_index.dart';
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
/// line on each side (side by side). The rows are those of a
/// [DiffDocument], found by index when asked for, and built into items
/// only while they are in view; each side of a hunk (of a file, where the
/// diff was found between two texts) is lexed as one source, as far as the
/// rows shown need.
final class DiffRowDocument extends RichDocument {
  /// An empty document.
  DiffRowDocument();

  final _log = DocChangeLog(capacity: 128);

  // blocks of changes built side by side while their lines were not aligned,
  // to be aligned once the frame is done
  final _pending = <int>{};
  var _scheduled = false;
  var _disposed = false;

  DiffDocument? _doc;
  var _revision = -1;
  Language? _language;
  DiffLayout _layout = DiffLayout.unified;
  Object? _madeWith;
  late DiffPaint _paint;

  /// The highlighters of the sides of the hunks lately shown, the last
  /// asked for last.
  final Map<int, Highlighter> _sides = {};
  static const _keptSides = 16;

  bool get _sideBySide => _layout == DiffLayout.sideBySide;

  /// The digits of the largest line number.
  int get _digits => _doc?.digits ?? 1;

  /// How many hunks there are.
  int get hunkCount => _doc?.hunkCount ?? 0;

  /// How many files have rows.
  int get fileCount => _doc?.filesWithRows ?? 0;

  /// Whether a row of lines left out has the lines it stands for (the diff
  /// was found between two texts).
  bool get canExpandGap => _doc?.canExpandGap ?? false;

  /// The row after [at] (or before it) that a hunk starts at, or a file
  /// [files]: the row of the lines left out before it, or its first line;
  /// null for none.
  int? stepFrom(int at, {required bool forward, required bool files}) {
    final doc = _doc;
    if (doc == null) {
      return null;
    }
    final n = files ? doc.filesWithRows : doc.hunkCount;
    int rowOf(int i) =>
        files ? doc.fileRow(i, _layout) : doc.hunkRow(i, _layout);
    // the starts rise: the first past [at], or the last before it
    var lo = 0;
    var hi = n;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (forward ? rowOf(mid) > at : rowOf(mid) >= at) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    final i = forward ? lo : lo - 1;
    return i >= 0 && i < n ? rowOf(i) : null;
  }

  /// Makes the rows of [doc] in [layout]; the items are made again when
  /// [madeWith] is not what the last call had.
  void update(
    DiffDocument doc, {
    required DiffLayout layout,
    required Language? language,
    required DiffPaint paint,
    required Object madeWith,
  }) {
    final relay =
        !identical(doc, _doc) ||
        layout != _layout ||
        !identical(language, _language) ||
        doc.revision != _revision;
    final repaint = madeWith != _madeWith;
    _paint = paint;
    _madeWith = madeWith;
    if (relay) {
      if (!identical(doc, _doc) || !identical(language, _language)) {
        _sides.clear();
      }
      if (!identical(doc, _doc)) {
        _doc?.removeAlignListener(_aligned);
        _pending.clear();
        doc.addAlignListener(_aligned);
      }
      _doc = doc;
      _revision = doc.revision;
      _language = language;
      _layout = layout;
    }
    if (relay || repaint) {
      _log.reset();
      notifyListeners();
    }
  }

  // a block of the document takes other rows side by side than it did
  void _aligned(int from, int oldRows, int newRows) {
    if (_sideBySide) {
      _log.record(from, oldRows, newRows);
      if (!_aligning) {
        notifyListeners();
      }
    }
  }

  var _aligning = false;

  // Aligns the blocks built since, outside of the frame that built them: the
  // rows of a block may become more than its estimate, and the viewport
  // keeps the row it is at the top of where it is (its key is the same).
  void _align() {
    _scheduled = false;
    final doc = _doc;
    if (_disposed || doc == null || !_sideBySide) {
      _pending.clear();
      return;
    }
    final before = _log.version;
    final blocks = _pending.toList()..sort();
    _pending.clear();
    _aligning = true;
    for (final b in blocks) {
      doc.align(b);
    }
    _aligning = false;
    if (_log.version != before) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _doc?.removeAlignListener(_aligned);
    super.dispose();
  }

  /// The row that has the line [id], null for none.
  int? indexOfLine(DiffLineId id) => _doc?.rowOfLine(id, _layout);

  /// What row [index] is known by in any layout: a line of it, or the key
  /// of a row that names a file or leaves lines out.
  Object anchorOf(int index) => _doc!.keyAt(index, _layout);

  /// The row [anchor] ([anchorOf]) is in, null for none.
  int? indexOfAnchor(Object anchor) => indexOfKey(anchor);

  /// Shows the lines the gap at row [index] leaves out; false for a row
  /// that is none, or a diff that does not have them.
  bool expandGapAt(int index) {
    final doc = _doc;
    if (doc == null || index < 0 || index >= itemCount) {
      return false;
    }
    final row = doc.rowAt(index, _layout, partner: false);
    return row.kind == DiffRowKind.gap && doc.expandGap(row.file, row.hunk);
  }

  // ------------------------------------------------------- RichDocument --

  @override
  int get itemCount => _doc?.rowCount(_layout) ?? 0;

  @override
  int get version => _log.version;

  @override
  List<DocChange>? changesSince(int sinceVersion) => _log.since(sinceVersion);

  @override
  DocItemKey keyAt(int index) => _doc!.keyAt(index, _layout);

  @override
  int? indexOfKey(DocItemKey key) {
    final doc = _doc;
    if (doc == null) {
      return null;
    }
    return switch (key) {
      ('file', final int file) => doc.rowOfFile(file, _layout),
      ('gap', final int file, final int hunk) =>
        hunk < 0
            ? doc.rowOfTail(file, _layout)
            : doc.rowOfGap(file, hunk, _layout),
      (int _, int _, int _) => doc.rowOfLine(key, _layout),
      _ => null,
    };
  }

  @override
  int estimateHeight(int index, int width) {
    if (_paint.wrap == TextWrap.none) {
      return 1;
    }
    final doc = _doc!;
    final row = doc.rowAt(index, _layout, partner: false);
    final gutter = _digits + 3;
    switch (row.kind) {
      case DiffRowKind.file || DiffRowKind.gap:
        return 1;
      case DiffRowKind.line:
        return _rowsOf(doc.lengthOf(row.line!), width - 2 * _digits - 4);
      case DiffRowKind.pair:
        final (leftWidth, rightWidth) = _widths(width);
        final left = row.left;
        final right = row.right;
        return math.max(
          left == null ? 1 : _rowsOf(doc.lengthOf(left), leftWidth - gutter),
          right == null ? 1 : _rowsOf(doc.lengthOf(right), rightWidth - gutter),
        );
    }
  }

  static int _rowsOf(int length, int room) {
    final r = math.max(1, room);
    return length <= r ? 1 : (length + r - 1) ~/ r;
  }

  @override
  DocItem buildItem(int index, DocBuildContext ctx) {
    final doc = _doc!;
    if (_sideBySide) {
      final b = doc.blockAt(index, _layout);
      if (doc.needsAlignment(b)) {
        _pending.add(b);
        if (!_scheduled) {
          _scheduled = true;
          scheduleMicrotask(_align);
        }
      }
    }
    final row = doc.rowAt(index, _layout);
    final key = keyAt(index);
    return switch (row.kind) {
      DiffRowKind.file => _fileItem(key, row, ctx.width),
      DiffRowKind.gap => _gapItem(key, row, ctx.width),
      DiffRowKind.line => _lineItem(key, row),
      DiffRowKind.pair => _pairItem(key, row, ctx.width),
    };
  }

  /// The text of each pane of [row] that is copied and searched, by pane
  /// id.
  List<(int, String)> _raws(DiffRow row) {
    final doc = _doc!;
    return switch (row.kind) {
      DiffRowKind.file => [(0, _fileText(row))],
      DiffRowKind.gap => [(0, _gapText(row))],
      DiffRowKind.line => [(0, doc.textOf(row.line!))],
      DiffRowKind.pair => [
        if (row.left case final line?) (_oldPane, doc.textOf(line)),
        if (row.right case final line?) (_newPane, doc.textOf(line)),
      ],
    };
  }

  @override
  void writePlainText(
    int index,
    int startOffset,
    int endOffset,
    StringSink out, {
    int? paneId,
  }) {
    final row = _doc!.rowAt(index, _layout, partner: false);
    final panes = _raws(row);
    if (paneId != null && row.kind == DiffRowKind.pair) {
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
    for (final (id, text) in _raws(
      _doc!.rowAt(index, _layout, partner: false),
    )) {
      matcher.scan(text, index, id, out);
    }
  }

  // --------------------------------------------------------------- text --

  String _fileText(DiffRow row) {
    final (oldPath, newPath) = _doc!.pathsOf(row.file);
    return oldPath != null && newPath != null && oldPath != newPath
        ? '$oldPath ${_paint.marks.text(Marks.arrowRight)} $newPath'
        : (newPath ?? oldPath)!;
  }

  String _gapText(DiffRow row) {
    final section = _doc!.sectionAt(row.file, row.hunk);
    final count = row.count;
    return '${_paint.glyphs.omitted} $count unchanged '
        '${count == 1 ? 'line' : 'lines'}'
        '${section.isEmpty ? '' : '  $section'}';
  }

  /// The tokens of [line] on its [old] side: the lines of a hunk (of the
  /// file, where the diff has it whole) lexed as one source.
  List<Token> _tokens(DiffLineRef line, {required bool old}) {
    final doc = _doc!;
    final key = ((doc.canExpandGap ? -1 : line.hunkId) << 1) | (old ? 1 : 0);
    var side = _sides.remove(key);
    if (side == null) {
      final language = _language ?? _languageOf(doc.pathOf(line.id.$1));
      side = Highlighter.over(
        language,
        doc.sideSource(line.hunkId, old: old),
      );
      if (_sides.length >= _keptSides) {
        _sides.remove(_sides.keys.first);
      }
    }
    _sides[key] = side;
    return side.tokens(doc.sideIndex(line, old: old));
  }

  /// The columns of the old side and of the new in a row [width] columns
  /// wide, the separator between them left out.
  (int, int) _widths(int width) {
    final free = math.max(0, width - _separatorWidth);
    final left = (free + 1) ~/ 2;
    return (left, free - left);
  }

  int get _separatorWidth =>
      _paint.segmenter.width(_paint.marks.text(Marks.separator));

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
    Object key,
    DocPane pane,
    int width, {
    required TextWrap wrap,
    required Pen fill,
  }) => TextDocItem(
    key: key,
    panes: _spanning(pane),
    // the room of the second pane is none: the first has it all
    paneWidths: _sideBySide ? [width, 0] : null,
    wrap: wrap,
    lockPanes: false,
    rowFill: fill,
  );

  TextDocItem _fileItem(Object key, DiffRow row, int width) {
    final theme = _paint.theme;
    final text = _fileText(row);
    return _wholeRow(
      key,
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

  TextDocItem _gapItem(Object key, DiffRow row, int width) {
    final theme = _paint.theme;
    final text = _gapText(row);
    final indent = _sideBySide ? _digits + 1 : 2 * _digits + 2;
    return _wholeRow(
      key,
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
  Style? _styleOf(DiffLineRef line) => switch (line.kind) {
    DiffLineKind.context => null,
    DiffLineKind.removed => _paint.theme.removed,
    DiffLineKind.added => _paint.theme.added,
  };

  /// The runs of the gutter of [line]: the numbers in [numbers], then its
  /// sign and a blank.
  List<(String, Pen)> _gutter(
    DiffLineRef line,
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

  /// The tokens of [line] as runs in the styles of the syntax, those within
  /// [words] in [wordStyle] over them, the text of [fill] under them;
  /// [old] says which side's lexing they are of.
  SpanDocContent _code(
    DiffLineRef line,
    String lineText,
    bool old,
    Style? fill,
    List<(int, int)> words,
    Style wordStyle,
  ) {
    final spans = <(String, Pen)>[];
    var at = 0;
    var w = 0;
    final syntax = _paint.syntax;
    final style = _textOf(fill);
    for (final token in _tokens(line, old: old)) {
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
    if (at != lineText.length) {
      // the tokens are not the line (never a lexer's doing): the line, plain
      return SpanDocContent([(lineText, _pen(style, const Style()))]);
    }
    return SpanDocContent(spans);
  }

  /// The words a removed line and the added line that pairs with it
  /// changed: of the removed line, and of the added one.
  (List<(int, int)>, List<(int, int)>)? _wordsOf(
    DiffLineRef removed,
    DiffLineRef added,
  ) {
    final doc = _doc!;
    return changedWords(doc.textOf(removed), doc.textOf(added));
  }

  /// The pane of [line] on its [old] side, [partner] the line it pairs
  /// with, if any.
  DocPane _linePane(
    int id,
    DiffLineRef line,
    DiffLineRef? partner, {
    required bool old,
    required List<int?> numbers,
    bool fill = false,
  }) {
    final theme = _paint.theme;
    final text = _doc!.textOf(line);
    final style = _styleOf(line);
    final removed = line.kind == DiffLineKind.removed;
    final words = partner == null
        ? null
        : switch (removed ? _wordsOf(line, partner) : _wordsOf(partner, line)) {
            null => null,
            (final b, final a) => removed ? b : a,
          };
    final wordStyle = switch (line.kind) {
      DiffLineKind.context => theme.lineNumbers,
      DiffLineKind.removed => theme.removedWords,
      DiffLineKind.added => theme.addedWords,
    };
    final content = _code(
      line,
      text,
      old,
      style,
      words ?? const [],
      wordStyle,
    );
    return DocPane(
      id: id,
      content: content,
      rawText: text,
      tabWidth: _paint.tabWidth,
      gutterWidth: numbers.length * (_digits + 1) + 2,
      gutterSpans: _gutter(line, style, numbers),
      background: fill ? style?.pen : null,
    );
  }

  TextDocItem _lineItem(Object key, DiffRow row) {
    final line = row.line!;
    return TextDocItem(
      key: key,
      panes: [
        _linePane(
          0,
          line,
          row.partner,
          // a line of context is the new side's, as the file is read there
          old: line.kind == DiffLineKind.removed,
          numbers: [line.oldNumber, line.newNumber],
        ),
      ],
      wrap: _paint.wrap,
      rowFill: _styleOf(line)?.pen,
    );
  }

  TextDocItem _pairItem(Object key, DiffRow row, int width) {
    final separator = _paint.marks.text(Marks.separator);
    final (leftWidth, rightWidth) = _widths(width);
    final left = row.left;
    final right = row.right;
    // a removed line and the added line beside it are a pair
    final paired =
        left != null &&
        right != null &&
        left.kind == DiffLineKind.removed &&
        right.kind == DiffLineKind.added;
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
      key: key,
      panes: [
        ?left == null
            ? null
            : _linePane(
                _oldPane,
                left,
                paired ? right : null,
                old: true,
                numbers: [left.oldNumber],
                fill: true,
              ),
        between,
        ?right == null
            ? null
            : _linePane(
                _newPane,
                right,
                paired ? left : null,
                old: false,
                numbers: [right.newNumber],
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

/// The language the extension of [path] names; plain text without one.
Language _languageOf(String? path) {
  final name = path?.substring(path.lastIndexOf('/') + 1) ?? '';
  final dot = name.lastIndexOf('.');
  return dot < 0 ? Language.plain : languageNamed(name.substring(dot + 1));
}
