/// A diff as a widget: [DiffView], in a [DiffLayout].
///
/// @docImport 'package:twk/twk.dart';
library;

import 'dart:math' as math;

import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart' show graphemeBoundaries;

import '../highlight/highlight.dart';
import '../selection_pen.dart';
import 'diff_theme.dart';
import 'model.dart';
import 'words.dart';

// Examples can assume:
// import 'package:twk/twk.dart';
// late String output;

/// How a [DiffView] puts the two sides of a diff.
enum DiffLayout {
  /// One column: a row for each line in the order of the diff, with both
  /// its numbers.
  unified,

  /// Two columns, the old side on the left and the new on the right: a
  /// line of context on both, each line removed beside the line added
  /// that pairs with it, if any, and the other side blank where none does.
  sideBySide,
}

/// [diff] in a list of rows that scrolls, laid out as [layout] says.
///
/// A gutter before each line shows its number and a sign: `-` for a line
/// removed, `+` for one added. Its code is highlighted in [language], by
/// default the one the extension of the file's path names
/// ([languageNamed]), in the styles of the [SyntaxTheme] at its place;
/// each side is lexed as one source, from its first line down as far as
/// the rows shown need: the whole file where the diff was found from it
/// ([FileDiff.oldLines]), its lines in the hunks otherwise. In a run of
/// lines removed and added, the first removed and the first added are a
/// pair, the second and the second, and so on; the words a pair changed
/// ([changedWords]) are marked over the syntax colors. A file with a path
/// starts with a row that names it (`old → new` where it was renamed),
/// and the unchanged lines a diff leaves out before a hunk, between hunks
/// and, where it knows the whole file, after the last, are a row that
/// counts them, with the section the hunk after it names. A tab moves to
/// the next multiple of [tabWidth] columns; a line wider than its column
/// is cut off.
///
/// Only the rows in view and a few past them are built, as a [ListView]
/// builds its items: past that, a diff of any length costs a list of its
/// rows, made again when [diff], [layout] or [language] changes, and the
/// lexing of each side down to the rows shown. It takes all the room it is
/// given, which must be bounded, in the styles of [theme], by default
/// [DiffTheme.from] the [Theme]; [controller], [focusNode] and [autofocus]
/// are the list's.
///
/// The output of `git diff --color`, side by side, scrolled with the keys
/// once focused:
///
/// ```dart
/// DiffView(
///   Diff.parse(stripAnsi(output)),
///   layout: DiffLayout.sideBySide,
///   autofocus: true,
/// )
/// ```
///
/// Below a [SelectionArea] its lines are selected with the mouse and
/// copied, as [selectable] says:
///
/// ```dart
/// SelectionArea(child: DiffView(Diff.parse(stripAnsi(output))))
/// ```
///
/// See also:
///
///  * [Diff.between], the diff of two texts the app holds.
///  * [CodeView], code without a diff, in the same syntax colors.
final class DiffView extends StatefulWidget {
  /// Shows [diff] in [layout], unified by default, its code in [language]
  /// or that of each file's path, its tabs [tabWidth] columns apart, 4 by
  /// default, in [theme] or that of the [Theme].
  const DiffView(
    this.diff, {
    super.key,
    this.layout = DiffLayout.unified,
    this.language,
    this.tabWidth = 4,
    this.theme,
    this.controller,
    this.focusNode,
    this.autofocus = false,
    this.selectable = true,
  }) : assert(tabWidth > 0, 'tabWidth < 1');

  /// The files, hunks and lines shown; another diff makes the rows again.
  final Diff diff;

  /// Whether the two sides are in one column or side by side.
  final DiffLayout layout;

  /// The language of the code of every file; null for that of each file's
  /// path.
  final Language? language;

  /// Columns between tab stops.
  final int tabWidth;

  /// The styles; null for [DiffTheme.from] the [Theme].
  final DiffTheme? theme;

  /// See [ListView.controller].
  final ScrollController? controller;

  /// See [Focus.focusNode].
  final FocusNode? focusNode;

  /// See [Focus.autofocus].
  final bool autofocus;

  /// Whether a [SelectionArea] above it selects in it, true by default:
  /// the rows are one [SelectableSurface] for it, those out of view too,
  /// and copied as the lines read, the code of each line as shown (a tab as
  /// the blanks it is drawn as) and its numbers and sign left out. The
  /// file's name and a count of lines left out are selected as shown. Side
  /// by side, the old and the new side are two panes: a drag that starts in
  /// one stays in it, and copies the lines of that side only. False leaves
  /// the rows to the area as plain `Text`s, one for each part of a line,
  /// for an app that selects in them itself.
  final bool selectable;

  @override
  State<DiffView> createState() => _DiffViewState();
}

final class _DiffViewState extends State<DiffView> {
  /// The rows of the diff in its layout.
  var _rows = <_Row>[];

  // the controller the list is scrolled by, the widget's or its own
  ScrollController? _own;
  ScrollController get _scroller =>
      widget.controller ?? (_own ??= ScrollController());

  // what the rows were last built with
  _Paint? _paint;

  // what is selected of the rows, and the style it is drawn in
  SurfaceSelection? _selected;
  var _selectedStyle = const Style();

  /// The digits of the largest line number.
  var _digits = 1;

  @override
  void initState() {
    super.initState();
    _layOut();
  }

  @override
  void didUpdateWidget(DiffView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.diff, oldWidget.diff) ||
        widget.layout != oldWidget.layout ||
        !identical(widget.language, oldWidget.language)) {
      _layOut();
    }
  }

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  /// Draws [selection] in [pen]: the rows in view are built again with it.
  void _select(SurfaceSelection? selection, Pen pen) {
    final style = Style(
      fg: pen.fg,
      bg: pen.bg,
      fgAlpha: pen.fgAlpha,
      bgAlpha: pen.bgAlpha,
      attrs: pen.attrs,
      underlineColor: pen.underlineColor == Color.defaultColor
          ? null
          : pen.underlineColor,
      link: pen.link,
    );
    if (selection == _selected &&
        (selection == null || style == _selectedStyle)) {
      return;
    }
    _selected = selection;
    _selectedStyle = style;
    if (mounted) {
      setState(() {});
    }
  }

  /// What of row [index] is selected, for it to draw, or null.
  _Marked? _markedAt(int index, _Paint paint) {
    final selection = _selected;
    if (selection == null) {
      return null;
    }
    final start = selection.start as _DiffAnchor;
    final end = selection.end as _DiffAnchor;
    if (index < start.row || index > end.row) {
      return null;
    }
    final runs = _rows[index].runs(paint);
    return _Marked(_selectedStyle, (pane) {
      for (final run in runs) {
        if (run.pane != pane && run.pane != _allPanes) {
          continue;
        }
        final held = selection.paneId;
        if (held != null && run.pane != _allPanes && run.pane != held) {
          return null;
        }
        final length = run.text.length;
        final s = index == start.row ? math.min(start.offset, length) : 0;
        final e = index == end.row ? math.min(end.offset, length) : length;
        return s < e ? (s, e) : null;
      }
      return null;
    });
  }

  void _layOut() {
    final sideBySide = widget.layout == DiffLayout.sideBySide;
    final rows = <_Row>[];
    var largest = 1;
    for (final file in widget.diff.files) {
      final language = widget.language ?? _languageOf(file.path);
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

      if (file.path != null) {
        rows.add(_FileRow(file));
      }
      // the numbers of the lines after those shown so far
      var nextOld = 1;
      var nextNew = 1;
      for (final hunk in file.hunks) {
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
        if (gap > 0) {
          rows.add(_GapRow(gap, hunk.section));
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
            rows.add(
              sideBySide
                  ? _PairRow(_Half(line, old, o), _Half(line, now, n), null)
                  : _LineRow(_Half(line, now, n), null),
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
            final half = line.kind == DiffLineKind.removed
                ? _Half(line, old, oldIndex(old, line))
                : _Half(line, now, newIndex(now, line));
            (line.kind == DiffLineKind.removed ? removed : added).add(half);
            unified.add(half);
          }
          final pairs = [
            for (var i = 0; i < math.min(removed.length, added.length); i++)
              _Pair(removed[i].line.text, added[i].line.text),
          ];
          if (sideBySide) {
            for (var i = 0; i < math.max(removed.length, added.length); i++) {
              rows.add(
                _PairRow(
                  i < removed.length ? removed[i] : null,
                  i < added.length ? added[i] : null,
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
              rows.add(_LineRow(half, i < pairs.length ? pairs[i] : null));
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
        rows.add(_GapRow(oldWhole.length + 1 - nextOld, ''));
      }
    }
    _rows = rows;
    _digits = '$largest'.length;
  }

  @override
  Widget build(BuildContext context) {
    var theme = widget.theme ?? DiffTheme.from(Theme.of(context));
    if (widget.theme == null) {
      final colorMode = AppBinding.maybeOf(context)
          ?.twkApp
          .terminal
          .info
          .colorMode;
      if (colorMode == ColorMode.ansi16 || colorMode == ColorMode.none) {
        // Alpha-blended RGB backgrounds collapse on 16-color / no-color
        // terminals; use crisp attributes for changed words instead.
        theme = DiffTheme(
          addedWords: const Style(attrs: Attr.bold | Attr.underline),
          removedWords: const Style(attrs: Attr.bold | Attr.underline),
          addedSign: theme.addedSign,
          removedSign: theme.removedSign,
          lineNumbers: theme.lineNumbers,
          collapsed: theme.collapsed,
          file: theme.file,
          divider: theme.divider,
        );
      }
    }
    final syntax = SyntaxTheme.of(context);
    final glyphs = Theme.of(context).glyphs;
    final marks = ThemeMarks.of(context);
    final sideBySide = widget.layout == DiffLayout.sideBySide;
    final selectable = widget.selectable;
    final rows = _rows;
    // the width tells where the new side starts; building inside LayoutBuilder
    // also guarantees a valid RenderObject owner for segmenterOf on frame 1.
    Widget list(BuildContext context, int width) {
      final paint = _Paint(
        theme: theme,
        syntax: syntax,
        digits: _digits,
        tabWidth: widget.tabWidth,
        sideBySide: sideBySide,
        glyphs: glyphs,
        marks: marks,
        segmenter: segmenterOf(context),
        width: width,
      );
      _paint = paint;
      return ListView.builder(
        itemCount: rows.length,
        itemExtent: 1,
        controller: selectable ? _scroller : widget.controller,
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        itemBuilder: (context, index) => rows[index].build(
          paint,
          selectable ? _markedAt(index, paint) : null,
        ),
      );
    }

    // one tree whatever the layout: the list keeps its focus as it changes
    return _DiffSelection(
      state: this,
      child: LayoutBuilder(
        builder: (context, c) {
          final built = list(context, selectable ? c.maxWidth : 0);
          return selectable ? ExcludeSelection(child: built) : built;
        },
      ),
    );
  }
}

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

/// A line as one side shows it: [line], line [index] of [side].
final class _Half {
  _Half(this.line, this.side, this.index);

  final DiffLine line;
  final _Side side;
  final int index;
}

/// What the rows are built with.
final class _Paint {
  _Paint({
    required this.theme,
    required this.syntax,
    required this.digits,
    required this.tabWidth,
    required this.sideBySide,
    required this.glyphs,
    required this.marks,
    required this.segmenter,
    required this.width,
  });

  final DiffTheme theme;
  final SyntaxTheme syntax;
  final int digits;
  final int tabWidth;
  final bool sideBySide;
  final Glyphs glyphs;

  /// The theme's marks as the terminal draws them.
  final ThemeMarks marks;

  /// The app's segmenter for display column widths.
  final TextSegmenter segmenter;

  /// The columns of the list, side by side; 0 where it is not known.
  final int width;

  /// The column the code of a line starts at, after its gutter and sign:
  /// that of the old side, side by side; [newColumn] is the new side's.
  int get codeColumn => sideBySide ? digits + 3 : 2 * digits + 4;

  /// The column the new side starts at, side by side: the first of its
  /// pane, after the old side and the separator.
  int get rightStart {
    final separator = segmenter.width(marks.text(Marks.separator));
    final free = math.max(0, width - separator);
    return (free + 1) ~/ 2 + separator;
  }

  /// The column the code of the new side starts at, side by side: the old
  /// side is half the room the separator leaves, the odd cell its.
  int get newColumn {
    final separator = segmenter.width(marks.text(Marks.separator));
    final free = math.max(0, width - separator);
    return (free + 1) ~/ 2 + separator + digits + 3;
  }

  /// The blanks before the mark of a row of lines left out, so that it
  /// stands where the signs do.
  int get _indent => sideBySide ? digits + 1 : 2 * digits + 2;

  /// [half] after [gutter], on the background of its kind, the words
  /// [pair] says it changed marked.
  Widget line(
    _Half half,
    List<Span> gutter,
    _Pair? pair,
    _Marked? selected,
    int pane,
  ) {
    final removed = half.line.kind == DiffLineKind.removed;
    final words = switch (pair?.words) {
      null => null,
      (final before, final after) => removed ? before : after,
    };
    final (style, sign, signStyle, wordStyle) = switch (half.line.kind) {
      DiffLineKind.context => (null, ' ', theme.lineNumbers, theme.lineNumbers),
      DiffLineKind.removed => (
        theme.removed,
        '-',
        theme.removedSign,
        theme.removedWords,
      ),
      DiffLineKind.added => (
        theme.added,
        '+',
        theme.addedSign,
        theme.addedWords,
      ),
    };
    final code = _code(half, words ?? const [], wordStyle);
    return _row(style, [
      ...gutter,
      Span(sign, signStyle),
      const Span(' '),
      ...(selected == null ? code : selected.mark(code, pane: pane)),
    ]);
  }

  /// The code of [half] as it is selected and copied: each tab as the
  /// blanks it is drawn as.
  String codeText(_Half half) {
    final text = half.line.text;
    if (!text.contains('\t')) {
      return text;
    }
    var column = 0;
    return text.split('\t').indexed.map((piece) {
      final (k, part) = piece;
      final blanks = k == 0 ? 0 : tabWidth - column % tabWidth;
      column += blanks + segmenter.width(part);
      return '${' ' * blanks}$part';
    }).join();
  }

  /// The number [number] right-aligned in the gutter, a blank after it.
  Span number(int? number) =>
      Span('${'${number ?? ''}'.padLeft(digits)} ', theme.lineNumbers);

  /// The tokens of [half] as spans in the styles of [syntax], those within
  /// [words] in [wordStyle] over them, each tab as the blanks up to the
  /// next tab stop.
  List<Span> _code(_Half half, List<(int, int)> words, Style wordStyle) {
    final spans = <Span>[];
    var at = 0;
    var w = 0;
    for (final token in half.side.tokens(half.index)) {
      final style = syntax.styleOf(token.kind);
      final text = token.text;
      for (var from = 0; from < text.length;) {
        while (w < words.length && words[w].$2 <= at + from) {
          w++;
        }
        final inWord = w < words.length && words[w].$1 <= at + from;
        final end = w < words.length
            ? math.min((inWord ? words[w].$2 : words[w].$1) - at, text.length)
            : text.length;
        spans.add(
          Span(
            text.substring(from, end),
            inWord ? style.merge(wordStyle) : style,
          ),
        );
        from = end;
      }
      at += text.length;
    }
    if (!half.line.text.contains('\t')) {
      return spans;
    }
    var column = 0;
    return [
      for (final span in spans)
        Span(
          span.text.split('\t').indexed.map((piece) {
            final (k, text) = piece;
            final blanks = k == 0 ? 0 : tabWidth - column % tabWidth;
            column += blanks + segmenter.width(text);
            return '${' ' * blanks}$text';
          }).join(),
          span.style,
        ),
    ];
  }
}

/// [spans] on a line of their own, cut off at its end, in [style]: its
/// background fills the line, the rest of it is the text's; without a
/// style, on the line as it is.
Widget _row(Style? style, List<Span> spans) {
  if (style == null) {
    return Text.rich(spans, wrap: TextWrap.none);
  }
  return Box(
    style: style,
    child: Text.rich(
      spans,
      style: Style(
        fg: style.fg,
        fgAlpha: style.fgAlpha,
        underlineColor: style.underlineColor,
        attrs: style.attrs,
        attrsOff: style.attrsOff,
        link: style.link,
      ),
      wrap: TextWrap.none,
    ),
  );
}

/// A row of a [DiffView].
sealed class _Row {
  Widget build(_Paint paint, _Marked? selected);

  /// What the row selects and copies as: the text at a column of each
  /// pane it has one in.
  List<_Run> runs(_Paint paint);
}

/// The row that names [file].
final class _FileRow extends _Row {
  _FileRow(this.file);

  final FileDiff file;

  String _text(_Paint paint) {
    final FileDiff(:oldPath, :newPath) = file;
    return oldPath != null && newPath != null && oldPath != newPath
        ? '$oldPath ${paint.marks.text(Marks.arrowRight)} $newPath'
        : file.path!;
  }

  @override
  List<_Run> runs(_Paint paint) => [
    (pane: _allPanes, column: 0, text: _text(paint)),
  ];

  @override
  Widget build(_Paint paint, _Marked? selected) {
    final text = Span(_text(paint));
    return _row(paint.theme.file, selected?.mark([text], pane: 0) ?? [text]);
  }
}

/// The row that stands for [count] unchanged lines left out before a hunk
/// in [section].
final class _GapRow extends _Row {
  _GapRow(this.count, this.section);

  final int count;
  final String section;

  String _text(_Paint paint) =>
      '${paint.glyphs.omitted} $count unchanged '
      '${count == 1 ? 'line' : 'lines'}'
      '${section.isEmpty ? '' : '  $section'}';

  @override
  List<_Run> runs(_Paint paint) => [
    (pane: _allPanes, column: paint._indent, text: _text(paint)),
  ];

  @override
  Widget build(_Paint paint, _Marked? selected) {
    final text = Span(_text(paint));
    return _row(paint.theme.collapsed, [
      Span(' ' * paint._indent),
      ...?selected?.mark([text], pane: 0),
      if (selected == null) text,
    ]);
  }
}

/// A line of the unified layout: both its numbers, its sign and its code.
final class _LineRow extends _Row {
  _LineRow(this.half, this.pair);

  final _Half half;
  final _Pair? pair;

  @override
  List<_Run> runs(_Paint paint) => [
    (pane: 0, column: paint.codeColumn, text: paint.codeText(half)),
  ];

  @override
  Widget build(_Paint paint, _Marked? selected) => paint.line(
    half,
    [paint.number(half.line.oldNumber), paint.number(half.line.newNumber)],
    pair,
    selected,
    0,
  );
}

/// A row of the side-by-side layout: [left] on the old side, [right] on
/// the new one, either blank when null.
final class _PairRow extends _Row {
  _PairRow(this.left, this.right, this.pair);

  final _Half? left;
  final _Half? right;
  final _Pair? pair;

  @override
  List<_Run> runs(_Paint paint) => [
    if (left case final half?)
      (pane: 0, column: paint.codeColumn, text: paint.codeText(half)),
    if (right case final half?)
      (pane: 1, column: paint.newColumn, text: paint.codeText(half)),
  ];

  @override
  Widget build(_Paint paint, _Marked? selected) => Row(
    children: [
      Expanded(
        child: _half(paint, left, (line) => line.oldNumber, selected, 0),
      ),
      Text(paint.marks.text(Marks.separator), style: paint.theme.divider),
      Expanded(
        child: _half(
          paint,
          right,
          (line) => line.newNumber,
          selected,
          1,
        ),
      ),
    ],
  );

  Widget _half(
    _Paint paint,
    _Half? half,
    int? Function(DiffLine) number,
    _Marked? selected,
    int pane,
  ) => half == null
      ? const SizedBox()
      : paint.line(
          half,
          [paint.number(number(half.line))],
          pair,
          selected,
          pane,
        );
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

// ---------------------------------------------------------- selection --

/// The pane of a run that belongs to every pane: a file's name, a count of
/// lines left out, which span both sides.
const _allPanes = -1;

/// The part of a row in a pane: the pane, the column its text starts at in
/// the row, and the text.
typedef _Run = ({int pane, int column, String text});

/// A place in the rows of a [DiffView]: the code unit [offset] of the text
/// of row [row] in its pane, a [offset] past its end that of its end.
final class _DiffAnchor implements SelectionAnchor {
  const _DiffAnchor(this.row, this.offset);

  final int row;
  final int offset;

  @override
  int compareTo(SelectionAnchor other) {
    final o = other as _DiffAnchor;
    return row != o.row ? row.compareTo(o.row) : offset.compareTo(o.offset);
  }

  @override
  bool operator ==(Object other) =>
      other is _DiffAnchor && other.row == row && other.offset == offset;

  @override
  int get hashCode => Object.hash(row, offset);

  @override
  String toString() => '_DiffAnchor($row, $offset)';
}

/// The offset that is the end of any row's text.
const int _toEnd = 1 << 30;

/// What of a row is selected, as the row draws it.
final class _Marked {
  const _Marked(this.style, this.rangeOf);

  /// What the area merges onto the style of the text it selects.
  final Style style;

  /// The part of the text of pane `pane` selected, as offsets in it, or
  /// null for none.
  final (int, int)? Function(int pane) rangeOf;

  /// [spans], which together are the text of the pane [pane], with the part
  /// of it selected in [style] merged onto theirs.
  List<Span> mark(List<Span> spans, {required int pane}) {
    final range = rangeOf(pane);
    if (range == null) {
      return spans;
    }
    final (s, e) = range;
    final out = <Span>[];
    var at = 0;
    for (final span in spans) {
      final text = span.text;
      final from = at;
      at += text.length;
      if (at <= s || from >= e || text.isEmpty) {
        out.add(span);
        continue;
      }
      final a = math.max(s, from) - from;
      final b = math.min(e, at) - from;
      if (a > 0) {
        out.add(Span(text.substring(0, a), span.style));
      }
      out.add(Span(text.substring(a, b), span.style.merge(style)));
      if (b < text.length) {
        out.add(Span(text.substring(b), span.style));
      }
    }
    return out;
  }
}

/// The rows of a [DiffView] as a [SelectionArea] selects in them.
final class _DiffSelection extends SingleChildRenderObjectWidget {
  const _DiffSelection({required this.state, required Widget super.child});

  final _DiffViewState state;

  @override
  SingleChildRenderObjectElement createElement() => OneChildElement(this);

  @override
  _RenderDiffSelection createRenderObject(BuildContext context) =>
      _RenderDiffSelection(state);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderDiffSelection renderObject,
  ) {
    renderObject.state = state;
  }
}

/// Its child, the list, as large as it, and the places in it of what a
/// [SelectionArea] selects: one place for each code unit of the text of a
/// row, the text of a row the code of each line in a pane.
final class _RenderDiffSelection extends RenderObject
    with RenderObjectWithChildMixin, SelectableSurface {
  _RenderDiffSelection(this.state);

  _DiffViewState state;

  bool get _ready =>
      state.widget.selectable && state._paint != null && state._rows.isNotEmpty;

  @override
  bool get hasSelectableContent => _ready;

  @override
  SelectionAnchor? get firstSelectionAnchor =>
      _ready ? const _DiffAnchor(0, 0) : null;

  @override
  SelectionAnchor? get lastSelectionAnchor =>
      _ready ? _DiffAnchor(state._rows.length - 1, _toEnd) : null;

  @override
  SurfaceHit? hitTestSelection(
    int x,
    int y, {
    SelectionGranularity granularity = SelectionGranularity.grapheme,
    int? paneLock,
    WordRange? words,
  }) {
    if (!_ready) {
      return null;
    }
    final paint = state._paint!;
    final rows = state._rows;
    final top = state._scroller.hasClients
        ? state._scroller.position.pixels
        : 0;
    final sideBySide = paint.sideBySide;
    final pane = sideBySide
        ? (paneLock ?? (x >= paint.rightStart ? 1 : 0))
        : null;
    SurfaceHit at(int row, int from, int to) => (
      start: _DiffAnchor(row, from),
      end: _DiffAnchor(row, to),
      paneId: pane,
    );
    SurfaceHit afterRow(int row) =>
        row + 1 < rows.length ? at(row + 1, 0, 0) : at(row, _toEnd, _toEnd);
    if (y < 0) {
      return at(math.min(top, rows.length - 1), 0, 0);
    }
    final row = top + y;
    if (row >= rows.length) {
      return at(rows.length - 1, _toEnd, _toEnd);
    }
    if (y >= height) {
      return afterRow(row);
    }
    _Run? run;
    for (final r in rows[row].runs(paint)) {
      if (r.pane == _allPanes || pane == null || r.pane == pane) {
        run = r;
        break;
      }
    }
    if (run == null) {
      return at(row, 0, 0);
    }
    if (granularity == SelectionGranularity.line) {
      return at(row, 0, run.text.length);
    }
    // a column outside the locked pane is left or right of its text
    final paneStart = pane == 1 ? paint.rightStart : 0;
    final paneEnd = pane == 0 ? paint.rightStart : 1 << 30;
    final lx = x - run.column;
    if (x < paneStart || lx < 0) {
      return at(row, 0, 0);
    }
    if (x >= paneEnd) {
      return afterRow(row);
    }
    final text = run.text;
    var column = 0;
    int? pending;
    for (final (a, b) in graphemeBoundaries(text)) {
      final w = paint.segmenter.width(text.substring(a, b));
      if (w == 0) {
        pending ??= a;
        continue;
      }
      if (lx < column + w) {
        var start = pending ?? a;
        var end = b;
        if (granularity == SelectionGranularity.word && words != null) {
          (start, end) = words(text, start, end);
        }
        return at(row, start, end);
      }
      column += w;
      pending = null;
    }
    return afterRow(row);
  }

  @override
  void applySelection(SurfaceSelection? selection, Pen pen) =>
      state._select(selection, pen);

  @override
  void writeSelectedText(
    SurfaceSelection selection,
    StringSink out, {
    required bool trimTrailingBlanks,
    int? maxBytes,
  }) {
    final paint = state._paint;
    if (paint == null) {
      return;
    }
    final start = selection.start as _DiffAnchor;
    final end = selection.end as _DiffAnchor;
    final pane = selection.paneId;
    final counted = CountingSink(out);
    var first = true;
    final last = math.min(end.row, state._rows.length - 1);
    for (var row = start.row; row <= last; row++) {
      // the runs in the pane; of both panes, as all the diff is selected,
      // the runs of a row are joined by a tab
      final runs = [
        for (final r in state._rows[row].runs(paint))
          if (r.pane == _allPanes || pane == null || r.pane == pane) r,
      ];
      if (runs.isEmpty) {
        continue;
      }
      if (!first) {
        if (maxBytes != null && counted.bytes + 1 > maxBytes) {
          return;
        }
        counted.write('\n');
      }
      first = false;
      for (var k = 0; k < runs.length; k++) {
        if (k > 0) {
          counted.write('\t');
        }
        final text = runs[k].text;
        final from = row == start.row ? math.min(start.offset, text.length) : 0;
        final to = row == end.row
            ? math.min(end.offset, text.length)
            : text.length;
        writeSelectedTextRange(
          text,
          from,
          math.max(from, to),
          counted,
          trim: trimTrailingBlanks,
          maxBytes: maxBytes == null ? null : maxBytes - counted.bytes,
        );
      }
      if (maxBytes != null && counted.bytes >= maxBytes) {
        return;
      }
    }
  }

  @override
  bool scrollSelectionBy(int rows, int columns) {
    final scroller = state._scroller;
    if (rows == 0 || !scroller.hasClients) {
      return false;
    }
    final p = scroller.position;
    final from = p.pixels;
    p.jumpTo(from + rows);
    return p.pixels != from;
  }

  @override
  int computeMinIntrinsicWidth(int height) =>
      child?.getMinIntrinsicWidth(height) ?? 0;

  @override
  int computeMaxIntrinsicWidth(int height) =>
      child?.getMaxIntrinsicWidth(height) ?? 0;

  @override
  int computeMinIntrinsicHeight(int width) =>
      child?.getMinIntrinsicHeight(width) ?? 0;

  @override
  int computeMaxIntrinsicHeight(int width) =>
      child?.getMaxIntrinsicHeight(width) ?? 0;

  @override
  void performLayout(BoxConstraints c) {
    final child = this.child;
    if (child == null) {
      width = c.minWidth;
      height = c.minHeight;
      return;
    }
    child.layout(c, parentUsesSize: true);
    child.parentData
      ..dx = 0
      ..dy = 0;
    width = child.width;
    height = child.height;
  }

  @override
  void paint(PaintContext ctx) {
    if (child case final child?) {
      paintChild(ctx, child);
    }
  }
}
