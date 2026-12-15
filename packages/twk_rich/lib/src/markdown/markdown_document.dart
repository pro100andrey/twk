/// A Markdown document as a [RichDocument]: [MarkdownDocument], what a
/// `MarkdownView` shows in a `RichViewport`.
///
/// @docImport 'markdown_view.dart';
library;

import 'dart:collection' show HashSet;
import 'dart:math' as math;

import 'package:twk/twk.dart';

import '../document/document.dart';
import '../highlight/highlight.dart';
import 'code_source.dart';
import 'footnotes.dart';
import 'inline_spans.dart';
import 'layout.dart';
import 'lowering.dart';
import 'markdown_theme.dart';
import 'nodes.dart';
import 'references.dart';
import 'stream.dart';
import 'streamed.dart';

// ---------------------------------------------------------------- shared --

/// The labels of references a row was made with, by [normalizeLabel], and
/// the definition each had then: null for none.
typedef Uses = Map<String, MdDefinition?>;

/// Whether each label of [uses] is defined in [definitions] as it says.
bool definedAs(Uses? uses, Map<String, MdDefinition> definitions) {
  if (uses == null || uses.isEmpty) {
    return true;
  }
  for (final MapEntry(:key, :value) in uses.entries) {
    if (definitions[key] != value) {
      return false;
    }
  }
  return true;
}

/// Adds the labels of the references in [inlines] to [uses], each with
/// its definition in [definitions].
void referIn(
  List<MdInline> inlines,
  Map<String, MdDefinition> definitions,
  Uses uses,
) {
  for (final inline in inlines) {
    switch (inline) {
      case MdReference(:final label, :final children):
        final key = normalizeLabel(label);
        uses[key] = definitions[key];
        referIn(children, definitions, uses);
      case MdEmphasis(:final children) ||
          MdStrong(:final children) ||
          MdStrikethrough(:final children) ||
          MdLink(:final children) ||
          MdImage(:final children) ||
          MdCustomInline(:final children):
        referIn(children, definitions, uses);
      case MdText() ||
          MdCode() ||
          MdSoftBreak() ||
          MdHardBreak() ||
          MdFootnoteRef() ||
          MdMathInline():
        break;
    }
  }
}

/// Whether [inlines] have a link or an image, or a reference that
/// [definitions] makes one.
bool _hasLink(List<MdInline> inlines, Map<String, MdDefinition> definitions) {
  for (final inline in inlines) {
    switch (inline) {
      case MdLink() || MdImage():
        return true;
      case MdReference(:final label, :final children):
        if (definitions.containsKey(normalizeLabel(label)) ||
            _hasLink(children, definitions)) {
          return true;
        }
      case MdEmphasis(:final children) ||
          MdStrong(:final children) ||
          MdStrikethrough(:final children) ||
          MdCustomInline(:final children):
        if (_hasLink(children, definitions)) {
          return true;
        }
      case MdText() ||
          MdCode() ||
          MdSoftBreak() ||
          MdHardBreak() ||
          MdFootnoteRef() ||
          MdMathInline():
        break;
    }
  }
  return false;
}

/// The characters [inlines] show, about.
int _length(List<MdInline> inlines) {
  var n = 0;
  for (final inline in inlines) {
    n += switch (inline) {
      MdText(:final text) => text.length,
      MdCode(:final code) => code.length,
      MdFootnoteRef(:final label) => label.length + 3,
      MdMathInline(:final latex) => latex.length,
      MdImage(:final alt, :final source) =>
        alt.isEmpty ? source.length : alt.length,
      MdEmphasis(:final children) ||
      MdStrong(:final children) ||
      MdStrikethrough(:final children) ||
      MdLink(:final children) ||
      MdReference(:final children) ||
      MdCustomInline(:final children) => _length(children),
      MdSoftBreak() || MdHardBreak() => 1,
    };
  }
  return n;
}

/// The title row of each kind of alert.
final Map<MdAlertKind, List<MdInline>> _alertTitles = {
  for (final kind in MdAlertKind.values) kind: [MdText(alertTitle(kind))],
};

/// The marker column of a frame that only indents.
const _indentColumn = [' '];

/// What no row is first in.
const int _none = 1 << 30;

// ---------------------------------------------------------------- frames --

/// What a row is inside: a quote, or a list item.
sealed class _Frame {
  const _Frame();
}

/// Inside a block quote: a bar down its rows.
final class _QuoteFrame extends _Frame {
  /// A quote whose bar is drawn with [pen], the theme's quote bar where
  /// null: an alert's is its kind's.
  const _QuoteFrame([this.pen]);

  final Pen? pen;

  static const instance = _QuoteFrame();

  @override
  bool operator ==(Object other) => other is _QuoteFrame && other.pen == pen;

  @override
  int get hashCode => Object.hash(_QuoteFrame, pen);
}

/// Inside a list item: its marker before its first row.
final class _ItemFrame extends _Frame {
  const _ItemFrame(
    this.marker,
    this.column,
    this.columnKey,
    this.ordered,
    this.pen,
  );

  final String marker;

  /// The markers the column of the list is as wide as the widest of.
  final List<String> column;
  final String columnKey;
  final bool ordered;
  final Pen pen;

  @override
  bool operator ==(Object other) =>
      other is _ItemFrame &&
      other.marker == marker &&
      other.columnKey == columnKey &&
      other.ordered == ordered &&
      other.pen == pen;

  @override
  int get hashCode => Object.hash(marker, columnKey, ordered);
}

/// Inside a block that [MarkdownHooks.blockChromeBuilder] gave chrome: its
/// text before each row.
final class _BarFrame extends _Frame {
  const _BarFrame(this.text, this.pen);

  final String text;
  final Pen pen;

  @override
  bool operator ==(Object other) =>
      other is _BarFrame && other.text == text && other.pen == pen;

  @override
  int get hashCode => Object.hash(_BarFrame, text, pen);
}

bool _sameFrames(List<_Frame> a, List<_Frame> b) {
  if (identical(a, b)) {
    return true;
  }
  if (a.length != b.length) {
    return false;
  }
  for (var k = 0; k < a.length; k++) {
    if (a[k] != b[k]) {
      return false;
    }
  }
  return true;
}

// ------------------------------------------------------------------ rows --

/// One item of the document, before it is built for a width.
sealed class _Row {
  _Row(this.frames, this.firstFrom, this.base);

  /// What it is inside, the outermost first.
  final List<_Frame> frames;

  /// The first frame it is the first row of; at or past the number of
  /// frames for none.
  final int firstFrom;

  /// The style the quotes around it give its text.
  final Style base;

  Object? _key;

  /// The item key of the row: the row itself, or, for an open row that took
  /// the place of one the last pass made, the key of that one, so the
  /// viewport keeps the painters of a paragraph that grows by pieces.
  Object get key => _key ?? this;

  /// Whether this row can take [old]'s place under its key: the same kind
  /// of row, a heading for a heading.
  bool _replaces(_Row old) {
    final me = this;
    if (me.runtimeType != old.runtimeType) {
      return false;
    }
    return me is! _Para ||
        (me.heading == null) == ((old as _Para).heading == null);
  }
}

/// A blank row, or the marker of an empty list item.
final class _Gap extends _Row {
  _Gap(super.frames, super.firstFrom, super.base);
}

/// A paragraph or a heading: wrapped text.
final class _Para extends _Row {
  _Para(
    super.frames,
    super.firstFrom,
    super.base,
    this.inlines,
    this.style, {
    required this.linked,
    this.heading,
  });

  final List<MdInline> inlines;

  /// The style under the spans: a heading's.
  final Style style;

  final MdHeading? heading;

  final bool linked;

  InlineRuns? runs;
  int? length;
}

/// An image of a paragraph of its own, shown by a widget.
final class _ImageRow extends _Row {
  _ImageRow(
    super.frames,
    super.firstFrom,
    super.base,
    this.source,
    this.alt,
    this.title,
  );

  final String source;
  final String alt;
  final String? title;
}

/// A line of text that [MarkdownHooks.linesBlockBuilder] made.
final class _SpanRow extends _Row {
  _SpanRow(super.frames, super.firstFrom, super.base, this.spans);

  final List<Span> spans;
}

/// A block that a hook shows as a widget, whole: its [plainText] is what a
/// copy takes where it is not mounted.
final class _WidgetRow extends _Row {
  _WidgetRow(
    super.frames,
    super.firstFrom,
    super.base,
    this.widget,
    this.plainText,
  );

  final Widget widget;
  final String plainText;
}

/// A thematic break.
final class _Rule extends _Row {
  _Rule(super.frames, super.firstFrom, super.base);
}

/// What the lines of a block of code share: their highlighter, which a
/// stream's block gives the lines that come after those it has, and the
/// rows made of them.
final class _CodeData {
  _CodeData(Language language, MdCodeBlock block)
    : code = FedCode(language, block),
      source = null,
      first = 0 {
    _count(code!.source.lineCount);
  }

  /// The lines [from] to [to] of [source], a highlighter that a stream
  /// keeps to give the lines of a block of code that went before to its
  /// history.
  _CodeData.over(Highlighter this.source, int from, int to)
    : code = null,
      first = from {
    rows = to - from;
  }

  /// The lines as the stream's block fed them, or the highlighter a block
  /// of lines was given.
  final FedCode? code;
  final Highlighter? source;

  /// The line of the highlighter the first row is of.
  final int first;

  Highlighter get highlighter => source ?? code!.source;

  /// How many rows its lines are: the last, empty one, left out.
  late int rows;

  /// The rows made, and what they were made for; the first [stable] of
  /// them are made of lines that are as they are.
  final made = <_CodeRow>[];
  List<_Frame>? _frames;
  var _first = 0;
  Style? _base;
  var stable = 0;

  void _count(int lines) {
    var n = lines;
    if (n > 1 && highlighter.line(n - 1).isEmpty) {
      n--;
    }
    rows = n;
  }

  /// Gives the highlighter the lines [block], a later version of the block
  /// this is of, has more.
  void extend(MdCodeBlock block) {
    final from = code!.extend(block);
    if (from < stable) {
      stable = from;
    }
    _count(code!.source.lineCount);
  }

  /// Adds the rows of the lines to [out]: those of the lines as they were
  /// are the same rows as before, when they are made in the same place.
  void addRows(
    List<_Frame> frames,
    int first,
    Style base,
    List<_Row> out,
  ) {
    final same =
        _frames != null &&
        _sameFrames(_frames!, frames) &&
        _first == first &&
        _base == base;
    if (!same) {
      made.clear();
      stable = 0;
      _frames = frames;
      _first = first;
      _base = base;
    }
    if (made.length > rows) {
      made.length = rows;
    }
    if (stable < made.length) {
      made.length = stable;
    }
    for (var r = made.length; r < rows; r++) {
      made.add(
        _CodeRow(frames, r == 0 ? first : _none, base, this, this.first + r),
      );
    }
    stable = rows;
    copiedRows += made.length;
    out.addAll(made);
  }
}

/// A line of a block of code.
final class _CodeRow extends _Row {
  _CodeRow(super.frames, super.firstFrom, super.base, this.data, this.line);

  final _CodeData data;
  final int line;
}

/// What a row of a table was made into: the spans of its cells and the
/// columns each wants.
final class _TableRowMade {
  _TableRowMade(
    this.cells,
    this.cellLinks,
    this.uses, {
    required this.linked,
    required this.gen,
    required this.defsGen,
    required this.wants,
    required this.least,
  });

  final List<List<Span>> cells;
  final List<List<InlineLink>> cellLinks;
  final Uses? uses;
  final bool linked;
  int gen;
  int defsGen;
  final List<int> wants;
  final List<int> least;
}

/// What the rows of a table share: the model of the widths of its columns.
/// It changes as the table grows, and the rows made before see it so.
final class _TableData {
  _TableData(this.align);

  final List<MdAlign> align;

  /// The widest of the cells of each column, and of its narrowest part.
  List<int> wants = const [];
  List<int> least = const [];

  int? _width;
  TableColumns? _columns;

  /// The columns in [available] cells.
  TableColumns columns(int available) {
    if (_width == available && _columns != null) {
      return _columns!;
    }
    _width = available;
    return _columns = computeTableColumns(
      wants: wants,
      least: least,
      available: available,
    );
  }

  /// Sets what the columns want, and whether it is other than it was.
  bool measure(List<int> newWants, List<int> newLeast) {
    final same = _equalInts(wants, newWants) && _equalInts(least, newLeast);
    if (!same) {
      wants = newWants;
      least = newLeast;
      _columns = null;
    }
    return !same;
  }
}

bool _equalInts(List<int> a, List<int> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var k = 0; k < a.length; k++) {
    if (a[k] != b[k]) {
      return false;
    }
  }
  return true;
}

/// A row of a table: the header (`index` -1, with the rule under it), or a
/// row of its body.
final class _TableRow extends _Row {
  _TableRow(
    super.frames,
    super.firstFrom,
    super.base,
    this.data,
    this.index,
    this.made,
  );

  final _TableData data;
  final int index;
  final _TableRowMade made;
}

/// What a table keeps while it grows: the measure of the rows that are
/// finished, those of a later version of the table the same, and the rows
/// made for them.
final class _TableState {
  _TableState(this.data);

  final _TableData data;

  /// The header and then the rows, as they were last made.
  final rows = <_TableRow>[];

  /// What the rows were made for.
  List<_Frame>? frames;
  var first = 0;
  Style? base;

  /// How many of the first rows of the list the table shares are in
  /// [wants] and [least].
  var folded = 0;

  /// The revision of the definitions the rows were made by.
  var defsGen = -1;

  /// What the finished rows used of the definitions, and whether one of them
  /// has a link.
  final uses = <String, MdDefinition?>{};
  var linked = false;
  var wants = <int>[];
  var least = <int>[];
}

/// What a list keeps while it grows: the rows of its items that are closed,
/// and what they were made by, so that a piece of text costs the items
/// that are not.
final class _ListState {
  _ListState({
    required this.frames,
    required this.depth,
    required this.base,
    required this.pen,
    required this.gap,
    required this.start,
    required this.marker,
    required this.pending,
    required this.open,
    required this.glyphs,
    required this.marks,
    required this.segmenter,
    required this.columnKey,
    required this.fold,
  });

  final List<_Frame> frames;
  final int depth;
  final Style base;
  final Pen pen;
  final int gap;
  final int? start;
  final String marker;
  final int pending;
  final bool open;
  final Glyphs glyphs;
  final ThemeMarks marks;
  final TextSegmenter segmenter;
  final String columnKey;

  /// The column of the markers of the first [count] items.
  ListColumn fold;

  /// How many items the rows are of.
  var count = 0;

  /// The rows of the first [count] items, the blank rows between them
  /// included.
  final rows = <_Row>[];
  final uses = <String, MdDefinition?>{};
  var linked = false;
  List<_Para>? headings;

  /// The revision of the definitions the rows were made by.
  var defsGen = -1;
}

// ---------------------------------------------------------------- caches --

/// What a cached row list was made by.
final class _By {
  const _By(
    this.frames,
    this.pending,
    this.depth,
    this.gap,
    this.base,
    this.item,
  );

  final List<_Frame> frames;
  final int pending;
  final int depth;
  final int gap;
  final Style base;
  final _ItemFrame? item;

  bool same(_By o) =>
      pending == o.pending &&
      depth == o.depth &&
      gap == o.gap &&
      base == o.base &&
      item == o.item &&
      _sameFrames(frames, o.frames);
}

/// The blank rows between two blocks or items, and what they were made by.
final class _GapRows {
  _GapRows(this.by, this.rows);

  final _By by;
  final List<_Row> rows;
}

/// The rows made for a block or a list item, what else they were made by,
/// and the definitions their references had.
final class _Made {
  _Made(
    this.rows,
    this.by,
    this.uses,
    this.headings, {
    required this.linked,
    required this.gen,
    required this.defsGen,
    required this.open,
  });

  final List<_Row> rows;
  final _By by;
  final Uses? uses;
  final List<_Para>? headings;
  final bool linked;
  int gen;
  int defsGen;

  /// Whether the node was among the blocks not settled, which hooks show
  /// otherwise than the same blocks settled.
  final bool open;
}

/// Where the rows of a node are put together.
final class _Sink {
  final rows = <_Row>[];
  final uses = <String, MdDefinition?>{};
  var linked = false;
  List<_Para>? headings;
  int pending = _none;

  /// The first-ness of the row about to be made.
  int take() {
    final p = pending;
    pending = _none;
    return p;
  }
}

// -------------------------------------------------------------- document --

/// The document of a [MarkdownView]: its blocks flattened into one item
/// per paragraph, heading, line of code, row of a table, rule and blank
/// row, each built only when it is in view, at the width it is built for.
/// A list item's marker and a quote's bar are the chrome of the rows
/// inside it.
final class MarkdownDocument extends RichDocument {
  /// An empty document.
  MarkdownDocument();

  final _log = DocChangeLog(capacity: 256);

  // The rows are those of the blocks settled, which only grow while the
  // blocks of a stream settle, and those of the blocks that are not. A
  // piece of text added to a stream changes the second, and the first
  // is not looked at.
  var _srows = <_Row>[];
  var _orows = const <_Row>[];

  // the first of the rows of [_srows] that [_sindex] knows, and the index
  // of each
  final _sindex = Map<Object, int>.identity();
  var _indexed = 0;

  // how many blocks [_srows] has the rows of, and whether it has any row
  var _settledBlocks = 0;
  var _settledEmitted = false;
  var _settledLinked = false;
  final _settledHeadings = <_Para>[];
  var _openLinked = false;
  var _openHeadings = const <_Para>[];

  late MarkdownRenderOptions _options;
  late TextSegmenter _segmenter;
  late ThemeMarks _marks;
  var _definitions = const <String, MdDefinition>{};

  // the section of the footnotes the blocks end with and the numbers it
  // gives the footnotes, which the references show: null before the
  // stream is closed
  MdFootnoteSection? _section;
  Map<String, int>? _numbers;
  Object? _madeWith;
  var _width = 80;

  // what measures the markers: the viewport's, the terminal's
  late TextSegmenter _seg;

  // the rows made, by their node
  final _made = Map<Object, _Made>.identity();
  final _rowsMade = Map<Object, _TableRowMade>.identity();
  var _codes = Expando<_CodeData>('codes');
  var _tables = Expando<_TableState>('tables');
  var _lists = Expando<_ListState>('lists');
  var _gaps = Expando<_GapRows>('gaps');
  var _lineages = Expando<_CodeData>('lineages');
  var _gen = 0;
  var _visited = 0;
  var _rowsVisited = 0;

  // the nodes the last pass over the blocks not settled made or took from
  // [_made]: those that this pass did not are not needed again
  var _openNodes = <Object>[];
  var _nodes = <Object>[];
  var _collect = false;

  // the tables whose columns this pass changed
  var _widened = <_TableState>[];

  // what a stream's definitions were, by their revision, which row made
  // by the same needs no look at
  var _defsGen = 0;
  var _streamed = false;
  MarkdownStream? _source;

  /// Whether a row has a link or an image.
  bool get linked => _settledLinked || _openLinked;

  /// The rows' headings, by their nodes, of the settled blocks.
  final _headingRows = Map<MdHeading, _Para>.identity();

  /// Makes the document the rows of [blocks], their references resolved by
  /// [definitions], what [options] and [segmenter] say: the rows a block
  /// keeps are the same rows as before, unless a definition one of its
  /// references uses changed.
  void update(
    List<MdBlock> blocks, {
    required Map<String, MdDefinition> definitions,
    required MarkdownRenderOptions options,
    required TextSegmenter segmenter,
    required ThemeMarks marks,
    required Object madeWith,
  }) {
    _source = null;
    final reset = _begin(options, segmenter, marks, madeWith, definitions);
    _numberFootnotes(blocks);
    _streamed = false;
    _defsGen = 0;
    final sink = _Sink();
    _blocks(blocks, 1, const [], 0, const Style(), sink);
    _pruneAll();
    _replaceAll(sink, null, 0, reset: reset);
  }

  /// Makes the document the rows of the blocks of [stream], from what it
  /// says changed since it was last given: the rows of the blocks it has
  /// settled are kept as they are, and only those of the blocks that are
  /// not are made again, so that a piece of text added costs the blocks it
  /// changes and not the document.
  void updateFrom(
    MarkdownStream stream, {
    required MarkdownRenderOptions options,
    required TextSegmenter segmenter,
    required ThemeMarks marks,
    required Object madeWith,
  }) {
    final fresh = !identical(_source, stream);
    final reset = _begin(
      options,
      segmenter,
      marks,
      madeWith,
      stream.definitions,
    );
    _streamed = true;
    final delta = stream.takeDelta();
    final blocks = stream.blocks;
    final numbered = _numberFootnotes(blocks);
    final changedDefinitions =
        numbered || delta.definitionsRevision != _defsGen;
    _defsGen = delta.definitionsRevision;
    final settled = delta.settledCount;
    if (fresh ||
        reset ||
        changedDefinitions ||
        delta.firstDirtyBlock < _settledBlocks ||
        settled < _settledBlocks) {
      _source = stream;
      final settledSink = _Sink();
      final emitted = _blocks(
        blocks.sublist(0, settled),
        1,
        const [],
        0,
        const Style(),
        settledSink,
      );
      final openSink = _Sink();
      _collect = true;
      _blocks(
        blocks.sublist(settled),
        1,
        const [],
        0,
        const Style(),
        openSink,
        emitted: emitted,
        previous: settled > 0 ? blocks[settled - 1] : null,
      );
      _collect = false;
      _pruneAll();
      _openNodes = _nodes;
      _settledEmitted = emitted;
      _replaceAll(openSink, settledSink, settled, reset: reset);
      return;
    }
    // the settled rows go on, with the blocks that settled since
    final oldSettled = _srows.length;
    final oldOpen = _orows;
    var emitted = _settledEmitted;
    if (settled > _settledBlocks) {
      final more = _Sink();
      emitted = _blocks(
        blocks.sublist(_settledBlocks, settled),
        1,
        const [],
        0,
        const Style(),
        more,
        emitted: emitted,
        previous: _settledBlocks > 0 ? blocks[_settledBlocks - 1] : null,
      );
      _srows.addAll(more.rows);
      copiedRows += more.rows.length;
      _settledEmitted = emitted;
      _settledLinked = _settledLinked || more.linked;
      for (final heading in more.headings ?? const <_Para>[]) {
        _settledHeadings.add(heading);
        _headingRows[heading.heading!] = heading;
      }
      _settledBlocks = settled;
    }
    _nodes = [];
    _collect = true;
    final open = _Sink();
    _blocks(
      blocks.sublist(settled),
      1,
      const [],
      0,
      const Style(),
      open,
      emitted: emitted,
      previous: settled > 0 ? blocks[settled - 1] : null,
    );
    _collect = false;
    // what the last pass made of the blocks not settled, that this one did
    // not need
    for (final node in _openNodes) {
      if (_made[node] case final made? when made.gen != _gen) {
        _made.remove(node);
      }
    }
    _openNodes = _nodes;
    _openLinked = open.linked;
    _openHeadings = open.headings ?? const [];
    _orows = open.rows;
    _changed(oldSettled, oldOpen, reset: false);
  }

  /// Takes the numbers of the footnotes from [blocks]; whether they are
  /// other than they were, which makes the rows of every reference other.
  bool _numberFootnotes(List<MdBlock> blocks) {
    final last = blocks.isEmpty ? null : blocks.last;
    final section = last is MdFootnoteSection ? last : null;
    if (identical(section, _section)) {
      return false;
    }
    _section = section;
    _numbers = footnoteNumbersOf(blocks);
    _lists = Expando<_ListState>('lists');
    _made.clear();
    _rowsMade.clear();
    return true;
  }

  /// Prepares to make the rows by [options]; whether what the rows are
  /// made by is other than it was, so that none is what it was.
  bool _begin(
    MarkdownRenderOptions options,
    TextSegmenter segmenter,
    ThemeMarks marks,
    Object madeWith,
    Map<String, MdDefinition> definitions,
  ) {
    var reset = false;
    if (_madeWith != madeWith) {
      reset = _madeWith != null;
      _madeWith = madeWith;
      _made.clear();
      _rowsMade.clear();
      _codes = Expando<_CodeData>('codes');
      _tables = Expando<_TableState>('tables');
      _lists = Expando<_ListState>('lists');
      _gaps = Expando<_GapRows>('gaps');
      _lineages = Expando<_CodeData>('lineages');
      _openNodes = [];
    }
    _options = options;
    _segmenter = segmenter;
    _seg = segmenter;
    _marks = marks;
    _definitions = definitions;
    _gen++;
    _visited = 0;
    _rowsVisited = 0;
    _widened = [];
    _nodes = [];
    _collect = false;
    return reset;
  }

  /// Drops what was made of nodes that no pass of late looked at, where
  /// there is a lot of it.
  void _pruneAll() {
    if (_made.length > _visited * 2 + 64) {
      _made.removeWhere((_, m) => m.gen != _gen);
    }
    if ((_rowsVisited > 0 && _rowsMade.length > _rowsVisited * 2 + 64) ||
        (_rowsVisited == 0 && _rowsMade.length > 512)) {
      _rowsMade.removeWhere((_, r) => r.gen != _gen);
    }
    _openNodes = [];
  }

  /// Takes the sinks for the rows, where all of them were made again: the
  /// rows of the blocks not settled are [open]'s, those of the [settledBlocks]
  /// that are settled [settled]'s; where [settled] is null all the rows are
  /// [open]'s, and are those of blocks that stay as they are.
  void _replaceAll(
    _Sink open,
    _Sink? settled,
    int settledBlocks, {
    required bool reset,
  }) {
    final oldRows = _combined();
    _sindex.clear();
    _indexed = 0;
    _headingRows.clear();
    _settledHeadings.clear();
    final settledSink = settled ?? open;
    _srows = settledSink.rows;
    _settledLinked = settledSink.linked;
    _settledHeadings.addAll(settledSink.headings ?? const <_Para>[]);
    for (final heading in _settledHeadings) {
      _headingRows[heading.heading!] = heading;
    }
    if (settled == null) {
      _orows = const [];
      _openLinked = false;
      _openHeadings = const [];
    } else {
      _orows = open.rows;
      _openLinked = open.linked;
      _openHeadings = open.headings ?? const [];
    }
    _settledBlocks = settledBlocks;
    _changed(0, oldRows, reset: reset);
  }

  List<_Row> _combined() => [..._srows, ..._orows];

  /// Records what is not what it was among the rows, the first
  /// [stableRows] of which are as they were, [oldRows] being those that
  /// there were after them; and tells the listeners where it is.
  void _changed(int stableRows, List<_Row> oldRows, {required bool reset}) {
    if (reset) {
      _log.reset();
      notifyListeners();
      return;
    }
    final newLength = _srows.length + _orows.length;
    final oldLength = stableRows + oldRows.length;
    _Row oldAt(int i) => oldRows[i - stableRows];
    _Row newAt(int i) =>
        i < _srows.length ? _srows[i] : _orows[i - _srows.length];
    var from = stableRows;
    final shared = oldLength < newLength ? oldLength : newLength;
    while (from < shared && identical(oldAt(from), newAt(from))) {
      from++;
    }
    var tail = 0;
    while (tail < shared - from &&
        identical(oldAt(oldLength - 1 - tail), newAt(newLength - 1 - tail))) {
      tail++;
    }
    copiedRows += from - stableRows + tail;
    var oldEnd = oldLength - tail;
    var newEnd = newLength - tail;
    // a row that takes the place of one the rows before had keeps its key
    // (only a new row takes the key of one that is gone: a row that is
    // still there keeps its own, and no two rows share one)
    if (from < oldEnd && from < newEnd) {
      final before = HashSet<_Row>.identity();
      for (var i = from; i < oldEnd; i++) {
        before.add(oldAt(i));
      }
      final after = HashSet<_Row>.identity();
      for (var i = from; i < newEnd; i++) {
        after.add(newAt(i));
      }
      for (var i = from; i < oldEnd && i < newEnd; i++) {
        final row = newAt(i);
        final old = oldAt(i);
        if (row._key == null &&
            !before.contains(row) &&
            !after.contains(old) &&
            row._replaces(old)) {
          row._key = old.key;
        }
      }
    }
    // a table whose columns changed is made again as a whole: its rows,
    // which stay the same rows, are measured again where they are in view
    for (final state in _widened) {
      if (state.rows.isEmpty) {
        continue;
      }
      final start = indexOfKey(state.rows.first);
      if (start == null) {
        continue;
      }
      final end = start + state.rows.length;
      if (start < from) {
        from = start;
      }
      if (end > newEnd) {
        oldEnd += end - newEnd;
        newEnd = end;
      }
    }
    if (from >= oldEnd && from >= newEnd) {
      return;
    }
    _log.record(from, oldEnd - from, newEnd - from);
    notifyListeners();
  }

  /// The index of the row of [heading], null where there is none.
  int? indexOfHeading(MdHeading heading) {
    final row = _headingRows[heading] ?? _openHeadingOf(heading);
    return row == null ? null : indexOfKey(row);
  }

  _Para? _openHeadingOf(MdHeading heading) {
    for (final row in _openHeadings) {
      if (identical(row.heading, heading)) {
        return row;
      }
    }
    return null;
  }

  /// Whether the item known by [key] is a heading.
  bool isHeading(DocItemKey key) => key is _Para && key.heading != null;

  // ------------------------------------------------------------ flatten --

  bool _stillDefined(_Made made) {
    final u = made.uses;
    if (u == null || u.isEmpty) {
      return true;
    }
    if (_streamed && made.defsGen == _defsGen) {
      return true;
    }
    if (definedAs(u, _definitions)) {
      if (_streamed) {
        made.defsGen = _defsGen;
      }
      return true;
    }
    return false;
  }

  /// The rows of [node], from the cache where it was made by the same, or
  /// by [build] into a sink of its own; put into [sink].
  void _node(
    Object node,
    _By by,
    _Sink sink,
    void Function(_Sink own) build,
  ) {
    final kept = _made[node];
    final _Made made;
    visitedNodes++;
    if (_collect) {
      _nodes.add(node);
    }
    if (kept != null &&
        kept.open == _collect &&
        kept.by.same(by) &&
        _stillDefined(kept)) {
      kept.gen = _gen;
      made = kept;
    } else {
      final own = _Sink()..pending = by.pending;
      build(own);
      made = _made[node] = _Made(
        own.rows,
        by,
        own.uses.isEmpty ? null : own.uses,
        own.headings,
        linked: own.linked,
        gen: _gen,
        defsGen: _streamed ? _defsGen : -1,
        open: _collect,
      );
    }
    _visited++;
    if (made.rows.isNotEmpty) {
      copiedRows += made.rows.length;
      sink.rows.addAll(made.rows);
      sink.pending = _none;
    }
    if (made.uses case final u?) {
      sink.uses.addAll(u);
    }
    sink.linked = sink.linked || made.linked;
    if (made.headings case final h?) {
      (sink.headings ??= []).addAll(h);
    }
  }

  /// The rows of [blocks] in [sink]; whether it has any, with [emitted]
  /// where blocks before them had, [previous] the last of those.
  bool _blocks(
    List<MdBlock> blocks,
    int gap,
    List<_Frame> frames,
    int depth,
    Style base,
    _Sink sink, {
    bool emitted = false,
    MdBlock? previous,
  }) {
    var before = previous;
    var any = emitted;
    for (final block in blocks) {
      final rows = sink.rows.length;
      // the lines of a block of code that go on the block before are no
      // block of their own
      if (any && !(block is MdCodeBlock && block.continued)) {
        _gapRows(before, gap, frames, base, sink);
      }
      _node(
        block,
        _By(frames, sink.pending, depth, 0, base, null),
        sink,
        (own) => _block(block, frames, depth, base, own),
      );
      if (sink.rows.length > rows) {
        any = true;
      }
      before = block;
    }
    return any;
  }

  /// The [gap] blank rows between [previous], where it is given, and the
  /// node after it, kept for the next time so that they are the same
  /// rows while the node after changes.
  void _gapRows(
    Object? previous,
    int gap,
    List<_Frame> frames,
    Style base,
    _Sink sink,
  ) {
    if (gap == 0) {
      return;
    }
    final by = _By(frames, sink.pending, 0, gap, base, null);
    var made = previous == null ? null : _gaps[previous];
    if (made == null || !made.by.same(by)) {
      made = _GapRows(by, [
        for (var k = 0; k < gap; k++)
          _Gap(frames, k == 0 ? sink.pending : _none, base),
      ]);
      if (previous != null) {
        _gaps[previous] = made;
      }
    }
    sink.rows.addAll(made.rows);
    sink.pending = _none;
  }

  /// The rows of [block], as its hooks make them where it has any, and as
  /// the block itself does where not.
  void _block(
    MdBlock block,
    List<_Frame> frames,
    int depth,
    Style base,
    _Sink sink,
  ) {
    final hooks = _options.hooks;
    if (hooks == null) {
      _blockOwn(block, frames, depth, base, sink);
      return;
    }
    if (hooks.blockBuilder?.call(block) case final widget?) {
      sink.rows.add(
        _WidgetRow(frames, sink.take(), base, widget, blockText(block)),
      );
      return;
    }
    var inner = frames;
    if (hooks.blockChromeBuilder?.call(block) case final chrome?) {
      sink.pending = math.min(sink.pending, frames.length);
      inner = [...frames, _BarFrame(chrome.text, chrome.style.pen)];
    }
    final widget = switch (block) {
      MdCodeBlock(:final fenced, :final source, :final language)
          when fenced &&
              source == null &&
              !_collect &&
              hooks.codeBlockBuilders[language] != null =>
        hooks.codeBlockBuilders[language]!(block),
      MdMathBlock() when !_collect => hooks.mathBlockBuilder?.call(block),
      _ => null,
    };
    if (widget != null) {
      sink.rows.add(
        _WidgetRow(inner, sink.take(), base, widget, blockText(block)),
      );
      return;
    }
    if (block is MdMathBlock ||
        block is MdCustomBlock ||
        block is MdCodeBlock) {
      if (hooks.linesBlockBuilder?.call(block) case final lines?) {
        for (final line in lines) {
          sink.rows.add(_SpanRow(inner, sink.take(), base, line));
        }
        return;
      }
    }
    _blockOwn(block, inner, depth, base, sink);
  }

  void _blockOwn(
    MdBlock block,
    List<_Frame> frames,
    int depth,
    Style base,
    _Sink sink,
  ) {
    final theme = _options.theme;
    switch (block) {
      case MdParagraph(:final children):
        referIn(children, _definitions, sink.uses);
        // a reference-style image is one once its definition is known
        final resolved = _options.imageBuilder != null && children.length == 1
            ? resolveInlines(children, _definitions)
            : null;
        if (resolved != null &&
            resolved.length == 1 &&
            resolved.first is MdImage) {
          final image = resolved.first as MdImage;
          sink.rows.add(
            _ImageRow(
              frames,
              sink.take(),
              base,
              image.source,
              image.alt,
              image.title,
            ),
          );
          return;
        }
        final linked = _hasLink(children, _definitions);
        sink.linked = sink.linked || linked;
        sink.rows.add(
          _Para(
            frames,
            sink.take(),
            base,
            children,
            base,
            linked: linked,
          ),
        );
      case final MdHeading heading:
        referIn(heading.children, _definitions, sink.uses);
        final linked = _hasLink(heading.children, _definitions);
        sink.linked = sink.linked || linked;
        final row = _Para(
          frames,
          sink.take(),
          base,
          heading.children,
          base.merge(theme.heading(heading.level)),
          heading: heading,
          linked: linked,
        );
        sink.rows.add(row);
        (sink.headings ??= []).add(row);
      case final MdCodeBlock code:
        _codeData(code).addRows(frames, sink.take(), base, sink.rows);
      case MdThematicBreak():
        sink.rows.add(_Rule(frames, sink.take(), base));
      case MdBlockQuote(:final children):
        sink.pending = math.min(sink.pending, frames.length);
        _blocks(
          children,
          1,
          [...frames, _QuoteFrame.instance],
          depth,
          base.merge(theme.quote),
          sink,
        );
      case MdAlert(:final kind, :final children, :final title):
        sink.pending = math.min(sink.pending, frames.length);
        final style = theme.alert(kind);
        final inner = [...frames, _QuoteFrame(style.pen)];
        sink.rows.add(
          _Para(
            inner,
            sink.take(),
            base,
            title == null ? _alertTitles[kind]! : [MdText(title)],
            base.merge(style).merge(const Style(attrs: Attr.bold)),
            linked: false,
          ),
        );
        _blocks(children, 1, inner, depth, base, sink);
      case MdMathBlock() || MdCustomBlock():
        _blocks(lowerBlock(block), 1, frames, depth, base, sink);
      case final MdDefinitionList list:
        _definitionList(list, frames, depth, base, sink);
      case final MdFootnoteSection section:
        _footnoteSection(section, frames, depth, base, sink);
      case final MdList list:
        _list(list, frames, depth, base, sink);
      case final MdTable table:
        _table(table, frames, base, sink);
    }
  }

  /// A definition list: each term a strong line, its definitions in from
  /// it, one under the other.
  void _definitionList(
    MdDefinitionList list,
    List<_Frame> frames,
    int depth,
    Style base,
    _Sink sink,
  ) {
    for (final item in list.items) {
      referIn(item.term, _definitions, sink.uses);
      final linked = _hasLink(item.term, _definitions);
      sink.linked = sink.linked || linked;
      sink.rows.add(
        _Para(
          frames,
          sink.take(),
          base,
          item.term,
          base.merge(_options.theme.strong),
          linked: linked,
        ),
      );
      for (final definition in item.definitions) {
        _hung(
          definition,
          const _ItemFrame(' ', _indentColumn, ' ', false, Pen()),
          frames,
          depth,
          base,
          sink,
        );
      }
    }
  }

  /// The footnotes of a document: a rule, then each footnote under its
  /// number, `[1]`.
  void _footnoteSection(
    MdFootnoteSection section,
    List<_Frame> frames,
    int depth,
    Style base,
    _Sink sink,
  ) {
    sink.rows.add(_Rule(frames, sink.take(), base));
    _gapRows(section, 1, frames, base, sink);
    final column = [for (final entry in section.entries) '[${entry.number}]'];
    final columnKey = column.join('\n');
    final pen = base.merge(_options.theme.link).pen;
    for (var k = 0; k < column.length; k++) {
      _hung(
        section.entries[k].children,
        _ItemFrame(column[k], column, columnKey, false, pen),
        frames,
        depth,
        base,
        sink,
      );
    }
  }

  /// [blocks] in a frame of their own, whose marker is before their first
  /// row.
  void _hung(
    List<MdBlock> blocks,
    _ItemFrame frame,
    List<_Frame> frames,
    int depth,
    Style base,
    _Sink sink,
  ) {
    sink.pending = math.min(sink.pending, frames.length);
    final inner = [...frames, frame];
    final before = sink.rows.length;
    _blocks(blocks, 1, inner, depth + 1, base, sink);
    if (sink.rows.length == before) {
      sink.rows.add(_Gap(inner, sink.take(), base));
    }
  }

  void _list(
    MdList list,
    List<_Frame> frames,
    int depth,
    Style base,
    _Sink sink,
  ) {
    final items = list.items;
    // the items a list that streams in shares with its versions are
    // closed: their rows are kept, and made again only where what they are
    // made by changed
    final shared = _streamed && items is SharedList<MdListItem> ? items : null;
    final closed = shared?.shared ?? 0;
    final texts = ListMarkerTexts(
      depth,
      _options.glyphs,
      _marks,
      _segmenter,
    );
    final ordered = list.start != null;
    final gap = list.tight ? 0 : 1;
    final pen = base.merge(_options.theme.marker).pen;
    final pending = sink.pending;
    var state = shared == null ? null : _lists[shared.backing];
    if (state != null &&
        !(state.count <= closed &&
            state.pending == pending &&
            state.open == _collect &&
            state.depth == depth &&
            state.gap == gap &&
            state.start == list.start &&
            state.marker == list.marker &&
            state.base == base &&
            state.pen == pen &&
            identical(state.glyphs, _options.glyphs) &&
            identical(state.marks, _marks) &&
            identical(state.segmenter, _segmenter) &&
            _sameFrames(state.frames, frames) &&
            _listStillDefined(state))) {
      state = null;
    }
    var from = state?.count ?? 0;
    final fold = state?.fold.copy() ?? ListColumn(ordered, texts);
    var markers = <String>[
      for (var k = from; k < items.length; k++)
        texts.of(list.start, list.marker, k, items[k].checked),
    ];
    var closedFold = fold;
    var full = fold.copy();
    for (var k = 0; k < markers.length; k++) {
      if (from + k < closed) {
        closedFold.add(markers[k]);
      }
      full.add(markers[k]);
    }
    var column = full.column;
    var columnKey = column.join('\n');
    if (state != null && state.columnKey != columnKey) {
      // the markers are not as wide as they were: the rows are made again
      state = null;
      from = 0;
      closedFold = ListColumn(ordered, texts);
      full = ListColumn(ordered, texts);
      markers = [
        for (var k = 0; k < items.length; k++)
          texts.of(list.start, list.marker, k, items[k].checked),
      ];
      for (var k = 0; k < markers.length; k++) {
        if (k < closed) {
          closedFold.add(markers[k]);
        }
        full.add(markers[k]);
      }
      column = full.column;
      columnKey = column.join('\n');
    }
    if (shared != null && state == null) {
      state = _lists[shared.backing] = _ListState(
        frames: frames,
        depth: depth,
        base: base,
        pen: pen,
        gap: gap,
        start: list.start,
        marker: list.marker,
        pending: pending,
        open: _collect,
        glyphs: _options.glyphs,
        marks: _marks,
        segmenter: _segmenter,
        columnKey: columnKey,
        fold: closedFold,
      )..defsGen = _defsGen;
    }
    if (state != null && state.count > 0) {
      copiedRows += state.rows.length;
      sink.rows.addAll(state.rows);
      sink.pending = _none;
      sink.uses.addAll(state.uses);
      sink.linked = sink.linked || state.linked;
      if (state.headings case final h?) {
        (sink.headings ??= []).addAll(h);
      }
    }
    for (var k = from; k < items.length; k++) {
      final item = items[k];
      final frame = _ItemFrame(
        markers[k - from],
        column,
        columnKey,
        ordered,
        pen,
      );
      final rows = sink.rows.length;
      if (k > 0) {
        _gapRows(items[k - 1], gap, frames, base, sink);
      }
      _node(
        item,
        _By(frames, sink.pending, depth, gap, base, frame),
        sink,
        (own) {
          own.pending = math.min(own.pending, frames.length);
          final inner = [...frames, frame];
          final before = own.rows.length;
          _blocks(item.children, gap, inner, depth + 1, base, own);
          if (own.rows.length == before) {
            own.rows.add(_Gap(inner, own.take(), base));
          }
        },
      );
      if (state != null && k < closed) {
        state.rows.addAll(sink.rows.sublist(rows));
        if (_made[item] case final made?) {
          if (made.uses case final u?) {
            state.uses.addAll(u);
          }
          state.linked = state.linked || made.linked;
          if (made.headings case final h?) {
            (state.headings ??= []).addAll(h);
          }
        }
        state.count = k + 1;
      }
    }
    if (state != null) {
      state
        ..fold = closedFold
        ..defsGen = _defsGen;
    }
  }

  /// Whether what the rows of [state] used of the definitions are as they
  /// were.
  bool _listStillDefined(_ListState state) {
    if (state.uses.isEmpty || state.defsGen == _defsGen) {
      return true;
    }
    if (definedAs(state.uses, _definitions)) {
      state.defsGen = _defsGen;
      return true;
    }
    return false;
  }

  /// The highlighter and rows of [block]: those of the version before it of
  /// the same block of a stream, which has the lines it had, when there is
  /// one.
  _CodeData _codeData(MdCodeBlock block) {
    final known = _codes[block];
    if (known != null) {
      return known;
    }
    if (block.source case final source?) {
      return _codes[block] = _CodeData.over(
        source,
        block.firstLine,
        block.firstLine + block.lineCount,
      );
    }
    final lineage = block.lineage;
    var data = lineage == null ? null : _lineages[lineage];
    if (data != null && data.code!.continuedBy(block)) {
      data.extend(block);
    } else {
      data = _CodeData(languageNamed(block.language), block);
      if (lineage != null) {
        _lineages[lineage] = data;
      }
    }
    return _codes[block] = data;
  }

  void _table(
    MdTable table,
    List<_Frame> frames,
    Style base,
    _Sink sink,
  ) {
    final count = table.align.length;
    final list = table.rows;
    // the rows a table keeps while it grows are those it shares, of a list
    // that only grows
    final shared = list is SharedList<List<List<MdInline>>> ? list : null;
    final state = shared == null
        ? _TableState(_TableData(table.align))
        : (_tables[shared.backing] ??= _TableState(_TableData(table.align)));
    final data = state.data;
    final existed = shared != null && state.rows.isNotEmpty;
    final first = sink.take();
    final header = _rowMade(table.header, sink);
    final rowObjects = state.rows;
    final rebuilt =
        state.frames == null ||
        !_sameFrames(state.frames!, frames) ||
        state.first != first ||
        state.base != base ||
        rowObjects.isEmpty ||
        !identical(rowObjects.first.made, header);
    if (rebuilt) {
      state
        ..frames = frames
        ..first = first
        ..base = base;
      rowObjects
        ..clear()
        ..add(_TableRow(frames, first, base, data, -1, header));
    }
    // the rows that are finished are folded once, into what the columns
    // want; again where what their references say may have changed
    final finished = shared?.shared ?? 0;
    final backing = shared?.backing;
    final again =
        rebuilt || !_streamed || state.defsGen != _defsGen || state.folded == 0;
    var from = state.folded;
    if (again) {
      from = 0;
      state
        ..wants = [for (var j = 0; j < count; j++) 0]
        ..least = [for (var j = 0; j < count; j++) 1]
        ..uses.clear()
        ..linked = false;
      _fold(state, header, count);
    } else if (rowObjects.length > from + 1) {
      // the rows after those folded were not finished
      rowObjects.length = from + 1;
    }
    for (var k = from; k < finished; k++) {
      final made = _rowMade(backing![k], sink);
      _fold(state, made, count);
      if (made.uses case final u?) {
        state.uses.addAll(u);
      }
      state.linked = state.linked || made.linked;
      if (k + 1 < rowObjects.length) {
        if (!identical(rowObjects[k + 1].made, made)) {
          rowObjects[k + 1] = _TableRow(frames, _none, base, data, k, made);
        }
      } else {
        rowObjects.add(_TableRow(frames, _none, base, data, k, made));
      }
    }
    if (rowObjects.length > finished + 1) {
      rowObjects.length = finished + 1;
    }
    state
      ..folded = finished
      ..defsGen = _defsGen;
    sink.uses.addAll(state.uses);
    sink.linked = sink.linked || state.linked;
    var wants = state.wants;
    var least = state.least;
    final extra = shared == null ? list : shared.extra;
    var copied = false;
    for (var k = 0; k < extra.length; k++) {
      final made = _rowMade(extra[k], sink, cached: shared == null);
      foldedRows++;
      for (var j = 0; j < count && j < made.wants.length; j++) {
        if (made.wants[j] > wants[j] || made.least[j] > least[j]) {
          if (!copied) {
            wants = [...wants];
            least = [...least];
            copied = true;
          }
          if (made.wants[j] > wants[j]) {
            wants[j] = made.wants[j];
          }
          if (made.least[j] > least[j]) {
            least[j] = made.least[j];
          }
        }
      }
      rowObjects.add(
        _TableRow(frames, _none, base, data, finished + k, made),
      );
    }
    if (data.measure([...wants], [...least]) && existed) {
      _widened.add(state);
    }
    sink.rows.addAll(rowObjects);
    copiedRows += rowObjects.length;
  }

  /// Takes the columns [made] wants into [state].
  void _fold(_TableState state, _TableRowMade made, int count) {
    foldedRows++;
    for (var j = 0; j < count && j < made.wants.length; j++) {
      if (made.wants[j] > state.wants[j]) {
        state.wants[j] = made.wants[j];
      }
      if (made.least[j] > state.least[j]) {
        state.least[j] = made.least[j];
      }
    }
  }

  /// What [row] is made into, once while the definitions its references
  /// use stay; where [cached], kept for the next pass.
  _TableRowMade _rowMade(
    List<List<MdInline>> row,
    _Sink sink, {
    bool cached = true,
  }) {
    final made = cached ? _rowsMade[row] : null;
    if (made != null && _rowStillDefined(made)) {
      made.gen = _gen;
      _rowsVisited++;
      if (made.uses case final u?) {
        sink.uses.addAll(u);
      }
      sink.linked = sink.linked || made.linked;
      return made;
    }
    final own = <String, MdDefinition?>{};
    final cellLinks = <List<InlineLink>>[];
    var linked = false;
    final cells = [
      for (final cell in row)
        () {
          final runs = resolveInlineRuns(
            cell,
            _definitions,
            _options.theme,
            hyperlinks: _options.hyperlinks,
            schemes: _options.schemes,
            hooks: _options.hooks,
            footnotes: _numbers,
            optimisticFootnotes: _options.optimisticFootnotes,
          );
          if (runs.used case final used?) {
            own.addAll(used);
          }
          linked = linked || runs.links.isNotEmpty;
          cellLinks.add(runs.links);
          return runs.spans;
        }(),
    ];
    final wants = <int>[];
    final least = <int>[];
    for (final spans in cells) {
      final size = measureCell(_segmenter, spans);
      wants.add(size.wants);
      least.add(size.least);
    }
    final result = _TableRowMade(
      cells,
      cellLinks,
      own.isEmpty ? null : own,
      linked: linked,
      gen: _gen,
      defsGen: _streamed ? _defsGen : -1,
      wants: wants,
      least: least,
    );
    if (cached) {
      _rowsMade[row] = result;
      _rowsVisited++;
    }
    sink.uses.addAll(own);
    sink.linked = sink.linked || linked;
    return result;
  }

  bool _rowStillDefined(_TableRowMade made) {
    final u = made.uses;
    if (u == null || u.isEmpty) {
      return true;
    }
    if (_streamed && made.defsGen == _defsGen) {
      return true;
    }
    if (definedAs(u, _definitions)) {
      if (_streamed) {
        made.defsGen = _defsGen;
      }
      return true;
    }
    return false;
  }

  // ------------------------------------------------------- RichDocument --

  _Row _row(int index) =>
      index < _srows.length ? _srows[index] : _orows[index - _srows.length];

  @override
  int get itemCount => _srows.length + _orows.length;

  @override
  int get version => _log.version;

  @override
  List<DocChange>? changesSince(int sinceVersion) => _log.since(sinceVersion);

  @override
  DocItemKey keyAt(int index) => _row(index).key;

  @override
  int? indexOfKey(DocItemKey given) {
    final key = given is _Row ? given.key : given;
    while (_indexed < _srows.length) {
      _sindex[_srows[_indexed].key] = _indexed;
      _indexed++;
    }
    final settled = _sindex[key];
    if (settled != null) {
      return settled;
    }
    for (var k = 0; k < _orows.length; k++) {
      if (identical(_orows[k].key, key)) {
        return _srows.length + k;
      }
    }
    return null;
  }

  @override
  int estimateHeight(int index, int width) {
    final row = _row(index);
    final room = math.max(1, width - row.frames.length * 2);
    switch (row) {
      case final _Para para:
        final n = para.length ??= _length(para.inlines);
        return n <= room ? 1 : (n + room - 1) ~/ room;
      case final _CodeRow code:
        final n = code.data.highlighter.line(code.line).length;
        final inner = math.max(1, room - 2);
        return n <= inner ? 1 : (n + inner - 1) ~/ inner;
      case _TableRow(index: -1):
        // the header and the rule under it
        return 2;
      case final _SpanRow line:
        final n = line.spans.fold(0, (n, span) => n + span.text.length);
        return n <= room ? 1 : (n + room - 1) ~/ room;
      case _Gap() || _Rule() || _ImageRow() || _WidgetRow() || _TableRow():
        return 1;
    }
  }

  @override
  DocItem buildItem(int index, DocBuildContext ctx) {
    _width = ctx.width;
    _seg = ctx.segmenter ?? _segmenter;
    return _build(_row(index), ctx.width);
  }

  @override
  void writePlainText(
    int index,
    int startOffset,
    int endOffset,
    StringSink out, {
    int? paneId,
  }) {
    _build(_row(index), _width).writePlainText(
      startOffset,
      endOffset,
      out,
      paneId: paneId,
    );
  }

  @override
  void searchItem(int index, DocSearchMatcher matcher, MatchSink out) {
    final item = _build(_row(index), _width);
    if (item is TextDocItem) {
      for (final pane in item.panes) {
        matcher.scan(pane.rawText, index, pane.id, out);
      }
    }
  }

  /// The link at [offset] of the pane [paneId] of the item [index], built
  /// for [width]; null where there is none. [x] is the column asked, which
  /// is no link before the item's chrome.
  DocLink? linkAt(int index, int paneId, int offset, int x, int width) {
    final row = _row(index);
    final (_, textWidth) = _chrome(row, width);
    if (x < width - textWidth) {
      return null;
    }
    final item = _build(row, width);
    if (item is! TextDocItem) {
      return null;
    }
    final pane = item.paneById(paneId);
    if (pane == null) {
      return null;
    }
    // the outermost of nested links (an image in a link): the widest, the
    // later of two as wide, as an outer link is listed after what it holds
    DocLink? found;
    for (final link in pane.links) {
      if (link.start <= offset &&
          offset < link.end &&
          (found == null || link.end - link.start >= found.end - found.start)) {
        found = link;
      }
    }
    return found;
  }

  // --------------------------------------------------------------- build --

  MarkdownTheme get _theme => _options.theme;

  /// The chrome of the frames of [row] in [width] columns, and the columns
  /// that are left for its text.
  (DocRowChrome?, int) _chrome(_Row row, int width) {
    final frames = row.frames;
    if (frames.isEmpty) {
      return (null, width);
    }
    final theme = _theme;
    final glyphs = _options.glyphs;
    int columnWidth(_ItemFrame item) => item.column.fold(
      0,
      (w, m) => math.max(w, _seg.width(m)),
    );
    final widths = List<int>.filled(frames.length, 0);
    var remaining = width;
    var total = 0;
    for (var i = 0; i < frames.length; i++) {
      final pw = switch (frames[i]) {
        _QuoteFrame() => math.max(0, math.min(2, remaining - 1)),
        final _BarFrame bar =>
          _seg.width(bar.text) < remaining ? _seg.width(bar.text) : 0,
        final _ItemFrame item =>
          columnWidth(item) + 1 < remaining ? columnWidth(item) + 1 : 0,
      };
      widths[i] = pw;
      remaining -= pw;
      total += pw;
    }
    final quotePen = theme.quoteBar.pen;
    final bar = _marks.text(Marks.separator, glyphs);
    final blank = row is _Gap;
    // the runs of each frame, as the row's own, and the blank row's
    List<(String, Pen)> own(int i, {required bool first}) {
      final pw = widths[i];
      if (pw == 0) {
        return const [];
      }
      switch (frames[i]) {
        case _QuoteFrame():
          return [
            (bar, (frames[i] as _QuoteFrame).pen ?? quotePen),
            if (pw == 2 && !blank) (' ', const Pen()),
          ];
        case final _BarFrame bar:
          return [(bar.text, bar.pen)];
        case final _ItemFrame item:
          if (!first) {
            return [(' ' * pw, const Pen())];
          }
          final pad = columnWidth(item) - _seg.width(item.marker);
          return [
            if (item.ordered && pad > 0) (' ' * pad, const Pen()),
            (item.marker, item.pen),
            if (!item.ordered && pad > 0) (' ' * pad, const Pen()),
            if (!blank) (' ', const Pen()),
          ];
      }
    }

    final leading = <(String, Pen)>[];
    final firstRow = <(String, Pen)>[];
    if (blank) {
      // inner to outer: an item adds its indent only where something is
      // inside it already
      var runs = <(String, Pen)>[];
      for (var i = frames.length - 1; i >= 0; i--) {
        final first = i >= row.firstFrom;
        switch (frames[i]) {
          case _QuoteFrame():
            runs = [
              ...own(i, first: first),
              if (widths[i] == 2 && runs.isNotEmpty) (' ', const Pen()),
              ...runs,
            ];
          case _BarFrame():
            runs = [...own(i, first: first), ...runs];
          case _ItemFrame():
            if (first) {
              runs = [...own(i, first: true), ...runs];
            } else if (runs.isNotEmpty && widths[i] > 0) {
              runs = [(' ' * widths[i], const Pen()), ...runs];
            }
        }
      }
      leading.addAll(runs);
      firstRow.addAll(runs);
    } else {
      for (var i = 0; i < frames.length; i++) {
        leading.addAll(own(i, first: false));
        firstRow.addAll(own(i, first: i >= row.firstFrom));
      }
    }
    return (
      total == 0
          ? null
          : DocRowChrome(
              width: total,
              leading: leading,
              firstRow: row.firstFrom < frames.length ? firstRow : null,
            ),
      remaining,
    );
  }

  static const _emptyPane = SpanDocContent([]);

  DocItem _build(_Row row, int width) {
    switch (row) {
      case _Gap():
        final (chrome, _) = _chrome(row, width);
        return TextDocItem(
          key: row.key,
          panes: [DocPane(id: 0, content: _emptyPane, rawText: '')],
          chrome: chrome,
        );
      case _Rule():
        final (chrome, text) = _chrome(row, width);
        final piece = String.fromCharCode(
          ThemeMarks.border(
            _segmenter,
            _options.glyphs.lines,
          ).glyph(left: true, right: true),
        );
        return _ruleItem(row, chrome, [(piece * text, _theme.rule.pen)]);
      case final _Para para:
        return _paraItem(para, width);
      case final _ImageRow image:
        final (chrome, _) = _chrome(row, width);
        final widget = _options.imageBuilder!(
          image.source,
          image.alt,
          image.title,
        );
        return WidgetDocItem(
          key: row.key,
          plainText: image.alt.isEmpty ? null : image.alt,
          widget: chrome == null || chrome.width == 0
              ? widget
              : Padding(
                  padding: EdgeInsets.only(left: chrome.width),
                  child: widget,
                ),
        );
      case final _SpanRow line:
        final (chrome, _) = _chrome(row, width);
        final content = SpanDocContent(_pens(line.spans, line.base));
        return TextDocItem(
          key: row.key,
          panes: [DocPane(id: 0, content: content, rawText: content.text)],
          wrap: TextWrap.word,
          chrome: chrome,
        );
      case final _WidgetRow made:
        final (chrome, _) = _chrome(row, width);
        return WidgetDocItem(
          key: row.key,
          plainText: made.plainText,
          widget: chrome == null || chrome.width == 0
              ? made.widget
              : Padding(
                  padding: EdgeInsets.only(left: chrome.width),
                  child: made.widget,
                ),
        );
      case final _CodeRow code:
        return _codeItem(code, width);
      case final _TableRow table:
        return _tableItem(table, width);
    }
  }

  TextDocItem _ruleItem(
    _Row row,
    DocRowChrome? chrome,
    List<(String, Pen)> runs,
  ) {
    final width =
        (chrome?.width ?? 0) +
        runs.fold<int>(0, (w, r) => w + _segmenter.width(r.$1));
    return TextDocItem(
      key: row.key,
      panes: [DocPane(id: 0, content: _emptyPane, rawText: '')],
      chrome: DocRowChrome(
        width: width,
        leading: [...?chrome?.leading, ...runs],
        firstRow: chrome?.firstRow == null
            ? null
            : [...chrome!.firstRow!, ...runs],
      ),
    );
  }

  List<(String, Pen)> _pens(List<Span> spans, Style style) => [
    for (final span in spans) (span.text, style.merge(span.style).pen),
  ];

  TextDocItem _paraItem(_Para para, int width) {
    final runs = para.runs ??= resolveInlineRuns(
      para.inlines,
      _definitions,
      _theme,
      hyperlinks: _options.hyperlinks,
      schemes: _options.schemes,
      hooks: _options.hooks,
      footnotes: _numbers,
      optimisticFootnotes: _options.optimisticFootnotes,
    );
    final (chrome, _) = _chrome(para, width);
    final content = SpanDocContent(_pens(runs.spans, para.style));
    return TextDocItem(
      key: para.key,
      panes: [
        DocPane(
          id: 0,
          content: content,
          links: [
            for (final l in runs.links)
              DocLink(l.start, l.end, l.destination, title: l.title),
          ],
        ),
      ],
      wrap: TextWrap.word,
      chrome: chrome,
    );
  }

  TextDocItem _codeItem(_CodeRow row, int width) {
    final (chrome, text) = _chrome(row, width);
    final style = row.base.merge(_theme.codeBlock);
    final syntax = _options.syntax;
    final source = row.data.highlighter;
    final spans = [
      for (final token in source.tokens(row.line))
        (token.text, style.merge(syntax.styleOf(token.kind)).pen),
    ];
    final content = SpanDocContent(spans);
    final lead = text >= 2 ? 1 : 0;
    final trail = text >= 3 ? 1 : 0;
    return TextDocItem(
      key: row.key,
      panes: [
        DocPane(
          id: 0,
          content: content,
          rawText: source.line(row.line),
          tabWidth: _options.tabWidth,
          gutterWidth: lead,
        ),
      ],
      wrap: _options.codeWrap,
      chrome: chrome,
      indentRight: trail,
      rowFill: style.pen,
    );
  }

  TextDocItem _tableItem(_TableRow row, int width) {
    final (chrome, text) = _chrome(row, width);
    final data = row.data;
    final TableColumns(:widths, :gap) = data.columns(text);
    final theme = _theme;
    final glyphs = _options.glyphs;
    final border = theme.tableBorder;
    List<(String, Pen)>? footer;
    if (row.index == -1) {
      final lines = ThemeMarks.border(_segmenter, glyphs.lines);
      final across = String.fromCharCode(lines.glyph(left: true, right: true));
      final cross = String.fromCharCode(
        lines.glyph(up: true, right: true, down: true, left: true),
      );
      footer = [
        (
          [
            for (var j = 0; j < widths.length; j++)
              (j > 0 ? (gap > 1 ? '$across$cross$across' : cross) : '') +
                  across * widths[j],
          ].join(),
          border.pen,
        ),
      ];
    }
    final made = row.made;
    final style = row.index == -1
        ? row.base.merge(theme.tableHeader)
        : row.base;
    final separator = _marks.text(Marks.separator, glyphs);
    final gutter = gap > 1 ? ' $separator ' : separator;
    final gutterWidth = gap > 1 ? 3 : 1;
    final panes = <DocPane>[];
    final paneWidths = <int>[];
    for (var j = 0; j < widths.length; j++) {
      final spans = j < made.cells.length ? made.cells[j] : const <Span>[];
      final content = SpanDocContent(_pens(spans, style));
      final links = j < made.cellLinks.length
          ? made.cellLinks[j]
          : const <InlineLink>[];
      panes.add(
        DocPane(
          id: j,
          content: content,
          rawText: content.text,
          gutterWidth: j > 0 ? gutterWidth : 0,
          gutterSpans: j > 0 ? [(gutter, border.pen)] : const [],
          gutterEveryRow: true,
          align: switch (j < data.align.length ? data.align[j] : MdAlign.none) {
            MdAlign.none || MdAlign.left => TextAlign.left,
            MdAlign.center => TextAlign.center,
            MdAlign.right => TextAlign.right,
          },
          links: [
            for (final l in links)
              DocLink(
                l.start,
                l.end,
                l.destination,
                title: l.title,
                paneId: j,
              ),
          ],
        ),
      );
      paneWidths.add(widths[j] + (j > 0 ? gutterWidth : 0));
    }
    return TextDocItem(
      key: row.key,
      panes: panes,
      paneWidths: paneWidths,
      wrap: TextWrap.word,
      chrome: chrome,
      footer: footer,
      lockPanes: false,
    );
  }
}
