/// What [MarkdownView] and [markdownLines] both lay out the same way: the
/// options a document is made with ([MarkdownRenderOptions]), its inlines
/// as spans and links ([resolveInlineRuns]) and the columns of its tables
/// ([computeTableColumns]). No widgets.
///
/// @docImport 'markdown_lines.dart';
/// @docImport 'markdown_view.dart';
library;

import 'dart:math' as math;

import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart' show TextSegmenter, graphemeBoundaries;

import '../highlight/highlight.dart';
import 'inline_spans.dart';
import 'markdown_theme.dart';
import 'nodes.dart';
import 'references.dart';

// Examples can assume:
// import 'package:twk/twk.dart';

/// A set of URL schemes, immutable and equal to another with the same
/// members: what makes a link a hyperlink ([MarkdownRenderOptions.schemes]).
///
/// ```dart
/// final web = SchemeSet.of(['http', 'https']);
/// ```
final class SchemeSet {
  const SchemeSet._(this._schemes);

  /// The schemes [schemes], copied.
  factory SchemeSet.of(Iterable<String> schemes) =>
      SchemeSet._(Set.unmodifiable(schemes.toSet()));

  /// http, https and mailto: what a document from anywhere may link to.
  static const web = SchemeSet._({'http', 'https', 'mailto'});

  final Set<String> _schemes;

  /// Whether [scheme], in lower case, is in the set.
  bool contains(String scheme) => _schemes.contains(scheme);

  /// The number of schemes.
  int get length => _schemes.length;

  @override
  bool operator ==(Object other) =>
      other is SchemeSet &&
      other._schemes.length == _schemes.length &&
      other._schemes.containsAll(_schemes);

  @override
  int get hashCode {
    // the same for any order of the same members
    var sum = 0;
    for (final scheme in _schemes) {
      sum += scheme.hashCode;
    }
    return Object.hash(SchemeSet, _schemes.length, sum);
  }

  @override
  String toString() => 'SchemeSet(${_schemes.join(', ')})';
}

/// The spans a formula `$latex$` is shown as
/// ([MarkdownHooks.mathInlineBuilder]).
typedef MarkdownMathInlineBuilder = List<Span> Function(String latex);

/// The spans an inline of an extension is shown as, null for the default
/// ([MarkdownHooks.inlineBuilder]).
typedef MarkdownInlineBuilder = List<Span>? Function(MdCustomInline inline);

/// The lines a block is shown as, each a list of spans that is wrapped to the
/// width as a paragraph is; null for the default
/// ([MarkdownHooks.linesBlockBuilder]).
typedef MarkdownLinesBlockBuilder = List<List<Span>>? Function(MdBlock block);

/// What is drawn left of every row of a block: its `text`, in its `style`
/// ([MarkdownHooks.blockChromeBuilder]).
typedef MarkdownBlockChrome = ({String text, Style style});

/// The chrome of a block; null for none ([MarkdownHooks.blockChromeBuilder]).
typedef MarkdownBlockChromeBuilder = MarkdownBlockChrome? Function(
  MdBlock block,
);

/// The widget a block of code is shown as ([MarkdownHooks.codeBlockBuilders]).
typedef MarkdownCodeBlockBuilder = Widget Function(MdCodeBlock block);

/// The widget a block of mathematics is shown as
/// ([MarkdownHooks.mathBlockBuilder]).
typedef MarkdownMathBlockBuilder = Widget Function(MdMathBlock block);

/// The widget a block is shown as, null for the default
/// ([MarkdownHooks.blockBuilder]).
typedef MarkdownBlockBuilder = Widget? Function(MdBlock block);

/// How a Markdown document shows what the parser reads beyond CommonMark,
/// and what an app draws itself: hooks in two levels, which the parser knows
/// nothing of.
///
/// The first level makes text. A [mathInlineBuilder], an [inlineBuilder], a
/// [linesBlockBuilder] and a [blockChromeBuilder] answer with spans and
/// lines, which a `MarkdownView` draws in the pool of painters its text is,
/// selects and searches as its text, and [markdownLines] makes the same
/// lines of.
///
/// The second level makes widgets, which only a `MarkdownView` has, and
/// mounts each as an item of its own, whole: the rows inside are not
/// virtualized, the text in it is selected and copied by the widget, and its
/// plain text where it is not mounted. A block still open in a stream is
/// shown as it is without the hooks of this level, [blockBuilder] excepted,
/// which is asked about each version of any block and answers null for what
/// it does not draw: a diagram of half its source is rarely worth drawing,
/// and a widget made again for each piece of text is not kept mounted.
///
/// Equal when each builder is the same function and the maps have the same
/// builders, so that what was made with one is kept while the next is [==]
/// it: keep the builders in fields, not in closures made at each build.
///
/// ```dart
/// final hooks = MarkdownHooks(
///   mathInlineBuilder: (latex) => [Span(latex, const Style(fg: Color.red))],
///   codeBlockBuilders: {
///     'chart': (block) => Text('a chart of ${block.lineCount} lines'),
///   },
/// );
/// ```
final class MarkdownHooks {
  /// Hooks of the builders given.
  const MarkdownHooks({
    this.mathInlineBuilder,
    this.inlineBuilder,
    this.linesBlockBuilder,
    this.blockChromeBuilder,
    this.codeBlockBuilders = const {},
    this.mathBlockBuilder,
    this.blockBuilder,
  });

  /// What a formula `$latex$` is shown as; null shows its source in the
  /// style of code.
  final MarkdownMathInlineBuilder? mathInlineBuilder;

  /// What an [MdCustomInline] of an inline extension is shown as; null, or
  /// where it answers null, shows its children, or its source.
  final MarkdownInlineBuilder? inlineBuilder;

  /// What a block that the parser's syntax has no look of its own for, an
  /// [MdMathBlock] or an [MdCustomBlock], and a block of code, is shown as,
  /// in lines of text; null, or where it answers null, shows a formula or a
  /// block of code as code, a custom block as its children.
  final MarkdownLinesBlockBuilder? linesBlockBuilder;

  /// What is drawn left of the rows of each block, a bar of a color of a
  /// callout, say; null, or where it answers null, draws nothing. The bar
  /// takes the width of its text from the block's
  /// width, where it fits.
  final MarkdownBlockChromeBuilder? blockChromeBuilder;

  /// The widgets that show blocks of code by their language (the first word
  /// of the info string: `mermaid`, `dot`, `chart`), once they are closed.
  final Map<String, MarkdownCodeBlockBuilder> codeBlockBuilders;

  /// The widget that shows a block of mathematics, once it is closed.
  final MarkdownMathBlockBuilder? mathBlockBuilder;

  /// The widget that shows any block, asked before the others; null for
  /// each block it does not draw.
  final MarkdownBlockBuilder? blockBuilder;

  @override
  bool operator ==(Object other) {
    if (other is! MarkdownHooks ||
        !identical(other.mathInlineBuilder, mathInlineBuilder) ||
        !identical(other.inlineBuilder, inlineBuilder) ||
        !identical(other.linesBlockBuilder, linesBlockBuilder) ||
        !identical(other.blockChromeBuilder, blockChromeBuilder) ||
        !identical(other.mathBlockBuilder, mathBlockBuilder) ||
        !identical(other.blockBuilder, blockBuilder) ||
        other.codeBlockBuilders.length != codeBlockBuilders.length) {
      return false;
    }
    for (final MapEntry(:key, :value) in codeBlockBuilders.entries) {
      if (!identical(other.codeBlockBuilders[key], value)) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    mathInlineBuilder == null ? 0 : identityHashCode(mathInlineBuilder),
    inlineBuilder == null ? 0 : identityHashCode(inlineBuilder),
    linesBlockBuilder == null ? 0 : identityHashCode(linesBlockBuilder),
    blockChromeBuilder == null ? 0 : identityHashCode(blockChromeBuilder),
    mathBlockBuilder == null ? 0 : identityHashCode(mathBlockBuilder),
    blockBuilder == null ? 0 : identityHashCode(blockBuilder),
    codeBlockBuilders.length,
  );
}

/// What a Markdown document is made into lines or widgets with: the styles,
/// the marks, how code is broken and which links are hyperlinks. Equal when
/// all of it is, so that what was made with one can be kept while the next
/// is [==] it.
///
/// ```dart
/// final options = MarkdownRenderOptions(
///   theme: MarkdownTheme.from(const ThemeData.terminal(Brightness.dark)),
///   tabWidth: 2,
/// );
/// final lines = markdownBlocksToLines(
///   TextSegmenter(),
///   parseMarkdown('# A\n\n```\n\tb\n```'),
///   20,
///   options: options,
/// );
/// ```
final class MarkdownRenderOptions {
  /// Options with [theme], and the rest as a document shown plain has it.
  const MarkdownRenderOptions({
    required this.theme,
    this.syntaxTheme,
    this.glyphs = Glyphs.unicode,
    this.marks,
    this.codeWrap = TextWrap.grapheme,
    this.tabWidth = 4,
    this.hyperlinks = true,
    this.schemes = SchemeSet.web,
    this.imageBuilder,
    this.hooks,
    this.optimisticFootnotes = false,
  }) : assert(tabWidth > 0, 'tabWidth < 1');

  /// The styles of the parts of the document.
  final MarkdownTheme theme;

  /// The syntax theme of an enclosing scope that code is highlighted in
  /// before the [theme]'s own; null for none.
  final SyntaxTheme? syntaxTheme;

  /// The marks' glyphs: bullets, the box of a task, bars and lines.
  final Glyphs glyphs;

  /// What measures the marks; null for the plain segmenter's.
  final ThemeMarks? marks;

  /// How the lines of a block of code are broken.
  final TextWrap codeWrap;

  /// The columns a tab of code moves to the next multiple of.
  final int tabWidth;

  /// Whether a link is a hyperlink (OSC 8) to its destination.
  final bool hyperlinks;

  /// The schemes of the destinations that are hyperlinks.
  final SchemeSet schemes;

  /// What shows a paragraph of one image as a widget, given its source,
  /// its description and its title; null shows the description as a link.
  /// A `MarkdownView` only: the lines of [markdownLines] have no widgets.
  final Widget Function(String source, String alt, String? title)? imageBuilder;

  /// How what the parser reads beyond CommonMark, and what an app draws
  /// itself, is shown; null for none. The hooks that make widgets are those
  /// of a `MarkdownView` only: the lines of [markdownLines] have none.
  final MarkdownHooks? hooks;

  /// Whether a reference to a footnote that has no number (the document
  /// has no footnotes after its end: a stream not closed yet) is a badge,
  /// `[^label]` in the link style, or the text it is. The reference to a
  /// footnote of the document shows the number the footnotes at its end
  /// have, `[1]`; one to a footnote the document does not define is the
  /// text, whatever this is.
  final bool optimisticFootnotes;

  /// The syntax theme code is highlighted in: the scope's, else the
  /// theme's.
  SyntaxTheme get syntax => syntaxTheme ?? theme.syntax;

  @override
  bool operator ==(Object other) =>
      other is MarkdownRenderOptions &&
      other.theme == theme &&
      other.syntaxTheme == syntaxTheme &&
      other.glyphs == glyphs &&
      identical(other.marks, marks) &&
      other.codeWrap == codeWrap &&
      other.tabWidth == tabWidth &&
      other.hyperlinks == hyperlinks &&
      other.schemes == schemes &&
      identical(other.imageBuilder, imageBuilder) &&
      other.hooks == hooks &&
      other.optimisticFootnotes == optimisticFootnotes;

  @override
  int get hashCode => Object.hash(
    theme,
    syntaxTheme,
    glyphs,
    marks == null ? 0 : identityHashCode(marks),
    codeWrap,
    tabWidth,
    hyperlinks,
    schemes,
    imageBuilder == null ? 0 : identityHashCode(imageBuilder),
    hooks,
    optimisticFootnotes,
  );
}

/// The inlines of a block as it shows them: its `spans` in their styles,
/// the `links` and images among them, an outer link after what it holds
/// (`linkAt` answers the outermost), and the
/// definitions its references were resolved by (`used`, by the label; a
/// value null for a label no definition has), null where it has no
/// reference.
typedef InlineRuns = ({
  List<Span> spans,
  List<InlineLink> links,
  Map<String, MdDefinition?>? used,
});

/// [inlines] resolved by [definitions] and made spans in the styles of
/// [theme], with their links and the definitions they used, as one call:
/// what the widgets and the lines both make of a paragraph, a heading or a
/// table cell. A link and an image are hyperlinks where [hyperlinks] and
/// their scheme is one of [schemes].
InlineRuns resolveInlineRuns(
  List<MdInline> inlines,
  Map<String, MdDefinition> definitions,
  MarkdownTheme theme, {
  bool hyperlinks = true,
  SchemeSet schemes = SchemeSet.web,
  MarkdownHooks? hooks,
  Map<String, int>? footnotes,
  bool optimisticFootnotes = false,
}) {
  final used = <String, MdDefinition?>{};
  final resolved = resolveInlines(inlines, definitions, uses: used);
  final links = <InlineLink>[];
  final spans = _inlineSpans(
    resolved,
    theme,
    hyperlinks: hyperlinks,
    schemes: schemes,
    links: links,
    hooks: hooks,
    footnotes: footnotes,
    optimisticFootnotes: optimisticFootnotes,
  );
  return (
    spans: spans,
    links: links,
    used: used.isEmpty ? null : used,
  );
}

/// The length of a text from which it is a span of its own.
const _ownSpanUnits = 256;

/// [inlines], resolved already, as spans in the styles of [theme]: adjacent
/// runs of one style are one span, but for a text of 256 units or more,
/// which is one of its own and copied no more; a link and an image a
/// hyperlink to their destination where [hyperlinks] and its scheme is one
/// of [schemes]. Adds
/// the links and images to [links], an outer link after what it holds, with
/// the text they cover; an image in a link is no hyperlink of its own.
List<Span> _inlineSpans(
  List<MdInline> inlines,
  MarkdownTheme theme, {
  required bool hyperlinks,
  required SchemeSet schemes,
  required List<InlineLink> links,
  MarkdownHooks? hooks,
  Map<String, int>? footnotes,
  bool optimisticFootnotes = false,
}) {
  bool hyperlinked(String destination) {
    if (!hyperlinks) {
      return false;
    }
    final scheme = Uri.tryParse(destination)?.scheme ?? '';
    return scheme.isNotEmpty && schemes.contains(scheme.toLowerCase());
  }

  final out = <Span>[];
  var length = 0;
  // the run of one style being put together, in a buffer: a span made
  // anew at each piece would copy the run each time, a paragraph of many
  // lines quadratic in them
  final run = StringBuffer();
  Style? runStyle;
  void flush() {
    if (runStyle case final style?) {
      out.add(Span(run.toString(), style));
      run.clear();
      runStyle = null;
    }
  }

  void put(String text, Style style) {
    length += text.length;
    if (text.length >= _ownSpanUnits) {
      // a long text is a span as it is, not copied into the run: a
      // paragraph streamed in holds its text in a few of them
      flush();
      out.add(Span(text, style));
      return;
    }
    if (runStyle != style) {
      flush();
      runStyle = style;
    }
    run.write(text);
  }

  var inLink = 0;
  void add(List<MdInline> inlines, Style style) {
    for (final inline in inlines) {
      switch (inline) {
        case MdText(:final text):
          put(text, style);
        case MdCode(:final code):
          put(code, style.merge(theme.code));
        case MdFootnoteRef(:final label):
          if (footnotes?[normalizeLabel(label)] case final number?) {
            put('[$number]', style.merge(theme.link));
          } else if (footnotes == null && optimisticFootnotes) {
            put('[^$label]', style.merge(theme.link));
          } else {
            put('[^$label]', style);
          }
        case MdMathInline(:final latex):
          if (hooks?.mathInlineBuilder case final build?) {
            for (final span in build(latex)) {
              put(span.text, style.merge(span.style));
            }
          } else {
            put(latex, style.merge(theme.code));
          }
        case final MdCustomInline custom:
          final children = custom.children;
          if (hooks?.inlineBuilder?.call(custom) case final made?) {
            for (final span in made) {
              put(span.text, style.merge(span.style));
            }
          } else if (children.isEmpty) {
            put(custom.raw, style);
          } else {
            add(children, style);
          }
        case MdEmphasis(:final children):
          add(children, style.merge(theme.emphasis));
        case MdStrong(:final children):
          add(children, style.merge(theme.strong));
        case MdStrikethrough(:final children):
          add(children, style.merge(theme.strikethrough));
        case MdLink(:final destination, :final title, :final children):
          final start = length;
          final shown = style.merge(theme.link);
          inLink++;
          add(
            children,
            hyperlinked(destination)
                ? shown.merge(Style(link: destination))
                : shown,
          );
          inLink--;
          links.add((
            start: start,
            end: length,
            destination: destination,
            title: title,
          ));
        case MdImage(:final source, :final title, :final alt):
          final start = length;
          final shown = style.merge(theme.image);
          put(
            alt.isEmpty ? source : alt,
            // inside a link the link's destination is the image's too
            inLink == 0 && hyperlinked(source)
                ? shown.merge(Style(link: source))
                : shown,
          );
          links.add((
            start: start,
            end: length,
            destination: source,
            title: title,
          ));
        case MdReference(:final children):
          // none is left once resolved
          add(children, style);
        case MdSoftBreak():
          put(' ', style);
        case MdHardBreak():
          put('\n', style);
      }
    }
  }

  add(inlines, const Style());
  flush();
  return out;
}

/// The columns of a table: the [widths] of those shown, [gap] cells between
/// two.
final class TableColumns {
  /// Columns [widths] wide, [gap] apart.
  const TableColumns(this.widths, this.gap);

  /// The width of each column shown; fewer than the table has where the
  /// room is too narrow for them all.
  final List<int> widths;

  /// The cells between two columns.
  final int gap;

  /// The columns and the gaps together.
  int get total {
    var sum = 0;
    for (final w in widths) {
      sum += w;
    }
    return sum + (widths.length > 1 ? gap * (widths.length - 1) : 0);
  }

  @override
  bool operator ==(Object other) {
    if (other is! TableColumns ||
        other.gap != gap ||
        other.widths.length != widths.length) {
      return false;
    }
    for (var j = 0; j < widths.length; j++) {
      if (other.widths[j] != widths[j]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(gap, Object.hashAll(widths));

  @override
  String toString() => 'TableColumns($widths, gap: $gap)';
}

/// The columns of a table whose columns each want [wants] cells (their
/// widest line) and cannot do with fewer than [least] (their widest
/// grapheme), in [available] cells; as wide as they want where [available]
/// is null.
///
/// Where they do not fit, the widest are given up first, all of them to
/// one width, none below its [least]: the widths are the water-filling of
/// the room over the columns, found by sorting their bounds, in
/// O(C log C). The gap is [gap] cells, and a cell where the [least]s do
/// not fit with it. Where they do not fit with that either, the last
/// columns are left out, as many as it takes, but never the first.
///
/// ```dart
/// final columns = computeTableColumns(
///   wants: [5, 40],
///   least: [1, 1],
///   available: 30,
/// );
/// // widths [5, 22], gap 3
/// ```
TableColumns computeTableColumns({
  required List<int> wants,
  required List<int> least,
  int? available,
  int gap = 3,
}) {
  assert(wants.length == least.length, 'a least for each want');
  final count = wants.length;
  // lo <= hi, both at least a cell
  final lo = List<int>.filled(count, 1);
  final hi = List<int>.filled(count, 1);
  var floors = 0;
  for (var j = 0; j < count; j++) {
    lo[j] = math.max(1, least[j]);
    hi[j] = math.max(lo[j], wants[j]);
    floors += lo[j];
  }
  if (available == null || count == 0) {
    return TableColumns(hi, gap);
  }
  final g = floors + gap * (count - 1) <= available ? gap : math.min(gap, 1);
  // the columns whose least widths fit, the first always
  var shown = 0;
  for (var used = 0; shown < count; shown++) {
    used += lo[shown] + (shown > 0 ? g : 0);
    if (used > available) {
      break;
    }
  }
  shown = math.max(shown, 1);
  final target = available - g * (shown - 1);
  var wantTotal = 0;
  var leastTotal = 0;
  for (var j = 0; j < shown; j++) {
    wantTotal += hi[j];
    leastTotal += lo[j];
  }
  if (wantTotal <= target) {
    return TableColumns(hi.sublist(0, shown), g);
  }
  if (leastTotal >= target) {
    return TableColumns(lo.sublist(0, shown), g);
  }
  // each column is clamp(level, lo, hi): the room used grows with the level
  // by the number of columns whose clamp it is within, found between the
  // sorted bounds
  final bounds = <int>[];
  for (var j = 0; j < shown; j++) {
    if (hi[j] > lo[j]) {
      bounds
        ..add(lo[j] << 1 | 1) // a column starts to grow
        ..add(hi[j] << 1); // and stops
    }
  }
  bounds.sort();
  var level = 0;
  var used = leastTotal;
  var growing = 0;
  var left = 0;
  for (final bound in bounds) {
    final at = bound >> 1;
    if (growing > 0) {
      final gain = growing * (at - level);
      if (used + gain > target) {
        break;
      }
      used += gain;
    }
    level = at;
    growing += bound & 1 == 1 ? 1 : -1;
  }
  // the last segment, where the room runs out
  left = target - used;
  if (growing > 0) {
    level += left ~/ growing;
    left -= (left ~/ growing) * growing;
  }
  final widths = List<int>.filled(shown, 0);
  for (var j = 0; j < shown; j++) {
    widths[j] = math.min(hi[j], math.max(lo[j], level));
  }
  // what is left over, a cell each, to the last of the columns that could
  // be a cell wider
  for (var j = shown - 1; j >= 0 && left > 0; j--) {
    if (lo[j] <= level && hi[j] > level) {
      widths[j]++;
      left--;
    }
  }
  return TableColumns(widths, g);
}

/// What a cell of a table is as wide as: its widest line (`wants`) and its
/// widest grapheme (`least`, at least 1), in the columns [segmenter]
/// counts.
({int wants, int least}) measureCell(
  TextSegmenter segmenter,
  List<Span> spans,
) {
  var wants = 0;
  var least = 1;
  var line = 0;
  for (final span in spans) {
    final text = span.text;
    if (_isPlain(text)) {
      line += text.length;
      continue;
    }
    var from = 0;
    while (true) {
      final nl = text.indexOf('\n', from);
      final piece = nl < 0 ? text.substring(from) : text.substring(from, nl);
      line += segmenter.width(piece);
      if (!_isPlain(piece)) {
        for (final (a, b) in graphemeBoundaries(piece)) {
          least = math.max(least, segmenter.width(piece.substring(a, b)));
        }
      }
      if (nl < 0) {
        break;
      }
      wants = math.max(wants, line);
      line = 0;
      from = nl + 1;
    }
  }
  return (wants: math.max(wants, line), least: least);
}

/// Whether [text] is printable ASCII only: each of its code units a cluster
/// of a cell.
bool _isPlain(String text) {
  for (var k = 0; k < text.length; k++) {
    final c = text.codeUnitAt(k);
    if (c < 0x20 || c > 0x7E) {
      return false;
    }
  }
  return true;
}
