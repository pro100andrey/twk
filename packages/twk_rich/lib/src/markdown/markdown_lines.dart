/// A Markdown document as lines of styled text: [markdownLines].
///
/// @docImport 'markdown_view.dart';
library;

import 'dart:math' as math;

import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart' show graphemeBoundaries;

import '../highlight/highlight.dart';
import 'footnotes.dart';
import 'inline_spans.dart';
import 'layout.dart';
import 'lowering.dart';
import 'markdown_theme.dart';
import 'nodes.dart';
import 'stream.dart';
import 'syntax.dart';

// Examples can assume:
// import 'package:twk/twk.dart';
// late String readme, answer;
// late MarkdownTheme theme;

/// Renders the Markdown document [text] as lines of styled text, each
/// wrapped to [width] columns, in the styles of [theme] (the dark terminal
/// theme's unless given, as `jsonLines` takes it): for an app that draws the
/// lines itself, in a panel it cuts and colours by the cell, where a
/// [MarkdownView] (which lays out its widgets itself) cannot go. For text
/// the mouse selects, a [MarkdownView] in a `SelectionArea` is the way: it
/// copies a wrapped line whole and leaves the marks out. A line is
/// its spans; its cells are the columns of its text, with no cell beyond
/// [width], and no trailing spaces except on a line of code, which a fill
/// of the code block's style takes to [width]. An empty line, between
/// blocks, has no spans.
///
/// The document looks as [MarkdownView] shows it and is parsed, styled and
/// worded the same ([parseMarkdown], [MarkdownTheme], the same lists'
/// markers and quotes' bars and tables' lines): a paragraph or a heading
/// wraps by words (CJK text between its characters), a long word between
/// graphemes; a list item has its marker before its first line and its
/// blocks under it; a block quote has its bar down its left side; a table
/// has its columns as wide as their text, shrunk to fit [width] when they
/// are not. The styles of the spans are the whole of each: the quote's
/// style, a heading's and an emphasis's are merged in already. A link and
/// an image are hyperlinks (`Style.link`) where they lead to the web or an
/// address, as in a [MarkdownView] by default; they are not told apart
/// otherwise, as a panel of one's own has its own pointer. A block of code
/// is highlighted in the language its info string names, in the styles of
/// [MarkdownTheme.syntax], over the code block's style, with its tabs 4
/// columns apart and its lines broken between graphemes. Lines break as
/// the core breaks them ([breakLines]).
///
/// Where it differs from the widgets: the rule under a table's header
/// ends with its last column, not at the view's edge, and a column too
/// wide for [width] is shrunk by its widest cells rather than clipped, no
/// narrower than its widest character. At a [width] too narrow for its
/// decoration, or that would leave too few columns for the widest
/// character of its text, the decoration gives way and the text keeps its
/// column: a table's separators shrink to a line alone, and
/// then its last columns are left out; a quote's bar loses its space, then
/// itself; a list loses its markers and indent; a block of code its padding.
/// Only a character wider than [width] itself is beyond it.
///
/// Widths and breaks are those of [segmenter], the terminal's
/// (`segmenterOf(context)`): a plain `TextSegmenter()` counts ambiguous-wide
/// letters one column, and lines come out wider than [width] on a terminal
/// that draws them in two.
///
/// The marks (bullets, a task's box, the rule, a quote's bar, a table's
/// lines) are those of [glyphs], `Glyphs.unicode` unless given: it has no
/// context to read a theme from, so a widget passes
/// `Theme.of(context).glyphs`, as `MarkdownView` takes its own.
///
/// ```dart
/// final lines = markdownLines(TextSegmenter(), readme, 40, theme: theme);
/// ```
List<List<Span>> markdownLines(
  TextSegmenter segmenter,
  String text,
  int width, {
  MarkdownTheme? theme,
  Glyphs glyphs = Glyphs.unicode,
  MarkdownSyntax? syntax,
}) {
  assert(width > 0, 'width < 1');
  final stream = MarkdownStream(text, SettlePolicy.block, syntax);
  if (syntax?.footnotes ?? false) {
    // the footnotes come after the document
    stream.close();
  }
  return markdownBlocksToLines(
    segmenter,
    stream.blocks,
    width,
    definitions: stream.definitions,
    options: MarkdownRenderOptions(
      theme:
          theme ??
          MarkdownTheme.from(const ThemeData.terminal(Brightness.dark)),
      glyphs: glyphs,
    ),
  );
}

/// The Markdown [blocks], parsed already, as [markdownLines] shows a
/// document: each line wrapped to [width] columns, [definitions] the link
/// reference definitions their references resolve by. For the blocks that
/// settled of a stream ([MarkdownStream.takeSettled]), as they do. What the
/// document is made with is [options]'s: the styles, the marks, how code is
/// broken and which links are hyperlinks; the dark terminal theme's and the
/// rest by default.
///
/// ```dart
/// final stream = MarkdownStream(answer);
/// final lines = markdownBlocksToLines(
///   TextSegmenter(),
///   stream.blocks,
///   40,
///   definitions: stream.definitions,
/// );
/// ```
List<List<Span>> markdownBlocksToLines(
  TextSegmenter segmenter,
  List<MdBlock> blocks,
  int width, {
  Map<String, MdDefinition> definitions = const {},
  MarkdownRenderOptions? options,
}) {
  assert(width > 0, 'width < 1');
  return _Renderer(
    segmenter,
    definitions,
    footnoteNumbersOf(blocks),
    options ??
        MarkdownRenderOptions(
          theme: MarkdownTheme.from(
            const ThemeData.terminal(Brightness.dark),
          ),
        ),
  )._blocks(blocks, width, 1, 0, const Style());
}

/// The lines of one document.
final class _Renderer {
  _Renderer(this.segmenter, this.definitions, this.numbers, this.options);

  final TextSegmenter segmenter;

  final Map<String, MdDefinition> definitions;

  /// The numbers of the footnotes, null where the blocks have none.
  final Map<String, int>? numbers;
  final MarkdownRenderOptions options;
  MarkdownTheme get theme => options.theme;
  Glyphs get glyphs => options.glyphs;

  late final ThemeMarks marks =
      options.marks ?? ThemeMarks.ofObject(null, segmenter);

  // a piece of the set's lines
  String _piece({
    bool up = false,
    bool right = false,
    bool down = false,
    bool left = false,
  }) => String.fromCharCode(
    ThemeMarks.border(
      segmenter,
      glyphs.lines,
    ).glyph(up: up, right: right, down: down, left: left),
  );

  List<Span> _spans(List<MdInline> inlines) => resolveInlineRuns(
    inlines,
    definitions,
    theme,
    hyperlinks: options.hyperlinks,
    schemes: options.schemes,
    hooks: options.hooks,
    footnotes: numbers,
    optimisticFootnotes: options.optimisticFootnotes,
  ).spans;

  List<List<Span>> _blocks(
    List<MdBlock> blocks,
    int width,
    int gap,
    int depth,
    Style base,
  ) {
    final out = <List<Span>>[];
    for (final block in blocks) {
      if (out.isNotEmpty && !(block is MdCodeBlock && block.continued)) {
        for (var k = 0; k < gap; k++) {
          out.add(const []);
        }
      }
      out.addAll(_block(block, width, depth, base));
    }
    return out;
  }

  /// The lines of [block], as its hooks make them where it has any (those
  /// that make widgets are those of a view's only), and as the block itself
  /// does where not.
  List<List<Span>> _block(MdBlock block, int width, int depth, Style base) {
    final hooks = options.hooks;
    if (hooks == null) {
      return _blockOwn(block, width, depth, base);
    }
    final chrome = hooks.blockChromeBuilder?.call(block);
    var inner = width;
    Span? bar;
    if (chrome != null) {
      final columns = segmenter.width(chrome.text);
      if (columns < width) {
        inner = width - columns;
        bar = Span(chrome.text, chrome.style);
      }
    }
    final made =
        (block is MdMathBlock || block is MdCustomBlock || block is MdCodeBlock)
        ? hooks.linesBlockBuilder?.call(block)
        : null;
    final lines = made == null
        ? _blockOwn(block, inner, depth, base)
        : [for (final line in made) ..._wrap(line, inner, base)];
    return bar == null
        ? lines
        : [
            for (final line in lines) [bar, ...line],
          ];
  }

  List<List<Span>> _blockOwn(
    MdBlock block,
    int width,
    int depth,
    Style base,
  ) => switch (block) {
    MdParagraph(:final children) => _wrap(_spans(children), width, base),
    MdHeading(:final children, :final level) => _wrap(
      _spans(children),
      width,
      base.merge(theme.heading(level)),
    ),
    final MdCodeBlock code => _code(code, width, base),
    MdThematicBreak() => [
      [Span(_piece(left: true, right: true) * width, theme.rule)],
    ],
    MdBlockQuote(:final children) => _quote(children, width, depth, base),
    final MdList list => _list(list, width, depth, base),
    final MdTable table => _table(table, width, base),
    MdAlert(:final kind, :final children, :final title) => _alert(
      kind,
      title,
      children,
      width,
      depth,
      base,
    ),
    MdDefinitionList(:final items) => _definitions(
      items,
      width,
      depth,
      base,
    ),
    MdFootnoteSection(:final entries) => _footnotes(
      entries,
      width,
      depth,
      base,
    ),
    MdMathBlock() ||
    MdCustomBlock() => _blocks(lowerBlock(block), width, 1, depth, base),
  };

  /// A definition list: each term strong, its definitions in two columns
  /// from it.
  List<List<Span>> _definitions(
    List<MdDefinitionItem> items,
    int width,
    int depth,
    Style base,
  ) {
    final indent = width >= 4 ? 2 : 0;
    final out = <List<Span>>[];
    for (final item in items) {
      out.addAll(_wrap(_spans(item.term), width, base.merge(theme.strong)));
      for (final definition in item.definitions) {
        for (final line in _blocks(
          definition,
          width - indent,
          1,
          depth + 1,
          base,
        )) {
          out.add(
            line.isEmpty || indent == 0 ? line : [Span(' ' * indent), ...line],
          );
        }
      }
    }
    return out;
  }

  /// The footnotes: a rule, then each footnote after its number, `[1]`.
  List<List<Span>> _footnotes(
    List<MdFootnoteEntry> entries,
    int width,
    int depth,
    Style base,
  ) {
    final markers = [for (final entry in entries) '[${entry.number}]'];
    final columnWidth = markers.fold(
      0,
      (w, m) => math.max(w, segmenter.width(m)),
    );
    final prefix = columnWidth + 1 < width ? columnWidth + 1 : 0;
    final markerStyle = base.merge(theme.link);
    final out = <List<Span>>[
      [Span(_piece(left: true, right: true) * width, theme.rule)],
      const [],
    ];
    for (var k = 0; k < entries.length; k++) {
      final lines = _blocks(
        entries[k].children,
        width - prefix,
        1,
        depth + 1,
        base,
      );
      if (prefix == 0) {
        out.addAll(lines);
        continue;
      }
      final marker = markers[k];
      final pad = columnWidth - segmenter.width(marker);
      final first = [
        Span(marker, markerStyle),
        if (pad > 0) Span(' ' * pad),
        if (lines.isNotEmpty) const Span(' '),
      ];
      final indent = Span(' ' * prefix);
      if (lines.isEmpty) {
        out.add(first);
        continue;
      }
      for (var l = 0; l < lines.length; l++) {
        final line = lines[l];
        out.add(
          l == 0
              ? [...first, ...line]
              : line.isEmpty
              ? line
              : [indent, ...line],
        );
      }
    }
    return out;
  }

  /// An alert: its title, then its blocks, behind a bar of its kind's style.
  List<List<Span>> _alert(
    MdAlertKind kind,
    String? title,
    List<MdBlock> children,
    int width,
    int depth,
    Style base,
  ) => _quote(
    children,
    width,
    depth,
    base,
    alert: (kind: kind, title: title ?? alertTitle(kind)),
  );

  List<List<Span>> _quote(
    List<MdBlock> children,
    int width,
    int depth,
    Style base, {
    ({MdAlertKind kind, String title})? alert,
  }) {
    // the bar and the space after it, as many columns of them as leave one
    // for the text: at 2 the bar alone, at 1 neither; and fewer where the
    // text does not fit in what they leave (a wide character in a column)
    final barStyle = alert == null ? theme.quoteBar : theme.alert(alert.kind);
    final inner = alert == null ? base.merge(theme.quote) : base;
    List<List<Span>> made(int columns) => [
      if (alert != null)
        ..._wrap(
          [
            Span(
              alert.title,
              base.merge(barStyle).merge(const Style(attrs: Attr.bold)),
            ),
          ],
          columns,
          base,
        ),
      ..._blocks(children, columns, 1, depth, inner),
    ];
    var gutter = math.min(2, width - 1);
    var lines = made(width - gutter);
    while (gutter > 0 && _widest(lines) > width - gutter) {
      gutter--;
      lines = made(width - gutter);
    }
    if (gutter == 0) {
      return lines;
    }
    final bar = Span(marks.text(Marks.separator, glyphs), barStyle);
    return [
      for (final line in lines)
        [bar, if (line.isNotEmpty && gutter == 2) const Span(' '), ...line],
    ];
  }

  List<List<Span>> _list(MdList list, int width, int depth, Style base) {
    final (:markers, :column) = listMarkers(
      list,
      depth,
      glyphs,
      marks,
      segmenter,
    );
    final columnWidth = column.fold(
      0,
      (w, m) => math.max(w, segmenter.width(m)),
    );
    final ordered = list.start != null;
    final gap = list.tight ? 0 : 1;
    // no marker column where it leaves no column for the text, or too few
    // for it (a wide character in a column)
    var prefix = columnWidth + 1 < width ? columnWidth + 1 : 0;
    var items = [
      for (final item in list.items)
        _blocks(item.children, width - prefix, gap, depth + 1, base),
    ];
    if (prefix > 0 && items.any((lines) => _widest(lines) > width - prefix)) {
      prefix = 0;
      items = [
        for (final item in list.items)
          _blocks(item.children, width, gap, depth + 1, base),
      ];
    }
    final markerStyle = base.merge(theme.marker);
    final out = <List<Span>>[];
    for (var k = 0; k < list.items.length; k++) {
      if (k > 0) {
        for (var g = 0; g < gap; g++) {
          out.add(const []);
        }
      }
      final lines = items[k];
      if (prefix == 0) {
        out.addAll(lines);
        continue;
      }
      final marker = markers[k];
      final pad = columnWidth - segmenter.width(marker);
      final first = [
        if (ordered && pad > 0) Span(' ' * pad),
        Span(marker, markerStyle),
        if (!ordered && pad > 0) Span(' ' * pad),
        const Span(' '),
      ];
      final indent = Span(' ' * (columnWidth + 1));
      if (lines.isEmpty) {
        out.add(first.sublist(0, first.length - 1));
        continue;
      }
      for (var l = 0; l < lines.length; l++) {
        final line = lines[l];
        out.add(
          l == 0
              ? [...first, ...line]
              : line.isEmpty
              ? line
              : [indent, ...line],
        );
      }
    }
    return out;
  }

  /// The lines of [block], a cell in from either side on the fill of the
  /// code block's style, its tokens in its language in the styles of the
  /// theme's syntax.
  List<List<Span>> _code(MdCodeBlock block, int width, Style base) {
    final style = base.merge(theme.codeBlock);
    final source =
        block.source ?? Highlighter(languageNamed(block.language), block.code);
    final first = block.source == null ? 0 : block.firstLine;
    var rows = block.source == null ? source.lineCount : block.lineCount;
    if (block.source == null && rows > 1 && source.line(rows - 1).isEmpty) {
      rows--;
    }
    // a cell in from either side where there is room for it: from the left
    // from 2 columns, from the right from 3
    final lead = width >= 2 ? 1 : 0;
    final inner = width - lead - (width >= 3 ? 1 : 0);
    final out = <List<Span>>[];
    for (var r = 0; r < rows; r++) {
      var column = 0;
      final spans = <Span>[];
      for (final token in source.tokens(first + r)) {
        final (text, next) = _expandTabs(token.text, options.tabWidth, column);
        column = next;
        spans.add(Span(text, options.syntax.styleOf(token.kind)));
      }
      for (final piece in _wrap(spans, inner, style, wrap: options.codeWrap)) {
        final shown = piece.fold<int>(0, (w, s) => w + segmenter.width(s.text));
        final fill = width - lead - shown;
        out.add(
          _merged([
            if (lead > 0) Span(' ', style),
            ...piece,
            Span(' ' * math.max(0, fill), style),
          ]),
        );
      }
    }
    return out;
  }

  /// [spans] with adjacent ones of one style made one, and none empty.
  static List<Span> _merged(List<Span> spans) {
    final out = <Span>[];
    for (final span in spans) {
      if (span.text.isEmpty) {
        continue;
      }
      if (out.isNotEmpty && out.last.style == span.style) {
        out.last = Span(out.last.text + span.text, span.style);
      } else {
        out.add(span);
      }
    }
    return out;
  }

  /// [text] with its tabs spaces up to the next multiple of [tabWidth]
  /// columns, [from0] being the column it starts at; and the column it ends at.
  (String, int) _expandTabs(String text, int tabWidth, int from0) {
    var column = from0;
    if (!text.contains('\t')) {
      return (text, column + segmenter.width(text));
    }
    final out = StringBuffer();
    for (final (from, to) in graphemeBoundaries(text)) {
      final cluster = text.substring(from, to);
      if (cluster == '\t') {
        final n = tabWidth - column % tabWidth;
        out.write(' ' * n);
        column += n;
      } else {
        out.write(cluster);
        column += segmenter.width(cluster);
      }
    }
    return (out.toString(), column);
  }

  List<List<Span>> _table(MdTable table, int width, Style base) {
    final all = table.align.length;
    final built = [
      [for (var j = 0; j < all; j++) _spans(table.header[j])],
      for (final row in table.rows)
        [for (var j = 0; j < all; j++) _spans(row[j])],
    ];
    // what each column wants, and cannot do with less than
    final wants = List.filled(all, 0);
    final least = List.filled(all, 1);
    for (final row in built) {
      for (var j = 0; j < all; j++) {
        final size = measureCell(segmenter, row[j]);
        wants[j] = math.max(wants[j], size.wants);
        least[j] = math.max(least[j], size.least);
      }
    }
    final TableColumns(:widths, gap: sep) = computeTableColumns(
      wants: wants,
      least: least,
      available: width,
    );
    final columns = widths.length;
    final headerStyle = base.merge(theme.tableHeader);
    final header = built[0];
    final body = [for (final row in built.skip(1)) row];
    final border = Span(marks.text(Marks.separator, glyphs), theme.tableBorder);
    final across = _piece(left: true, right: true);
    final cross = _piece(up: true, right: true, down: true, left: true);
    List<List<Span>> row(List<List<Span>> cells, Style style) {
      final wrapped = [
        for (var j = 0; j < columns; j++) _wrap(cells[j], widths[j], style),
      ];
      final height = wrapped.fold(0, (h, c) => math.max(h, c.length));
      return [
        for (var l = 0; l < height; l++)
          _trimmed([
            for (var j = 0; j < columns; j++) ...[
              if (j > 0) ...[
                if (sep > 1) const Span(' '),
                border,
                if (sep > 1) const Span(' '),
              ],
              ..._aligned(
                l < wrapped[j].length ? wrapped[j][l] : const [],
                widths[j],
                table.align[j],
              ),
            ],
          ]),
      ];
    }

    return [
      ...row(header, headerStyle),
      [
        Span(
          [
            for (var j = 0; j < columns; j++)
              (j > 0 ? (sep > 1 ? '$across$cross$across' : cross) : '') +
                  across * widths[j],
          ].join(),
          theme.tableBorder,
        ),
      ],
      for (final cells in body) ...row(cells, base),
    ];
  }

  /// The columns of the widest of [lines].
  int _widest(List<List<Span>> lines) {
    var most = 0;
    for (final line in lines) {
      var w = 0;
      for (final span in line) {
        w += segmenter.width(span.text);
      }
      most = math.max(most, w);
    }
    return most;
  }

  /// [line] without the spaces of no style that end it.
  static List<Span> _trimmed(List<Span> line) {
    var end = line.length;
    while (end > 0 &&
        line[end - 1].style == const Style() &&
        line[end - 1].text.trim().isEmpty) {
      end--;
    }
    return end == line.length ? line : line.sublist(0, end);
  }

  /// [line] in a cell [cell] columns wide.
  List<Span> _aligned(
    List<Span> line,
    int cell,
    MdAlign align,
  ) {
    final pad =
        cell - line.fold<int>(0, (w, span) => w + segmenter.width(span.text));
    final (before, after) = switch (align) {
      MdAlign.none || MdAlign.left => (0, pad),
      MdAlign.center => (pad ~/ 2, pad - pad ~/ 2),
      MdAlign.right => (pad, 0),
    };
    return [
      if (before > 0) Span(' ' * before),
      ...line,
      if (after > 0) Span(' ' * after),
    ];
  }

  /// [spans] wrapped to [width] columns, each in [base] merged under its
  /// own style, as a `Text` breaks lines ([breakLines]), by [wrap].
  List<List<Span>> _wrap(
    List<Span> spans,
    int width,
    Style base, {
    TextWrap wrap = TextWrap.word,
  }) {
    final text = spans.map((span) => span.text).join();
    final ranges = breakLines(
      segmenter,
      text,
      width,
      wrap: wrap,
    );
    final lines = <List<Span>>[];
    var k = 0; // the span the cursor is in
    var at = 0; // where span k starts in [text]
    for (final (from, to) in ranges) {
      while (k < spans.length && at + spans[k].text.length <= from) {
        at += spans[k].text.length;
        k++;
      }
      final line = <Span>[];
      var i = k;
      var start = at;
      while (i < spans.length && start < to) {
        final piece = spans[i].text;
        final a = math.max(from, start) - start;
        final b = math.min(to, start + piece.length) - start;
        if (b > a) {
          line.add(Span(piece.substring(a, b), base.merge(spans[i].style)));
        }
        start += piece.length;
        i++;
      }
      lines.add(_merged(line));
    }
    return lines;
  }
}
