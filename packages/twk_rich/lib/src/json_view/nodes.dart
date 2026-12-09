part of 'view.dart';

/// The path of a value in a JSON document: [root], then each of
/// [segments] after it, an [int] as an index (`[0]`) and anything else as
/// a key, named as `toString` gives it: `.name` where it is an identifier
/// (a letter, `_` or `$`, then letters, digits, `_` and `$`), else
/// `["a key"]`, in quotes and escaped as a JSON string is.
///
/// Two lists of segments never give the same path: `[0]` is an index and
/// `["0"]` a key.
///
/// ```dart
/// jsonPath(['scripts', 0]); // $.scripts[0]
/// jsonPath(['a key'], root: 'data'); // data["a key"]
/// ```
String jsonPath(List<Object> segments, {String root = r'$'}) {
  final out = StringBuffer(root);
  for (final segment in segments) {
    writeJsonPathSegment(out, segment);
  }
  return out.toString();
}

/// The paths of the values above the one at [path], which starts with
/// [root]: [root] first, then one segment longer each; empty when [path]
/// does not start with [root] or is not one [jsonPath] writes.
List<String> _ancestorsOf(String path, String root) {
  if (!path.startsWith(root)) {
    return const [];
  }
  final ancestors = <String>[];
  var i = root.length;
  while (i < path.length) {
    ancestors.add(path.substring(0, i));
    final c = path.codeUnitAt(i);
    if (c == 0x2E) {
      // .name: to the next segment
      i++;
      while (i < path.length &&
          path.codeUnitAt(i) != 0x2E &&
          path.codeUnitAt(i) != 0x5B) {
        i++;
      }
    } else if (c == 0x5B) {
      // [0] or ["key"]
      i++;
      if (i < path.length && path.codeUnitAt(i) == 0x22) {
        i++;
        while (i < path.length && path.codeUnitAt(i) != 0x22) {
          i += path.codeUnitAt(i) == 0x5C ? 2 : 1;
        }
        i++;
      }
      while (i < path.length && path.codeUnitAt(i) != 0x5D) {
        i++;
      }
      if (i >= path.length) {
        return const [];
      }
      i++;
    } else {
      return const [];
    }
  }
  return ancestors;
}

/// What a row shows, in [theme]'s styles: its key (in an object), its
/// value, and a comma where an entry follows it. The row is [key] of
/// [doc]: a node, or `~node` for the row that closes a container.
///
/// An object or array [expanded] shows its opening bracket; collapsed,
/// both brackets around how many entries it has (`{ 4 keys }`). A string
/// longer than [maxStringLength] characters is cut there with `…`, unless
/// [whole]. The characters of its key at [marks] (offsets into the key's
/// text) are in [markStyle] over the key's style.
List<Span> _rowSpans(
  JsonTape doc,
  int key,
  SyntaxTheme theme, {
  required bool expanded,
  bool whole = false,
  int? maxStringLength,
  String ellipsis = '…',
  List<int> marks = const [],
  Style markStyle = const Style(attrs: Attr.bold | Attr.underline),
  bool link = false,
}) => [
  ..._keySpans(doc, key, theme, marks, markStyle),
  ..._valueSpans(
    doc,
    key,
    theme,
    expanded: expanded,
    whole: whole,
    maxStringLength: maxStringLength,
    ellipsis: ellipsis,
    link: link,
  ),
];

/// The key of the row [key] with the `: ` after it, as [_rowSpans] shows
/// it; none for a value that has no key, and for the row that closes an
/// object or array.
List<Span> _keySpans(
  JsonTape doc,
  int key,
  SyntaxTheme theme,
  List<int> marks,
  Style markStyle,
) {
  final name = key < 0 ? null : doc.keyText(key);
  if (name == null) {
    return const [];
  }
  final punctuation = theme.punctuation;
  final spans = <Span>[];
  final quoted = jsonEncode(name);
  if (marks.isEmpty) {
    spans.add(Span(quoted, theme.key));
  } else {
    final marked = theme.key.merge(markStyle);
    // a mark is where a cluster starts, and covers all of it
    final starts = marks.toSet();
    spans.add(Span('"', theme.key));
    final run = StringBuffer();
    var runMarked = false;
    void flushRun() {
      if (run.isNotEmpty) {
        spans.add(Span('$run', runMarked ? marked : theme.key));
        run.clear();
      }
    }

    for (final (from, to) in graphemeBoundaries(name)) {
      final isMarked = starts.contains(from);
      if (isMarked != runMarked) {
        flushRun();
        runMarked = isMarked;
      }
      final encoded = jsonEncode(name.substring(from, to));
      run.write(encoded.substring(1, encoded.length - 1));
    }
    flushRun();
    spans.add(Span('"', theme.key));
  }
  spans.add(Span(': ', punctuation));
  return spans;
}

/// Whether the value [n] is a string longer than [max] characters.
bool _cut(JsonTape doc, int n, int? max) =>
    max != null && doc.kind(n) == JsonKind.string && doc.stringText(n, max).$2;

/// The value of the row [key] as [_rowSpans] shows it, and the comma after
/// it. With [link], a string that is a web address is a hyperlink.
List<Span> _valueSpans(
  JsonTape doc,
  int key,
  SyntaxTheme theme, {
  required bool expanded,
  bool whole = false,
  int? maxStringLength,
  String ellipsis = '…',
  bool link = false,
}) {
  final punctuation = theme.punctuation;
  final spans = <Span>[];
  if (key < 0) {
    final container = ~key;
    spans.add(Span(doc.isObject(container) ? '}' : ']', punctuation));
    if (!doc.isLast(container)) {
      spans.add(Span(',', punctuation));
    }
    return spans;
  }
  switch (doc.kind(key)) {
    case JsonKind.object:
      _bracketed(spans, theme, '{', '}', doc.childCount(key), 'key', expanded);
    case JsonKind.array:
      _bracketed(spans, theme, '[', ']', doc.childCount(key), 'item', expanded);
    case JsonKind.string:
      final (shown, cut) = doc.stringText(key, whole ? null : maxStringLength);
      final quoted = jsonEncode(shown);
      final start = spans.length;
      if (cut) {
        _string(spans, theme, quoted.substring(0, quoted.length - 1));
        spans
          ..add(Span(ellipsis, theme.comment))
          ..add(Span('"', theme.string));
      } else {
        _string(spans, theme, quoted);
      }
      if (link && _mayBeWebAddress(shown)) {
        final text = cut ? doc.stringText(key, null).$1 : shown;
        if (_isWebAddress(text)) {
          for (var i = start; i < spans.length; i++) {
            spans[i] = Span(
              spans[i].text,
              spans[i].style.merge(Style(link: text)),
            );
          }
        }
      }
    case JsonKind.number:
      spans.add(Span(doc.scalarText(key), theme.number));
    case JsonKind.trueValue || JsonKind.falseValue || JsonKind.nullValue:
      spans.add(Span(doc.scalarText(key), theme.constant));
    case _:
      spans.add(Span(doc.scalarText(key), theme.comment));
  }
  // an object or array expanded has its comma after its closing bracket
  if (!doc.isLast(key) && !(expanded && doc.hasEntries(key))) {
    spans.add(Span(',', punctuation));
  }
  return spans;
}

/// Whether [text], which may be a cut of a string, starts like a web
/// address.
bool _mayBeWebAddress(String text) =>
    text.startsWith('http://') || text.startsWith('https://');

/// Whether [text] is an `http` or `https` address: what a click on a
/// string opens.
bool _isWebAddress(String text) =>
    (text.startsWith('http://') || text.startsWith('https://')) &&
    text.length > 8 &&
    !text.contains(RegExp(r'\s'));

/// Adds an object's or array's brackets to [spans]: [open] alone when
/// [expanded], `[open][close]` when it has no entries, else both around
/// the count of its entries, [count] [noun]s.
void _bracketed(
  List<Span> spans,
  SyntaxTheme theme,
  String open,
  String close,
  int count,
  String noun,
  bool expanded,
) {
  final punctuation = theme.punctuation;
  if (count == 0) {
    spans.add(Span('$open$close', punctuation));
  } else if (expanded) {
    spans.add(Span(open, punctuation));
  } else {
    spans
      ..add(Span('$open ', punctuation))
      ..add(Span('$count $noun${count == 1 ? '' : 's'}', theme.comment))
      ..add(Span(' $close', punctuation));
  }
}

/// Adds the JSON string [quoted] to [spans], its escapes in their style.
void _string(List<Span> spans, SyntaxTheme theme, String quoted) {
  var from = 0;
  while (from < quoted.length) {
    final escape = quoted.indexOf(r'\', from);
    if (escape < 0) {
      spans.add(Span(quoted.substring(from), theme.string));
      break;
    }
    if (escape > from) {
      spans.add(Span(quoted.substring(from, escape), theme.string));
    }
    final end = quoted.codeUnitAt(escape + 1) == 0x75 ? escape + 6 : escape + 2;
    spans.add(Span(quoted.substring(escape, end), theme.escape));
    from = end;
  }
}

/// The lines [value] shows in as a [JsonView] shows it, every object and
/// array expanded, or those less than [expandedDepth] levels below the
/// top: indented two blanks a level, with their closing brackets, each
/// line a list of spans in [theme]'s styles. For a program's output, such
/// as a console's: as text, its spans one after another.
///
/// [value] is taken as [JsonView.value] is: other objects through their
/// `toJson()`, cycles as `<cycle>`. [theme] is null for one
/// [SyntaxTheme.from] the terminal's own colors ([ThemeData.terminal]);
/// [sortKeys] orders the keys of objects; strings longer than
/// [maxStringLength] characters are cut with [ellipsis] (`…`), none when
/// it is null.
///
/// ```dart
/// final lines = jsonLines({'name': 'twk', 'tags': ['tui']});
/// for (final line in lines) {
///   print(line.map((span) => span.text).join());
/// }
/// // {
/// //   "name": "twk",
/// //   "tags": [
/// //     "tui"
/// //   ]
/// // }
/// ```
List<List<Span>> jsonLines(
  Object? value, {
  SyntaxTheme? theme,
  int? expandedDepth,
  bool sortKeys = false,
  int? maxStringLength,
  String ellipsis = '…',
}) {
  final syntax =
      theme ?? SyntaxTheme.from(const ThemeData.terminal(Brightness.dark));
  final lines = <List<Span>>[];
  final doc = JsonTape.fromObject(value, sortKeys: sortKeys);
  final stack = [0];
  while (stack.isNotEmpty) {
    final key = stack.removeLast();
    final node = key < 0 ? ~key : key;
    final depth = doc.depth(node);
    final expanded =
        key >= 0 &&
        doc.hasEntries(node) &&
        (expandedDepth == null || depth < expandedDepth);
    lines.add([
      if (depth > 0) Span('  ' * depth),
      ..._rowSpans(
        doc,
        key,
        syntax,
        expanded: expanded,
        maxStringLength: maxStringLength,
        ellipsis: ellipsis,
      ),
    ]);
    if (expanded) {
      stack.add(~node);
      final children = <int>[];
      var c = doc.firstChild(node);
      for (var k = doc.childCount(node); k > 0; k--) {
        children.add(c);
        c = doc.nextSibling(c);
      }
      stack.addAll(children.reversed);
    }
  }
  return lines;
}
