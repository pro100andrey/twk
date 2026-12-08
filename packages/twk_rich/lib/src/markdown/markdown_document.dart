/// A Markdown document as a [RichDocument]: [MarkdownDocument], what a
/// `MarkdownView` shows in a `RichViewport`.
///
/// @docImport 'markdown_view.dart';
library;

import 'dart:math' as math;

import 'package:twk/twk.dart';

import '../document/document.dart';
import '../highlight/highlight.dart';
import 'inline_spans.dart';
import 'layout.dart';
import 'markdown_theme.dart';
import 'nodes.dart';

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
          MdImage(:final children):
        referIn(children, definitions, uses);
      case MdText() || MdCode() || MdSoftBreak() || MdHardBreak():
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
          MdStrikethrough(:final children):
        if (_hasLink(children, definitions)) {
          return true;
        }
      case MdText() || MdCode() || MdSoftBreak() || MdHardBreak():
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
      MdImage(:final alt, :final source) =>
        alt.isEmpty ? source.length : alt.length,
      MdEmphasis(:final children) ||
      MdStrong(:final children) ||
      MdStrikethrough(:final children) ||
      MdLink(:final children) ||
      MdReference(:final children) => _length(children),
      MdSoftBreak() || MdHardBreak() => 1,
    };
  }
  return n;
}

/// What no row is first in.
const int _none = 1 << 30;

// ---------------------------------------------------------------- frames --

/// What a row is inside: a quote, or a list item.
sealed class _Frame {
  const _Frame();
}

/// Inside a block quote: a bar down its rows.
final class _QuoteFrame extends _Frame {
  const _QuoteFrame();

  static const instance = _QuoteFrame();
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

/// A thematic break.
final class _Rule extends _Row {
  _Rule(super.frames, super.firstFrom, super.base);
}

/// What the lines of a block of code share.
final class _CodeData {
  _CodeData(Language language, String code)
    : source = Highlighter(language, code) {
    var n = source.lineCount;
    if (n > 1 && source.line(n - 1).isEmpty) {
      n--;
    }
    rows = n;
  }

  final Highlighter source;
  late final int rows;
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

/// What the rows of a table share: its cells and the model of the widths
/// of its columns.
final class _TableData {
  _TableData(this.align, this.header, this.rows, this.wants, this.least);

  final List<MdAlign> align;
  final _TableRowMade header;
  final List<_TableRowMade> rows;
  final List<int> wants;
  final List<int> least;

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
  );

  final _TableData data;
  final int index;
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
    this.lead,
  );

  final List<_Frame> frames;
  final int pending;
  final int depth;
  final int gap;
  final Style base;
  final _ItemFrame? item;

  /// The blank rows before the node's own.
  final int lead;

  bool same(_By o) =>
      lead == o.lead &&
      pending == o.pending &&
      depth == o.depth &&
      gap == o.gap &&
      base == o.base &&
      item == o.item &&
      _sameFrames(frames, o.frames);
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
  });

  final List<_Row> rows;
  final _By by;
  final Uses? uses;
  final List<_Para>? headings;
  final bool linked;
  int gen;
  int defsGen;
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
  var _rows = const <_Row>[];
  Map<Object, int>? _index;

  late MarkdownRenderOptions _options;
  late TextSegmenter _segmenter;
  late ThemeMarks _marks;
  var _definitions = const <String, MdDefinition>{};
  Object? _madeWith;
  var _width = 80;

  // what measures the markers: the viewport's, the terminal's
  late TextSegmenter _seg;

  // the rows made, by their node
  final _made = Map<Object, _Made>.identity();
  final _rowsMade = Map<Object, _TableRowMade>.identity();
  final _codes = Map<Object, _CodeData>.identity();
  var _gen = 0;
  var _visited = 0;
  var _rowsVisited = 0;

  // stream definitions identity tracking for skipping reference re-checks
  Map<String, MdDefinition>? _lastDefs;
  var _defsGen = 0;
  var _streamed = false;

  var _linked = false;
  List<_Para> _headings = const [];

  /// Whether a row has a link or an image.
  bool get linked => _linked;

  /// The rows' headings, by their nodes.
  final _headingRows = Map<MdHeading, _Para>.identity();

  /// Makes the document the rows of [blocks], their references resolved by
  /// [definitions], what [options] and [segmenter] say: the rows a block
  /// keeps are the same rows as before, unless a definition one of its
  /// references uses changed. [streamed] says the definitions are a
  /// stream's, which change by object.
  void update(
    List<MdBlock> blocks, {
    required Map<String, MdDefinition> definitions,
    required MarkdownRenderOptions options,
    required TextSegmenter segmenter,
    required ThemeMarks marks,
    required Object madeWith,
    required bool streamed,
  }) {
    var reset = false;
    if (_madeWith != madeWith) {
      reset = _madeWith != null;
      _madeWith = madeWith;
      _made.clear();
      _rowsMade.clear();
      _codes.clear();
    }
    _options = options;
    _segmenter = segmenter;
    _seg = segmenter;
    _marks = marks;
    _definitions = definitions;
    _streamed = streamed;
    if (streamed && !identical(definitions, _lastDefs)) {
      _lastDefs = definitions;
      _defsGen++;
    }
    _gen++;
    _visited = 0;
    _rowsVisited = 0;
    final sink = _Sink();
    _blocks(blocks, 1, const [], 0, const Style(), sink);
    if (_made.length > _visited * 2 + 64) {
      _made.removeWhere((_, m) => m.gen != _gen);
    }
    if (_codes.length > 64) {
      final live = <Object>{};
      for (final row in sink.rows) {
        if (row is _CodeRow) {
          live.add(row.data);
        }
      }
      _codes.removeWhere((_, d) => !live.contains(d));
    }
    if ((_rowsVisited > 0 && _rowsMade.length > _rowsVisited * 2 + 64) ||
        (_rowsVisited == 0 && _rowsMade.length > 512)) {
      _rowsMade.removeWhere((_, r) => r.gen != _gen);
    }
    _linked = sink.linked;
    _headings = sink.headings ?? const [];
    _headingRows.clear();
    for (final h in _headings) {
      _headingRows[h.heading!] = h;
    }
    _setRows(sink.rows, reset: reset);
  }

  void _setRows(List<_Row> rows, {required bool reset}) {
    final old = _rows;
    if (reset) {
      _rows = rows;
      _index = null;
      _log.reset();
      notifyListeners();
      return;
    }
    var from = 0;
    final shared = math.min(old.length, rows.length);
    while (from < shared && identical(old[from], rows[from])) {
      from++;
    }
    var tail = 0;
    while (tail < shared - from &&
        identical(old[old.length - 1 - tail], rows[rows.length - 1 - tail])) {
      tail++;
    }
    _rows = rows;
    if (from == old.length && from == rows.length) {
      return;
    }
    _index = null;
    _log.record(from, old.length - from - tail, rows.length - from - tail);
    notifyListeners();
  }

  /// The index of the row of [heading], null where there is none.
  int? indexOfHeading(MdHeading heading) {
    final row = _headingRows[heading];
    return row == null ? null : indexOfKey(row);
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
    if (kept != null && kept.by.same(by) && _stillDefined(kept)) {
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
      );
    }
    _visited++;
    if (made.rows.isNotEmpty) {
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

  void _blocks(
    List<MdBlock> blocks,
    int gap,
    List<_Frame> frames,
    int depth,
    Style base,
    _Sink sink,
  ) {
    var emitted = false;
    for (final block in blocks) {
      final lead = emitted ? gap : 0;
      final before = sink.rows.length;
      _node(
        block,
        _By(frames, sink.pending, depth, 0, base, null, lead),
        sink,
        (own) {
          for (var k = 0; k < lead; k++) {
            own.rows.add(_Gap(frames, own.take(), base));
          }
          _block(block, frames, depth, base, own);
        },
      );
      if (sink.rows.length > before) {
        emitted = true;
      }
    }
  }

  void _block(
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
        if (_options.imageBuilder != null &&
            children.length == 1 &&
            children.first is MdImage) {
          final image = children.first as MdImage;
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
      case MdCodeBlock(:final code, :final language):
        final data = _codes[block] ??= _CodeData(languageNamed(language), code);
        for (var r = 0; r < data.rows; r++) {
          sink.rows.add(_CodeRow(frames, sink.take(), base, data, r));
        }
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
      case final MdList list:
        _list(list, frames, depth, base, sink);
      case final MdTable table:
        _table(table, frames, base, sink);
    }
  }

  void _list(
    MdList list,
    List<_Frame> frames,
    int depth,
    Style base,
    _Sink sink,
  ) {
    final (:markers, :column) = listMarkers(
      list,
      depth,
      _options.glyphs,
      _marks,
      _segmenter,
    );
    final columnKey = column.join('\n');
    final ordered = list.start != null;
    final gap = list.tight ? 0 : 1;
    final pen = base.merge(_options.theme.marker).pen;
    for (var k = 0; k < list.items.length; k++) {
      final lead = k > 0 ? gap : 0;
      final item = list.items[k];
      final frame = _ItemFrame(markers[k], column, columnKey, ordered, pen);
      _node(
        item,
        _By(frames, sink.pending, depth, gap, base, frame, lead),
        sink,
        (own) {
          for (var g = 0; g < lead; g++) {
            own.rows.add(_Gap(frames, own.take(), base));
          }
          own.pending = math.min(own.pending, frames.length);
          final inner = [...frames, frame];
          final before = own.rows.length;
          _blocks(item.children, gap, inner, depth + 1, base, own);
          if (own.rows.length == before) {
            own.rows.add(_Gap(inner, own.take(), base));
          }
        },
      );
    }
  }

  void _table(
    MdTable table,
    List<_Frame> frames,
    Style base,
    _Sink sink,
  ) {
    final count = table.align.length;
    final header = _rowMade(table.header, sink);
    final rows = [for (final row in table.rows) _rowMade(row, sink)];
    final wants = List<int>.filled(count, 0);
    final least = List<int>.filled(count, 1);
    for (final row in [header, ...rows]) {
      for (var j = 0; j < count && j < row.wants.length; j++) {
        if (row.wants[j] > wants[j]) {
          wants[j] = row.wants[j];
        }
        if (row.least[j] > least[j]) {
          least[j] = row.least[j];
        }
      }
    }
    final data = _TableData(table.align, header, rows, wants, least);
    sink.rows.add(_TableRow(frames, sink.take(), base, data, -1));
    for (var r = 0; r < rows.length; r++) {
      sink.rows.add(_TableRow(frames, sink.take(), base, data, r));
    }
  }

  /// What [row] is made into, once while the definitions its references
  /// use stay.
  _TableRowMade _rowMade(List<List<MdInline>> row, _Sink sink) {
    final made = _rowsMade[row];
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
    _rowsMade[row] = result;
    _rowsVisited++;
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

  @override
  int get itemCount => _rows.length;

  @override
  int get version => _log.version;

  @override
  List<DocChange>? changesSince(int sinceVersion) => _log.since(sinceVersion);

  @override
  DocItemKey keyAt(int index) => _rows[index];

  @override
  int? indexOfKey(DocItemKey key) {
    final index = _index ??= {
      for (var i = 0; i < _rows.length; i++) _rows[i]: i,
    };
    return index[key];
  }

  @override
  int estimateHeight(int index, int width) {
    final row = _rows[index];
    final room = math.max(1, width - row.frames.length * 2);
    switch (row) {
      case final _Para para:
        final n = para.length ??= _length(para.inlines);
        return n <= room ? 1 : (n + room - 1) ~/ room;
      case final _CodeRow code:
        final n = code.data.source.line(code.line).length;
        final inner = math.max(1, room - 2);
        return n <= inner ? 1 : (n + inner - 1) ~/ inner;
      case _TableRow(index: -1):
        // the header and the rule under it
        return 2;
      case _Gap() || _Rule() || _ImageRow() || _TableRow():
        return 1;
    }
  }

  @override
  DocItem buildItem(int index, DocBuildContext ctx) {
    _width = ctx.width;
    _seg = ctx.segmenter ?? _segmenter;
    return _build(_rows[index], ctx.width);
  }

  @override
  void writePlainText(
    int index,
    int startOffset,
    int endOffset,
    StringSink out, {
    int? paneId,
  }) {
    _build(_rows[index], _width).writePlainText(
      startOffset,
      endOffset,
      out,
      paneId: paneId,
    );
  }

  @override
  void searchItem(int index, DocSearchMatcher matcher, MatchSink out) {
    final item = _build(_rows[index], _width);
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
    final row = _rows[index];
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
    for (final link in pane.links) {
      if (link.start <= offset && offset < link.end) {
        return link;
      }
    }
    return null;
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
        final _ItemFrame item =>
          columnWidth(item) + 1 < remaining ? columnWidth(item) + 1 : 0,
      };
      widths[i] = pw;
      remaining -= pw;
      total += pw;
    }
    final barPen = theme.quoteBar.pen;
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
          return [(bar, barPen), if (pw == 2 && !blank) (' ', const Pen())];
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
          key: row,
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
          key: row,
          plainText: image.alt.isEmpty ? null : image.alt,
          widget: chrome == null || chrome.width == 0
              ? widget
              : Padding(
                  padding: EdgeInsets.only(left: chrome.width),
                  child: widget,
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
      key: row,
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
    );
    final (chrome, _) = _chrome(para, width);
    final content = SpanDocContent(_pens(runs.spans, para.style));
    return TextDocItem(
      key: para,
      panes: [
        DocPane(
          id: 0,
          content: content,
          rawText: content.text,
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
    final source = row.data.source;
    final spans = [
      for (final token in source.tokens(row.line))
        (token.text, style.merge(syntax.styleOf(token.kind)).pen),
    ];
    final content = SpanDocContent(spans);
    final lead = text >= 2 ? 1 : 0;
    final trail = text >= 3 ? 1 : 0;
    return TextDocItem(
      key: row,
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
    final made = row.index == -1 ? data.header : data.rows[row.index];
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
      key: row,
      panes: panes,
      paneWidths: paneWidths,
      wrap: TextWrap.word,
      chrome: chrome,
      footer: footer,
      lockPanes: false,
    );
  }
}
