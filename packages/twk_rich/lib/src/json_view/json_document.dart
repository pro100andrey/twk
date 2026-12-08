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

/// What a filter of the keys keeps, as bitsets by node and the rows it
/// leaves visible.
final class _JsonFilter {
  _JsonFilter(this.query, this.matched, this.keep, this.visible);

  /// The text the keys are matched against.
  final String query;

  /// The values whose keys match, and those and the ones above them.
  final Uint32List matched;
  final Uint32List keep;

  /// The keys of the rows, in order.
  final Int32List visible;

  static bool has(Uint32List bits, int i) =>
      (bits[i >> 5] >> (i & 31)) & 1 == 1;

  static void add(Uint32List bits, int i) => bits[i >> 5] |= 1 << (i & 31);

  /// The rows of [doc] with [exp]'s containers expanded that this keeps: a
  /// match shows with everything below it, the rest only what leads to a
  /// match.
  static Int32List rowsOf(
    JsonTape doc,
    ExpansionIndex exp,
    Uint32List matched,
    Uint32List keep,
  ) {
    var out = Int32List(64);
    var length = 0;
    void emit(int key) {
      if (length == out.length) {
        out = Int32List(length * 2)..setRange(0, length, out);
      }
      out[length++] = key;
    }

    final nextChild = Int32List(jsonMaxDepth + 2);
    final left = Int32List(jsonMaxDepth + 2);
    final node = Int32List(jsonMaxDepth + 2);
    final below = Uint8List(jsonMaxDepth + 2);
    var sp = 0;
    void enter(int n, bool isBelow) {
      emit(n);
      if (exp.isExpanded(n)) {
        node[sp] = n;
        nextChild[sp] = doc.firstChild(n);
        left[sp] = doc.childCount(n);
        below[sp] = isBelow || has(matched, n) ? 1 : 0;
        sp++;
      }
    }

    enter(0, false);
    while (sp > 0) {
      final top = sp - 1;
      if (left[top] == 0) {
        emit(~node[top]);
        sp--;
        continue;
      }
      final c = nextChild[top];
      nextChild[top] = doc.nextSibling(c);
      left[top]--;
      if (below[top] == 1 || has(keep, c)) {
        enter(c, below[top] == 1);
      }
    }
    return Int32List.sublistView(out, 0, length);
  }

  /// The place of [key] in the order of the tape, rows in order: a row
  /// that closes a container comes after what is in it.
  static int _order(JsonTape doc, int key) =>
      key >= 0 ? 2 * key : 2 * doc.end(~key) - 1;

  /// The row of [key] in [visible]; null for none.
  int? rowOf(JsonTape doc, int key) {
    final want = _order(doc, key);
    var lo = 0;
    var hi = visible.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_order(doc, visible[mid]) < want) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo < visible.length && visible[lo] == key ? lo : null;
  }
}

/// The rows of a [JsonView], the objects and arrays that are expanded
/// open: one item each, with the guides of the tree as its chrome.
///
/// The rows are not a list: a row is found from the [ExpansionIndex] of
/// the tape (or from the rows a filter keeps), and made when it is built.
/// Folding one replaces the rows of that node only (a change of the
/// document at that place), anything wider (an expansion of many, a
/// filter) lays them all out again.
final class _JsonRows extends RichDocument {
  final _log = DocChangeLog(capacity: 16);
  final _texts = <int, (String, int)>{};

  JsonTape? _doc;
  ExpansionIndex? _exp;
  _JsonFilter? filter;
  Set<int> _whole = const {};
  late _JsonPaint _paint;
  JsonSearchScope scope = JsonSearchScope.both;
  int? _selectedKey;
  Pen? _selectedPen;

  /// Marks the row known by [key] as the one selected, filled with [pen]:
  /// the rows that were and are are drawn again.
  void select(int? key, Pen pen) {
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

  /// The row of the node known by [key], null where it has none.
  int? indexOfNode(int key) => indexOfKey(key);

  /// Sets what the rows are made of; makes them again when [doc], [filter]
  /// or [madeWith] changed since the last call, or when [relay].
  void update({
    required JsonTape? doc,
    required ExpansionIndex? exp,
    required Set<int> whole,
    required _JsonFilter? filter,
    required _JsonPaint paint,
    required Object madeWith,
    bool relay = false,
  }) {
    final again =
        relay ||
        !identical(doc, _doc) ||
        !identical(filter, this.filter) ||
        madeWith != _madeWith;
    _whole = whole;
    _paint = paint;
    _madeWith = madeWith;
    _doc = doc;
    _exp = exp;
    this.filter = filter;
    if (again) {
      relayOut();
    }
  }

  Object? _madeWith;

  /// Whether the rows are of a document: a build binds them.
  bool get bound => _doc != null;

  /// Lets go of the document: nothing is shown until the next build.
  void unbind() {
    _doc = null;
    _exp = null;
    filter = null;
  }

  /// Makes the rows again: no position is what it was but by its key.
  void relayOut() {
    _texts.clear();
    _log.reset();
    notifyListeners();
  }

  /// Makes the rows of a node again after it folded or opened: it was at
  /// row [at] with [was] rows, and has [rowsNow].
  void folded(int at, int was, int rowsNow) {
    _texts.clear();
    _log.record(at, was, rowsNow);
    notifyListeners();
  }

  /// Draws the row of [key] again where its look changed but not its
  /// place (a string shown whole).
  void touched(int key) {
    final at = indexOfKey(key);
    if (at == null) {
      return;
    }
    _texts.remove(key);
    _log.record(at, 1, 1);
    notifyListeners();
  }

  // ------------------------------------------------------- RichDocument --

  @override
  int get itemCount {
    final f = filter;
    if (f != null) {
      return f.visible.length;
    }
    return _exp?.rowCount ?? 0;
  }

  @override
  int get version => _log.version;

  @override
  List<DocChange>? changesSince(int sinceVersion) => _log.since(sinceVersion);

  @override
  DocItemKey keyAt(int index) {
    final f = filter;
    return f != null ? f.visible[index] : _exp!.keyAt(index);
  }

  @override
  int? indexOfKey(DocItemKey key) {
    final doc = _doc;
    if (doc == null || key is! int) {
      return null;
    }
    // a key of the document before, the value having changed
    final node = key < 0 ? ~key : key;
    if (node >= doc.nodeCount || doc.isKey(node)) {
      return null;
    }
    final f = filter;
    return f != null ? f.rowOf(doc, key) : _exp!.rowOf(key);
  }

  @override
  int estimateHeight(int index, int width) => 1;

  bool _expandedNode(int n) => _exp!.isExpanded(n);

  List<int> _marksOf(int key) {
    final f = filter;
    final doc = _doc!;
    if (f == null || key < 0 || !_JsonFilter.has(f.matched, key)) {
      return const [];
    }
    return fuzzyMatch(f.query, doc.keyText(key)!)?.positions ?? const [];
  }

  List<Span> _spans(int key) {
    final n = key < 0 ? ~key : key;
    return _rowSpans(
      _doc!,
      key,
      _paint.syntax,
      expanded: key >= 0 && _expandedNode(n),
      whole: _whole.contains(n),
      maxStringLength: _paint.maxStringLength,
      ellipsis: _paint.glyphs.ellipsis,
      marks: _marksOf(key),
      link: _paint.hyperlinks,
    );
  }

  /// The text of the row of [key], and where its value starts in it.
  (String, int) _textOf(int key) => _texts[key] ??= () {
    final keySpans = _keySpans(
      _doc!,
      key,
      _paint.syntax,
      const [],
      const Style(),
    );
    var valueAt = 0;
    for (final span in keySpans) {
      valueAt += span.text.length;
    }
    final out = StringBuffer();
    for (final span in _spans(key)) {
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
    final text = _textOf(keyAt(index) as int).$1;
    final s = startOffset < 0 ? 0 : startOffset;
    final e = endOffset > text.length ? text.length : endOffset;
    if (s < e) {
      out.write(text.substring(s, e));
    }
  }

  @override
  void searchItem(int index, DocSearchMatcher matcher, MatchSink out) {
    final (text, valueAt) = _textOf(keyAt(index) as int);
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
  int valueStart(int index) => _textOf(keyAt(index) as int).$2;

  /// The columns the chrome of a row at [depth] takes.
  static int chromeWidth(int depth) => 2 * (depth + 1);

  /// How far below the top the row [key] is indented: a row that closes a
  /// container is as deep as its entries.
  int depthOf(int key) => key < 0 ? _doc!.depth(~key) + 1 : _doc!.depth(key);

  @override
  DocItem buildItem(int index, DocBuildContext ctx) {
    final key = keyAt(index) as int;
    final (text, _) = _textOf(key);
    final spans = _spans(key);
    return TextDocItem(
      key: key,
      panes: [
        DocPane(
          id: 0,
          content: SpanDocContent([
            for (final span in spans) (span.text, span.style.pen),
          ]),
          rawText: text,
        ),
      ],
      chrome: _chromeOf(key),
      rowFill: key == _selectedKey ? _selectedPen : null,
    );
  }

  DocRowChrome _chromeOf(int key) {
    final doc = _doc!;
    final level = depthOf(key);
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
    final isClose = key < 0;
    final container = !isClose && doc.hasEntries(key);
    final mark = container
        ? String.fromCharCode(
            _paint.marks.cell(
                  _exp!.isExpanded(key) ? Marks.expanded : Marks.collapsed,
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
