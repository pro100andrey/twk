---
title: "RichViewport"
group: "Rich"
package: "twk_rich"
about: "A document of thousands of items through a window: only the rows in view are built and painted, from a pool of painters. Panes sit side by side, each with a gutter nobody selects; a line wider than the window scrolls along the other axis. Arrow keys, PageUp and PageDown and the wheel scroll it."
image: "packages/gallery/doc/shots/rich/richviewport.dark.svg"
image_light: "packages/gallery/doc/shots/rich/richviewport.light.svg"
route: "#/rich/richviewport"
---
# RichViewport

A document of thousands of items through a window: only the rows in view are built and painted, from a pool of painters. Panes sit side by side, each with a gutter nobody selects; a line wider than the window scrolls along the other axis. Arrow keys, PageUp and PageDown and the wheel scroll it.

| Dark | Light |
| --- | --- |
| ![RichViewport, dark](../../../packages/gallery/doc/shots/rich/richviewport.dark.svg) | ![RichViewport, light](../../../packages/gallery/doc/shots/rich/richviewport.light.svg) |

In [twk_rich](../../../packages/twk_rich/README.md), besides twk.

## Code

The Dart that builds it, as the gallery's Code tab shows it with the
options as they start:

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

## More

- API: [`RichViewport`](https://pub.dev/documentation/twk_rich/latest/twk_rich/RichViewport-class.html).
- Also in Rich: [MarkdownView](markdownview.md), [MarkdownStream](markdownstream.md), [MarkdownHooks](markdownhooks.md), [CodeView](codeview.md), [SyntaxThemeScope](syntaxthemescope.md), [DiffView](diffview.md), [JsonView](jsonview.md), [BigText](bigtext.md), [QrCode](qrcode.md).
- Live in the gallery:
  `dart run packages/gallery/bin/gallery.dart --route='#/rich/richviewport'`.
- [Rich](../rich.md) · [All groups](../README.md)
