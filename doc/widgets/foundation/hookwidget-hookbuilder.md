---
title: "HookWidget, HookBuilder"
group: "Foundation"
package: "twk"
about: "State, effects and timers kept by calling functions in a build: useState, useEffect, useRef and useInterval, disposed with the widget; HookBuilder is a HookWidget written in place."
image: "packages/gallery/doc/shots/foundation/hookwidget-hookbuilder.dark.svg"
image_light: "packages/gallery/doc/shots/foundation/hookwidget-hookbuilder.light.svg"
route: "#/foundation/hookwidget-hookbuilder"
---
# HookWidget, HookBuilder

State, effects and timers kept by calling functions in a build: useState, useEffect, useRef and useInterval, disposed with the widget; HookBuilder is a HookWidget written in place.

| Dark | Light |
| --- | --- |
| ![HookWidget, HookBuilder, dark](../../../packages/gallery/doc/shots/foundation/hookwidget-hookbuilder.dark.svg) | ![HookWidget, HookBuilder, light](../../../packages/gallery/doc/shots/foundation/hookwidget-hookbuilder.light.svg) |

## Code

The Dart that builds it, as the gallery's Code tab shows it with the
options as they start:

```dart
import 'package:twk/hooks.dart';
import 'package:twk/twk.dart';

void main() => runApp(const Demo());

final class Demo extends HookWidget {
  const Demo({super.key});

  @override
  Widget build(BuildContext context) {
    final shown = useState(true);
    return Column(
      mainAxisSize: .min,
      crossAxisAlignment: .start,
      spacing: 1,
      children: [
        Button(
          shown.value ? 'Hide' : 'Show',
          onPressed: () => shown.value = !shown.value,
        ),
        // its hooks are disposed as it leaves the tree
        if (shown.value) HookBuilder(builder: _clock),
      ],
    );
  }
}

Widget _clock(BuildContext context) {
  // a value whose changes build again
  final count = useState(0);
  final seconds = useState(0);
  // one more each second, until the widget is gone
  useInterval(const Duration(seconds: 1), () => seconds.value++);
  // a ref changes without a build
  final started = useRef(0);
  final stopped = useRef(0);
  // runs again, the last run cleaned up, when the count changes
  useEffect(() {
    started.value++;
    return () => stopped.value++;
  }, [count.value]);
  return Column(
    mainAxisSize: .min,
    crossAxisAlignment: .start,
    spacing: 1,
    children: [
      Button('Count', onPressed: () => count.value++),
      Text('useState: ${count.value}'),
      Text('useInterval: ${seconds.value} s'),
      Text('useEffect: started ${started.value}, stopped ${stopped.value}'),
    ],
  );
}
```

## Options

What the gallery lets you change, and what each starts at:

| option | values | starts at |
| --- | --- | --- |
| effect keys | [count.value], none given | [count.value] |

## More

- API: [`HookWidget`](https://pub.dev/documentation/twk/latest/hooks/HookWidget-class.html), [`HookBuilder`](https://pub.dev/documentation/twk/latest/hooks/HookBuilder-class.html).
- Also in Foundation: [ListenableBuilder](listenablebuilder.md), [FutureBuilder, StreamBuilder](futurebuilder-streambuilder.md).
- Live in the gallery:
  `dart run packages/gallery/bin/gallery.dart --route='#/foundation/hookwidget-hookbuilder'`.
- [Foundation](../foundation.md) · [All groups](../README.md)
