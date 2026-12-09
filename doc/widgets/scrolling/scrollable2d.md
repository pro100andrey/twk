---
title: "Scrollable2D"
group: "Scrolling"
package: "twk"
about: "A viewport scrolled along both axes: the wheel and the arrows move it down and across, one position and controller per axis."
image: "packages/gallery/doc/shots/scrolling/scrollable2d.dark.svg"
image_light: "packages/gallery/doc/shots/scrolling/scrollable2d.light.svg"
route: "#/scrolling/scrollable2d"
---
# Scrollable2D

A viewport scrolled along both axes: the wheel and the arrows move it down and across, one position and controller per axis.

| Dark | Light |
| --- | --- |
| ![Scrollable2D, dark](../../../packages/gallery/doc/shots/scrolling/scrollable2d.dark.svg) | ![Scrollable2D, light](../../../packages/gallery/doc/shots/scrolling/scrollable2d.light.svg) |

## Code

The Dart that builds it, as the gallery's Code tab shows it with the
options as they start:

```dart
final _vertical = ScrollController();
final _horizontal = ScrollController();

@override
void dispose() {
  _vertical.dispose();
  _horizontal.dispose();
  super.dispose();
}

// row y: its number, then the columns, a bar at each ten
String _row(int y) =>
    '${y + 1}'.padLeft(3) +
    String.fromCharCodes([
      for (var x = 0; x < 100; x++)
        if (x % 10 == 0) 0x7c else 0x30 + x % 10,
    ]);

@override
Widget build(BuildContext context) {
  final theme = Theme.of(context);
  return Column(
    mainAxisSize: .min,
    crossAxisAlignment: .start,
    spacing: 1,
    children: [
      SizedBox(
        width: 34,
        height: 8,
        // the border primary while the focus is in it
        child: FocusBuilder(
          builder: (context, hasFocus, child) => Box(
            border: .all(
              type: .rounded,
              style: hasFocus ? theme.primary : theme.border,
            ),
            child: child,
          ),
          child: Scrollable2D(
            verticalController: _vertical,
            horizontalController: _horizontal,
            viewportBuilder: (context, vertical, horizontal) =>
                LayoutBuilder(
              builder: (context, constraints) {
                vertical.applyExtents(constraints.maxHeight, 40);
                horizontal.applyExtents(
                  constraints.maxWidth,
                  103,
                );
                return ListenableBuilder(
                  listenable: Listenable.merge([vertical, horizontal]),
                  builder: (_, _) => Column(
                    crossAxisAlignment: .start,
                    children: [
                      for (
                        var y = vertical.pixels;
                        y < 40 &&
                            y < vertical.pixels + constraints.maxHeight;
                        y++
                      )
                        Text(
                          _row(y).substring(
                            horizontal.pixels,
                            horizontal.pixels + constraints.maxWidth,
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
      ListenableBuilder(
        listenable: Listenable.merge([_vertical, _horizontal]),
        builder: (context, _) => Text.rich([
          Span('row ', theme.muted),
          Span('${_vertical.offset}'),
          Span(', column ', theme.muted),
          Span('${_horizontal.offset}'),
        ]),
      ),
    ],
  );
}
```

## More

- API: [`Scrollable2D`](https://pub.dev/documentation/twk/latest/twk/Scrollable2D-class.html).
- Also in Scrolling: [SingleChildScrollView](singlechildscrollview.md), [Scrollable](scrollable.md), [ListView](listview.md), [LogView](logview.md), [Scrollbar](scrollbar.md).
- Live in the gallery:
  `dart run packages/gallery/bin/gallery.dart --route='#/scrolling/scrollable2d'`.
- [Scrolling](../scrolling.md) · [All groups](../README.md)
