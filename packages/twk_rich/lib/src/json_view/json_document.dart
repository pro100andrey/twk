part of 'view.dart';

/// What the rows of a [JsonView] are drawn with.
final class _JsonPaint {
  const _JsonPaint({
    required this.syntax,
    required this.glyphs,
    required this.marks,
    required this.segmenter,
    required this.maxStringLength,
    required this.guide,
    required this.hyperlinks,
  });

  final SyntaxTheme syntax;
  final Glyphs glyphs;
  final ThemeMarks marks;
  final TextSegmenter segmenter;
  final int? maxStringLength;
  final Style guide;
  final bool hyperlinks;
}

/// The rows of a [JsonView], the objects and arrays that are expanded
/// open: one item each, with the guides of the tree as its chrome.
///
/// The rows are the visible nodes in order; folding one replaces the rows
/// below it only (a change of the document at that place), anything wider
/// (an expansion of many, a filter) lays them all out again.
final class _JsonRows extends RichDocument {
  final _log = DocChangeLog(capacity: 16);
  var _rows = const <_Node>[];
  Map<Object, int>? _index;
  final _texts = <Object, (String, int)>{};

  _Node? _root;
  Set<String> _expanded = const {};
  Set<String> _whole = const {};
  Iterable<_Node> Function(_Node node) _childrenOf = (node) => node.children;
  Map<Object, List<int>> _marks = const {};
  late _JsonPaint _paint;
  JsonSearchScope scope = JsonSearchScope.both;
  Object? _selectedKey;
  Pen? _selectedPen;

  /// Marks the row known by [key] as the one selected, filled with [pen]:
  /// the rows that were and are are drawn again.
  void select(Object? key, Pen pen) {
    if (key == _selectedKey && pen == _selectedPen) {
      return;
    }
    final old = _selectedKey;
    _selectedKey = key;
    _selectedPen = pen;
    for (final k in [old, key]) {
      final at = k == null ? null : indexOfKey(k);
      if (at != null) {
        _log.record(at, 1, 1);
      }
    }
    notifyListeners();
  }

  /// The node of each row, in order.
  List<_Node> get rows => _rows;

  /// The row of the node known by [key], null where it has none.
  int? indexOfNode(Object key) => indexOfKey(key);

  /// Sets what the rows are made of; makes them again when [root], [paint]
  /// or the filter's marks changed since the last call, or when [relay].
  void update({
    required _Node? root,
    required Set<String> expanded,
    required Set<String> whole,
    required Iterable<_Node> Function(_Node node) childrenOf,
    required Map<Object, List<int>> marks,
    required _JsonPaint paint,
    required Object madeWith,
    bool relay = false,
  }) {
    final again =
        relay ||
        !identical(root, _root) ||
        !identical(marks, _marks) ||
        madeWith != _madeWith;
    _expanded = expanded;
    _whole = whole;
    _childrenOf = childrenOf;
    _marks = marks;
    _paint = paint;
    _madeWith = madeWith;
    _root = root;
    if (again) {
      relayOut();
    }
  }

  Object? _madeWith;

  /// Makes the rows again: no position is what it was but by its key.
  void relayOut() {
    _rows = _walk();
    _index = null;
    _texts.clear();
    _log.reset();
    notifyListeners();
  }

  List<_Node> _walk() {
    final root = _root;
    if (root == null) {
      return const [];
    }
    final out = <_Node>[];
    _walkInto(root, out);
    return out;
  }

  void _walkInto(_Node node, List<_Node> out) {
    final stack = [node];
    while (stack.isNotEmpty) {
      final n = stack.removeLast();
      out.add(n);
      if (n.closes == null && n.hasEntries && _expanded.contains(n.path)) {
        stack.addAll(_childrenOf(n).toList().reversed);
      }
    }
  }

  /// Makes the rows of [node] again after it folded or opened (its path
  /// already in or out of the set): those below it only.
  void folded(_Node node) {
    final at = indexOfKey(node.key);
    if (at == null) {
      relayOut();
      return;
    }
    var end = at + 1;
    while (end < _rows.length && _rows[end].depth > node.depth) {
      end++;
    }
    final fresh = <_Node>[];
    _walkInto(node, fresh);
    _rows = [..._rows.sublist(0, at), ...fresh, ..._rows.sublist(end)];
    _index = null;
    _texts.clear();
    _log.record(at, end - at, fresh.length);
    notifyListeners();
  }

  /// Draws the row of [node] again where its look changed but not its
  /// place (a string shown whole).
  void touched(_Node node) {
    final at = indexOfKey(node.key);
    if (at == null) {
      return;
    }
    _texts.remove(node.key);
    _log.record(at, 1, 1);
    notifyListeners();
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
  int estimateHeight(int index, int width) => 1;

  bool _expandedNode(_Node node) =>
      node.closes == null && node.hasEntries && _expanded.contains(node.path);

  List<Span> _spans(_Node node) => _rowSpans(
    node,
    _paint.syntax,
    expanded: _expandedNode(node),
    whole: _whole.contains(node.path),
    maxStringLength: _paint.maxStringLength,
    ellipsis: _paint.glyphs.ellipsis,
    marks: _marks[node.key] ?? const [],
    link: _paint.hyperlinks,
  );

  /// The text of the row of [node], and where its value starts in it.
  (String, int) _textOf(_Node node) => _texts[node.key] ??= () {
    final key = _keySpans(
      node,
      _paint.syntax,
      const [],
      const Style(),
    );
    var valueAt = 0;
    for (final span in key) {
      valueAt += span.text.length;
    }
    final out = StringBuffer();
    for (final span in _spans(node)) {
      out.write(span.text);
    }
    return (out.toString(), valueAt);
  }();

  @override
  void writePlainText(
    int index,
    int startOffset,
    int endOffset,
    StringSink out, {
    int? paneId,
  }) {
    final text = _textOf(_rows[index]).$1;
    final s = startOffset < 0 ? 0 : startOffset;
    final e = endOffset > text.length ? text.length : endOffset;
    if (s < e) {
      out.write(text.substring(s, e));
    }
  }

  @override
  void searchItem(int index, DocSearchMatcher matcher, MatchSink out) {
    final (text, valueAt) = _textOf(_rows[index]);
    switch (scope) {
      case JsonSearchScope.both:
        matcher.scan(text, index, 0, out);
      case JsonSearchScope.keysOnly:
        if (valueAt > 0) {
          matcher.scan(text, index, 0, _Within(out, 0, valueAt));
        }
      case JsonSearchScope.valuesOnly:
        matcher.scan(text, index, 0, _Within(out, valueAt, text.length));
    }
  }

  /// Where the value starts in the text of the row [index].
  int valueStart(int index) => _textOf(_rows[index]).$2;

  /// The columns the chrome of [node] takes.
  static int chromeWidth(_Node node) => 2 * (node.depth + 1);

  @override
  DocItem buildItem(int index, DocBuildContext ctx) {
    final node = _rows[index];
    final (text, _) = _textOf(node);
    final spans = _spans(node);
    return TextDocItem(
      key: node.key,
      panes: [
        DocPane(
          id: 0,
          content: SpanDocContent([
            for (final span in spans) (span.text, span.style.pen),
          ]),
          rawText: text,
        ),
      ],
      chrome: _chromeOf(node),
      rowFill: node.key == _selectedKey ? _selectedPen : null,
    );
  }

  DocRowChrome _chromeOf(_Node node) {
    final level = node.depth;
    final lines = ThemeMarks.border(_paint.segmenter, _paint.glyphs.lines);
    String piece({
      bool up = false,
      bool right = false,
      bool down = false,
      bool left = false,
    }) => String.fromCharCode(
      lines.glyph(up: up, right: right, down: down, left: left),
    );
    final guide = _paint.guide.pen;
    final isClose = node.closes != null;
    final container = !isClose && node.hasEntries;
    final mark = container
        ? String.fromCharCode(
            _paint.marks.cell(
                  _expanded.contains(node.path)
                      ? Marks.expanded
                      : Marks.collapsed,
                  _paint.glyphs,
                ) ??
                0x20,
          )
        : null;
    final lead = level > 0
        ? [
            ('${piece(up: true, down: true)} ' * (level - 1), guide),
            (
              '${piece(up: true, down: !isClose, right: true)}'
                  '${piece(left: true, right: true)}',
              guide,
            ),
            (
              mark ?? piece(left: true, right: true),
              mark == null ? guide : const Pen(),
            ),
            (' ', const Pen()),
          ]
        : [(mark ?? ' ', const Pen()), (' ', const Pen())];
    return DocRowChrome(width: 2 * (level + 1), leading: lead);
  }
}

/// A sink of matches that keeps those within `[from, to)` of the text.
final class _Within implements MatchSink {
  _Within(this._out, this._from, this._to);

  final MatchSink _out;
  final int _from;
  final int _to;

  @override
  void add(int itemIndex, int paneId, int utf16Start, int utf16Length) {
    if (utf16Start >= _from && utf16Start + utf16Length <= _to) {
      _out.add(itemIndex, paneId, utf16Start, utf16Length);
    }
  }
}
