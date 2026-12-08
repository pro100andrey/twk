---
title: "MultiClickScope"
group: "Mouse"
package: "twk"
about: "How long after a release the next press is one more click, for the links, fields and selections below it: a counter that asks it counts the same clicks."
image: "packages/gallery/doc/shots/mouse/multiclickscope.dark.svg"
image_light: "packages/gallery/doc/shots/mouse/multiclickscope.light.svg"
route: "#/mouse/multiclickscope"
---
# MultiClickScope

How long after a release the next press is one more click, for the links, fields and selections below it: a counter that asks it counts the same clicks.

| Dark | Light |
| --- | --- |
| ![MultiClickScope, dark](../../../packages/gallery/doc/shots/mouse/multiclickscope.dark.svg) | ![MultiClickScope, light](../../../packages/gallery/doc/shots/mouse/multiclickscope.light.svg) |

## Code

The Dart that builds it, as the gallery's Code tab shows it with the
options as they start:

```dart
var _multi = MultiClick();
final _counts = [0, 0, 0];
var _clicks = 0;

@override
Widget build(BuildContext context) => MultiClickScope(
  interval: const Duration(milliseconds: 300),
  child: Builder(
    builder: (context) {
      final theme = Theme.of(context);
      // the scope above says the interval; a counter has it from there
      final interval = MultiClickScope.intervalOf(context);
      if (interval != _multi.interval) {
        _multi = MultiClick(interval: interval);
      }
      final clock = AppBinding.of(context).twkApp.clock;
      return Column(
        mainAxisSize: .min,
        crossAxisAlignment: .start,
        spacing: 1,
        children: [
          Listener(
            onPointerDown: (event) {
              if (event.button == 0) {
                setState(() {
                  _clicks = _multi.press(event, clock);
                  _counts[_clicks - 1]++;
                });
              }
            },
            onPointerUp: (event) => _multi.release(clock),
            behavior: .opaque,
            child: SizedBox(
              width: 36,
              height: 7,
              child: Box(
                border: .all(type: .rounded, style: theme.border),
                child: Box(
                  style: theme.surface,
                  child: Center(
                    child: Text(
                      _clicks == 0
                          ? 'click me again and again'
                          : const ['click', 'double', 'triple']
                              [_clicks - 1],
                      style: _clicks == 0 ? theme.muted : const Style(),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Text.rich([
            Span('single ', theme.muted),
            Span('${_counts[0]}'),
            Span(', double ', theme.muted),
            Span('${_counts[1]}'),
            Span(', triple ', theme.muted),
            Span('${_counts[2]}'),
          ]),
        ],
      );
    },
  ),
);
```

## Options

What the gallery lets you change, and what each starts at:

| option | values | starts at |
| --- | --- | --- |
| interval | 300 ms, 800 ms | 300 ms |

## More

- API: [`MultiClickScope`](https://pub.dev/documentation/twk/latest/twk/MultiClickScope-class.html).
- Also in Mouse: [GestureDetector](gesturedetector.md), [Listener, MouseRegion](listener-mouseregion.md), [IgnorePointer, AbsorbPointer](ignorepointer-absorbpointer.md), [SelectionArea](selectionarea.md), [Draggable, DragTarget](draggable-dragtarget.md).
- Live in the gallery:
  `dart run packages/gallery/bin/gallery.dart --route='#/mouse/multiclickscope'`.
- [Mouse](../mouse.md) · [All groups](../README.md)
