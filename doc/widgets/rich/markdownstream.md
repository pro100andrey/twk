---
title: "MarkdownStream"
group: "Rich"
package: "twk_rich"
about: "An answer that arrives in pieces: MarkdownStream.add takes each, MarkdownView.stream shows the stream, making rows of the blocks that changed and leaving those settled alone. takeSettled gives what an app puts in the terminal history; with SettlePolicy.eagerLines it gives a block of code line by line as it is written, not at its end. restart asks the model again."
image: "packages/gallery/doc/shots/rich/markdownstream.dark.svg"
image_light: "packages/gallery/doc/shots/rich/markdownstream.light.svg"
route: "#/rich/markdownstream"
---
# MarkdownStream

An answer that arrives in pieces: MarkdownStream.add takes each, MarkdownView.stream shows the stream, making rows of the blocks that changed and leaving those settled alone. takeSettled gives what an app puts in the terminal history; with SettlePolicy.eagerLines it gives a block of code line by line as it is written, not at its end. restart asks the model again.

| Dark | Light |
| --- | --- |
| ![MarkdownStream, dark](../../../packages/gallery/doc/shots/rich/markdownstream.dark.svg) | ![MarkdownStream, light](../../../packages/gallery/doc/shots/rich/markdownstream.light.svg) |

In [twk_rich](../../../packages/twk_rich/README.md), besides twk.

## Code

The Dart that builds it, as the gallery's Code tab shows it with the
options as they start:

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

## Options

What the gallery lets you change, and what each starts at:

| option | values | starts at |
| --- | --- | --- |
| eager lines | on, off | false |
| width | 30 cells to 72 cells | 50 |

## More

- API: [`MarkdownStream`](https://pub.dev/documentation/twk_rich/latest/twk_rich/MarkdownStream-class.html).
- Also in Rich: [MarkdownView](markdownview.md), [MarkdownHooks](markdownhooks.md), [CodeView](codeview.md), [SyntaxThemeScope](syntaxthemescope.md), [DiffView](diffview.md), [JsonView](jsonview.md), [BigText](bigtext.md), [RichViewport](richviewport.md), [QrCode](qrcode.md).
- Live in the gallery:
  `dart run packages/gallery/bin/gallery.dart --route='#/rich/markdownstream'`.
- [Rich](../rich.md) · [All groups](../README.md)
