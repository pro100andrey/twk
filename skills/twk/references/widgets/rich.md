<!-- Written by tool/skill_references from doc/widgets; do not edit. -->
# Rich

Markdown, code, diffs, JSON, big text, QR codes and program output with its colors.

[All widgets](../widgets.md)

## MarkdownView

A Markdown document as widgets, a blank row between the blocks; its links the app's with onLinkTap, a MarkdownController scrolling to a heading.

Package: `twk_rich`.

API: [`MarkdownView`](https://pub.dev/documentation/twk_rich/latest/twk_rich/MarkdownView-class.html).

### Code

```dart
const _notes =
    '# Release notes\n'
    '\n'
    '**twk_rich** puts *rich text* in the terminal: Markdown, code and diffs, '
    'each a widget.\n'
    '\n'
    'Jump to [what is new](#what-is-new) or [still to come](#still-to-come).\n'
    '\n'
    '## What is new\n'
    '\n'
    '- `MarkdownView` streams an answer in\n'
    '- `CodeView` highlights 33 languages\n'
    '  - Dart, Rust, Go and Python\n'
    '  - JSON, YAML and Bash\n'
    '- `DiffView` marks the words that changed\n'
    '\n'
    '1. Add the package:\n'
    '2. Import `package:twk_rich/twk_rich.dart`\n'
    '3. Show a document\n'
    '\n'
    '```bash\n'
    'dart pub add twk_rich\n'
    '```\n'
    '\n'
    '```dart\n'
    "final notes = await File('NOTES.md').readAsString();\n"
    'runApp(MarkdownView(notes));\n'
    '```\n'
    '\n'
    '> Every block is rows of one viewport: this quote, the lists above and '
    'the table below.\n'
    '\n'
    '| widget       | shows       | scrolls |\n'
    '|:-------------|:------------|:-------:|\n'
    '| MarkdownView | documents   |   yes   |\n'
    '| CodeView     | source code |   yes   |\n'
    '| DiffView     | changes     |   yes   |\n'
    '\n'
    '### Still to come\n'
    '\n'
    '- [x] tables and task lists\n'
    '- [ ] ~~images~~ pictures in cells\n'
    '\n'
    'Read the [guide](https://dart.dev/tools) for more.\n'
    '\n'
    '---';

@override
Widget build(BuildContext context) => SizedBox(
  width: 50,
  height: 24,
  child: MarkdownView(_notes),
);
```

### Options

| option | values | starts at |
| --- | --- | --- |
| content | document, extended syntax, chat answer | document |
| code wrap | grapheme, word, none | grapheme |
| width | 30 cells to 72 cells | 50 |
| links go to | the terminal, the app, the app only | the terminal |

## MarkdownStream

An answer that arrives in pieces: MarkdownStream.add takes each, MarkdownView.stream shows the stream, making rows of the blocks that changed and leaving those settled alone. takeSettled gives what an app puts in the terminal history; with SettlePolicy.eagerLines it gives a block of code line by line as it is written, not at its end. restart asks the model again.

Package: `twk_rich`.

API: [`MarkdownStream`](https://pub.dev/documentation/twk_rich/latest/twk_rich/MarkdownStream-class.html).

### Code

```dart
const _answer =
    '## Reading a file\n'
    '\n'
    'Use `File` from `dart:io`:\n'
    '\n'
    '```dart\n'
    "import 'dart:io';\n"
    '\n'
    'Future<void> main() async {\n'
    "  final file = File('notes.txt');\n"
    '  final text = await file.readAsString();\n'
    "  final lines = text.split('\\n');\n"
    '  print(lines.length);\n'
    '}\n'
    '```\n'
    '\n'
    'Two ways to read it:\n'
    '\n'
    '| method         | gives          |\n'
    '|----------------|----------------|\n'
    '| `readAsString` | the whole text |\n'
    '| `openRead`     | bytes in chunks |\n'
    '';

// model tokens: 6 chars every 40 ms
var _stream = MarkdownStream(
  '',
);
var _fed = 0;
var _history = 0;
late Timer _timer;

@override
void initState() {
  super.initState();
  _ask();
}

void _restart() {
  _timer.cancel();
  _stream.dispose();
  setState(() {
    // a stream that is closed takes no more: a new one
    _stream = MarkdownStream(
      '',
    );
    _fed = 0;
    _history = 0;
  });
  _ask();
}

void _ask() {
  _timer = AppBinding.of(context).startPeriodic(
    const Duration(milliseconds: 40),
    (_) {
      final end = _fed + 6;
      if (end >= _answer.length) {
        _timer.cancel();
        _stream.add(_answer.substring(_fed));
        _stream.close();
      } else {
        _stream.add(_answer.substring(_fed, end));
      }
      _fed = end;
      // what a terminal history would take of it
      setState(() => _history += _stream.takeSettled().length);
    },
  );
}

@override
void dispose() {
  _timer.cancel();
  _stream.dispose();
  super.dispose();
}

@override
Widget build(BuildContext context) {
  final theme = Theme.of(context);
  return SizedBox(
    width: 50,
    height: 24,
    child: Column(
      crossAxisAlignment: .stretch,
      spacing: 1,
      children: [
        Expanded(
          child: Scrollbar(
            style: theme.border,
            child: ListView(
              stickToBottom: true,
              children: [
                MarkdownView.stream(
                  _stream,
                  mode: RichScrollMode.inline,
                ),
              ],
            ),
          ),
        ),
        Row(
          spacing: 2,
          children: [
            Button('restart', onPressed: _restart),
            Text('$_history settled', style: theme.muted),
          ],
        ),
      ],
    ),
  );
}
```

### Options

| option | values | starts at |
| --- | --- | --- |
| eager lines | on, off | false |
| width | 30 cells to 72 cells | 50 |

## MarkdownHooks

Blocks an app draws itself. MarkdownHooks.codeBlockBuilders maps the language of a fence to a widget, made once the block is closed: a chart is a Sparkline, a mermaid fence boxes. A fence that is still open, the last, shows as plain code, as does the formula of a math block, until its hook draws it. Copying across a widget gives its source, in the order of the document.

Package: `twk_rich`.

API: [`MarkdownHooks`](https://pub.dev/documentation/twk_rich/latest/twk_rich/MarkdownHooks-class.html).

### Code

```dart
// the answer in pieces, as a model's tokens come
static const _pieces = [
  '## Custom blocks\n\nA `chart` fence is a widget once it is closed:\n\n',
  '```chart\n3 5 4 8 6 9 7 12 10 14\n',
  '```\n\n',
  'Inline \$x^2\$ is math, \$5 and \$10 are not.\n\n',
  '\$\$\n',
  '\\sum_{i=1}^{n} i = \\frac{n(n+1)}{2}\n',
  '\$\$\n\n',
  '```mermaid\ngraph LR\n  parse --> lower\n  lower --> paint\n',
  '```\n',
];

// the last piece, the end of the mermaid fence, is not fed yet
static const _first = 8;

// held in fields: hooks that compare equal keep the widgets made
late final _hooks = MarkdownHooks(
  codeBlockBuilders: {'chart': _chart, 'mermaid': _mermaid},
  mathBlockBuilder: _formula,
  mathInlineBuilder: (latex) => [
    Span(latex, const Style(attrs: Attr.italic)),
  ],
  // a bar at the rows of code drawn as text: a fence still open
  blockChromeBuilder: (block) =>
      block is MdCodeBlock ? (text: '▎ ', style: const Style()) : null,
);

int _fed = _first;
late MarkdownStream _stream = _streamOf(_first);

MarkdownStream _streamOf(int pieces) => MarkdownStream(
  _pieces.take(pieces).join(),
  SettlePolicy.block,
  MarkdownSyntax.extended,
);

Widget _chart(MdCodeBlock block) => Sparkline(
  data: [for (final n in block.code.split(' ')) ?double.tryParse(n.trim())],
  style: Theme.of(context).primary,
);

Widget _formula(MdMathBlock block) =>
    Text(block.lines.join(' '), style: Theme.of(context).accent);

Widget _mermaid(MdCodeBlock block) {
  final names = <String>{
    for (final m in RegExp(r'\w+').allMatches(block.code)) m[0]!,
  }..removeAll(const {'graph', 'LR'});
  return Row(
    spacing: 1,
    children: [
      for (final (i, name) in names.indexed) ...[
        if (i > 0) const Text('→'),
        Text('[$name]', style: Theme.of(context).success),
      ],
    ],
  );
}

void _step() => setState(() {
  if (_fed == _pieces.length) {
    _stream.dispose();
    _stream = _streamOf(_fed = _first);
  } else {
    _stream.add(_pieces[_fed++]);
  }
});

@override
void dispose() {
  _stream.dispose();
  super.dispose();
}

@override
Widget build(BuildContext context) => SizedBox(
  width: 56,
  height: 18,
  child: Column(
    crossAxisAlignment: .stretch,
    spacing: 1,
    children: [
      Expanded(
        child: MarkdownView.stream(_stream, hooks: _hooks),
      ),
      Button(
        _fed == _pieces.length ? 'start again' : 'close the fence',
        onPressed: _step,
      ),
    ],
  ),
);
```

## CodeView

Source code highlighted for its language (every one twk_rich knows, chosen from a list), with line numbers, its long lines wrapped or cut off at the width; a CodeController scrolls it to a line, highlights lines and finds text.

Package: `twk_rich`.

API: [`CodeView`](https://pub.dev/documentation/twk_rich/latest/twk_rich/CodeView-class.html).

### Code

```dart
const _source = r'''
import 'package:twk/twk.dart';

/// Counts the presses of the space bar.
final class Counter extends StatefulWidget {
  const Counter({super.key, this.start = 0});

  final int start;

  @override
  State<Counter> createState() => _CounterState();
}

final class _CounterState extends State<Counter> {
  late var _count = widget.start;

  @override
  Widget build(BuildContext context) => KeyBindings(
    {'space': () => setState(() => _count++)},
    child: Text('Pressed $_count times, ${_count.isEven ? 'even' : 'odd'}'),
  );
}
''';

@override
Widget build(BuildContext context) {
  final theme = Theme.of(context);
  return SizedBox(
    width: 56,
    height: 22,
    child: Scrollbar(
      style: theme.border,
      child: CodeView(
        _source,
        language: dartLanguage,
        lineNumbers: true,
        wrap: .word,
      ),
    ),
  );
}
```

### Options

| option | values | starts at |
| --- | --- | --- |
| language | assembly, bash, c, cmake, cpp, csharp, css, dart, diff, dockerfile, dotenv, go, gomod, groovy, html, ini, java, javascript, json, kotlin, ld, lua, makefile, markdown, php, python, ruby, rust, sql, swift, toml, typescript, yaml, plain | dart |
| line numbers | on, off | true |
| changes | on, off | false |
| wrap | none, word, grapheme | word |
| width | 24 cells to 80 cells | 56 |
| rows | all, 10 | all |
| first line | 1, 120 | 1 |
| to line 18 | none, least, ½ | none |
| highlight | none, 14, 13–16 | none |
| find | on, off | false |

## SyntaxThemeScope

The styles of the code below it, a style for each kind of token, in place of those derived from the theme: a SyntaxTheme of its own, or the derived one with a few changed.

Package: `twk_rich`.

API: [`SyntaxThemeScope`](https://pub.dev/documentation/twk_rich/latest/twk_rich/SyntaxThemeScope-class.html).

### Code

```dart
const _source = r'''
/// Says hello to the user, twice.
@override
Widget build(BuildContext context) {
  final name = 'user', times = 2;
  return Text('Hello, $name! ' * times);
}
''';

@override
Widget build(BuildContext context) {
  final theme = Theme.of(context);
  return SyntaxThemeScope(
    // the theme derived from the Theme, three kinds
    // of token changed
    theme: SyntaxTheme.from(theme).copyWith(
      keyword: theme.error.merge(const .new(attrs: Attr.bold)),
      string: theme.warning,
      comment: theme.muted,
    ),
    child: const IntrinsicWidth(
      child: CodeView(
        _source,
        language: dartLanguage,
        mode: .inline,
      ),
    ),
  );
}
```

### Options

| option | values | starts at |
| --- | --- | --- |
| syntax theme | copyWith, own, none | copyWith |

## DiffView

The changes between two texts, unified or side by side, the words that changed marked and both sides highlighted, long lines wrapped or scrolled along, ] and [ from hunk to hunk; its lines are selected and copied without their numbers.

Package: `twk_rich`.

API: [`DiffView`](https://pub.dev/documentation/twk_rich/latest/twk_rich/DiffView-class.html).

### Code

```dart
const _before = r'''
import 'dart:io';

/// Greets [name] on the terminal.
String greet(String name) {
  return 'Hello, ' + name + '!';
}

/// The names to greet, one a line.
List<String> readNames(String path) {
  final file = File(path);
  final lines = file.readAsLinesSync();
  return lines.where((l) => l.isNotEmpty).toList();
}

void main(List<String> args) {
  final names = readNames(args.first);
  for (final name in names) {
    print(greet(name));
  }
  print('Greeted ${names.length} names.');
}
''';

const _after = r'''
import 'dart:io';

/// Greets [name] on the terminal, in [language].
String greet(String name, {String language = 'en'}) {
  return '${hello[language]}, $name!';
}

const hello = {'en': 'Hello', 'uk': 'Привіт'};

/// The names to greet, one a line.
List<String> readNames(String path) {
  final file = File(path);
  final lines = file.readAsLinesSync();
  return lines.where((l) => l.isNotEmpty).toList();
}

void main(List<String> args) {
  final names = readNames(args.first);
  final language = args.length > 1 ? args[1] : 'en';
  for (final name in names) {
    print(greet(name, language: language));
  }
}
''';

final _diff = Diff.between(_before, _after, path: 'bin/greet.dart');

@override
Widget build(BuildContext context) {
  return SizedBox(
    width: 56,
    height: 22,
    child: Scrollbar(
      style: Theme.of(context).border,
      // drag across the lines to select their code
      child: SelectionArea(child: DiffView(_diff)),
    ),
  );
}
```

### Options

| option | values | starts at |
| --- | --- | --- |
| layout | unified, sideBySide | unified |
| context | 3 lines, 1, 0 | 3 lines |
| edit live | on, off | false |
| wrap | cut off, broken | cut off |
| language | the path's, plain | the path's |

## JsonView

JSON or a Dart value as a tree that folds, each kind of value in its color, in a viewport you select in with the mouse: / searches keys and values, c copies the path of the value selected, y the value, f filters the keys.

Package: `twk_rich`.

API: [`JsonView`](https://pub.dev/documentation/twk_rich/latest/twk_rich/JsonView-class.html).

### Code

```dart
static const _package = {
  'name': 'twk',
  'version': '0.1.0',
  'description': 'Widgets for terminal apps, laid out as Flutter lays them',
  'private': true,
  'score': 0.97,
  'homepage': null,
  'environment': {'sdk': '^3.13.5'},
  'dependencies': {'args': '^2.7.0', 'meta': '^1.16.0', 'path': '^1.9.1'},
  'scripts': ['quick', 'handover', 'bench'],
};

final _view = JsonController();
var _copied = '';

@override
void dispose() {
  _view.dispose();
  super.dispose();
}

@override
Widget build(BuildContext context) {
  final theme = Theme.of(context);
  return Column(
    mainAxisSize: .min,
    crossAxisAlignment: .start,
    spacing: 1,
    children: [
      SizedBox(
        width: 50,
        height: 14,
        child: JsonView(
          value: _package,
          controller: _view,
          onPathCopied: (path) => setState(() => _copied = path),
        ),
      ),
      Text.rich([
        Span('copied: ', theme.muted),
        if (_copied.isEmpty)
          Span('nothing', theme.muted)
        else
          Span(_copied),
      ]),
    ],
  );
}
```

### Options

| option | values | starts at |
| --- | --- | --- |
| expanded depth | 1, 2, 0 | 1 |
| sort keys | on, off | false |
| strings cut at | 200, 24 | 200 |

## BigText

Text in letters several cells tall, drawn with full or half blocks or with box drawing, in a font of its own.

Package: `twk_rich`.

API: [`BigText`](https://pub.dev/documentation/twk_rich/latest/twk_rich/BigText-class.html).

### Code

```dart
final _controller = TextEditingController(text: 'Hello');
final _focus = FocusNode(debugLabel: 'text');

@override
void initState() {
  super.initState();
  _focus.addListener(() => setState(() {}));
}

@override
void dispose() {
  _controller.dispose();
  _focus.dispose();
  super.dispose();
}

@override
Widget build(BuildContext context) {
  final theme = Theme.of(context);
  return Column(
    mainAxisSize: .min,
    spacing: 1,
    children: [
      // what the field and the gap leave: the font that fits in it
      Flexible(child: BigText(_controller.text, style: theme.primary)),
      SizedBox(
        width: 30,
        child: Box(
          border: .all(
            type: .rounded,
            style: _focus.hasFocus ? theme.primary : theme.border,
          ),
          child: TextField(
            controller: _controller,
            focusNode: _focus,
            placeholder: 'type here',
            maxLength: 24,
            onChanged: (_) => setState(() {}),
          ),
        ),
      ),
    ],
  );
}
```

### Options

| option | values | starts at |
| --- | --- | --- |
| font | fit, large, block, thin, small | fit |
| text | typed, clock, two lines | typed |
| align | left, center, right | left |
| style | primary, accent, success, warning, info | primary |

## RichViewport

A document of thousands of items through a window: only the rows in view are built and painted, from a pool of painters. Panes sit side by side, each with a gutter nobody selects; a line wider than the window scrolls along the other axis. Arrow keys, PageUp and PageDown and the wheel scroll it.

Package: `twk_rich`.

API: [`RichViewport`](https://pub.dev/documentation/twk_rich/latest/twk_rich/RichViewport-class.html).

### Code

```dart
static const _gutter = Pen(attrs: Attr.dim);

// 3000 items, the third a line far wider than the window
late final _document = ListDocument([
  for (var i = 0; i < 3000; i++)
    TextDocItem(
      key: i,
      panes: [
        for (final (id, text) in [
          (0, i == 2 ? 'a long line ${'.' * 200} its end' : 'item $i'),
          (1, 'note $i'),
        ])
          DocPane(
            id: id,
            content: SpanDocContent([(text, const Pen())]),
            rawText: text,
            // the line numbers: drawn, never selected or searched
            gutterWidth: 5,
            gutterSpans: [('${i + 1} '.padLeft(5), _gutter)],
          ),
      ],
    ),
]);

final _controller = RichDocumentController();

@override
void initState() {
  super.initState();
  // along the other axis once the view has been laid out
  AppBinding.maybeOf(
    context,
  )?.scheduleFrameCallback((_) => _controller.scrollBy(columns: 2));
}

@override
void dispose() {
  _controller.dispose();
  _document.dispose();
  super.dispose();
}

@override
Widget build(BuildContext context) => SizedBox(
  width: 50,
  height: 12,
  child: RichViewport(document: _document, controller: _controller),
);
```

## QrCode

Text as a QR code a phone's camera reads: in half blocks, two modules to a cell, black on white whatever the theme, with as much of the quiet zone around it as the rows allow.

Package: `twk_rich`.

API: [`QrCode`](https://pub.dev/documentation/twk_rich/latest/twk_rich/QrCode-class.html).

### Code

```dart
@override
Widget build(BuildContext context) {
  final theme = Theme.of(context);
  // the mode of fewest bits, the smallest version, the
  // mask the penalty rules score lowest
  final symbol = QrSymbol.encode('20261019', level: .medium);
  return LayoutBuilder(
    builder: (context, constraints) => Row(
      mainAxisSize: .min,
      crossAxisAlignment: .start,
      spacing: 2,
      children: [
        // in half blocks, black on white; in fewer rows than it
        // asks for, a narrower quiet zone, the whole symbol shown
        QrCode.symbol(
          symbol,
          quietZone: ((2 * constraints.maxHeight - symbol.size) ~/ 2).clamp(0, 4),
        ),
        Text.rich([
          Span('version ', theme.muted),
          Span('${symbol.version}\n'),
          Span('mask ', theme.muted),
          Span('${symbol.mask}\n'),
          Span('mode ', theme.muted),
          Span(symbol.mode.name),
          // taller than the rows there are even without a quiet
          // zone: cut off at its bottom, which a camera can't read
          if ((symbol.size + 1) ~/ 2 > constraints.maxHeight) ...[
            Span('\n\nneeds ', theme.warning),
            Span('${(symbol.size + 1) ~/ 2} rows'),
          ],
        ]),
      ],
    ),
  );
}
```

### Options

| option | values | starts at |
| --- | --- | --- |
| text | link, wifi, digits | digits |
| level | low, medium, quartile, high | medium |
| quiet zone | 0 modules to 4 modules | 4 |
| inverted | on, off | false |
