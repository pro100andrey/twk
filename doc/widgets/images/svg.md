---
title: "SVG"
group: "Images"
package: "twk_rich"
about: "A TinySVG document read by parseSvg (package:twk_rich/svg.dart) into a VectorPicture, which Image draws again for each box and each cell density instead of scaling pixels: widen it and the curve stays crisp, in half blocks (1 × 2 pixels a cell), quadrants (2 × 2), sextants (2 × 3), octants (2 × 4) or braille (2 × 4)."
image: "packages/gallery/doc/shots/images/svg.dark.svg"
image_light: "packages/gallery/doc/shots/images/svg.light.svg"
route: "#/images/svg"
---
# SVG

A TinySVG document read by parseSvg (package:twk_rich/svg.dart) into a VectorPicture, which Image draws again for each box and each cell density instead of scaling pixels: widen it and the curve stays crisp, in half blocks (1 × 2 pixels a cell), quadrants (2 × 2), sextants (2 × 3), octants (2 × 4) or braille (2 × 4).

| Dark | Light |
| --- | --- |
| ![SVG, dark](../../../packages/gallery/doc/shots/images/svg.dark.svg) | ![SVG, light](../../../packages/gallery/doc/shots/images/svg.light.svg) |

In [twk_rich](../../../packages/twk_rich/README.md), besides twk.

## Code

The Dart that builds it, as the gallery's Code tab shows it with the
options as they start:

```dart
import 'package:twk_rich/svg.dart';

const _svg = '''
<svg viewBox="0 0 100 60">
  <defs>
    <radialGradient id="sun">
      <stop offset="0" stop-color="#ffd166"/>
      <stop offset="1" stop-color="#ef476f"/>
    </radialGradient>
  </defs>
  <circle cx="30" cy="30" r="24" fill="url(#sun)"/>
  <path d="M52 50 C 62 4, 82 4, 94 40" fill="none" stroke="#06d6a0"
      stroke-width="5" stroke-linecap="round"/>
</svg>
''';

// read once: a bad document throws an SvgException
final _picture = parseSvg(_svg);

@override
Widget build(BuildContext context) => Image(
  ImageSource.vector(_picture),
  width: 40,
  blockMode: .half,
  // in blocks wherever it runs; without it the terminal's graphics
  // protocol where it has one: kitty, sixel or iTerm2
  forceBlocks: true,
);
```

## Options

What the gallery lets you change, and what each starts at:

| option | values | starts at |
| --- | --- | --- |
| drawn | half, quadrant, sextant, octant, braille | half |
| width | 8 cells to 80 cells | 40 |

## More

- Also in Images: [Image](image.md).
- Live in the gallery:
  `dart run packages/gallery/bin/gallery.dart --route='#/images/svg'`.
- [Images](../images.md) · [All groups](../README.md)
