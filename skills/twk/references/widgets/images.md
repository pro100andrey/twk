<!-- Written by tool/skill_references from doc/widgets; do not edit. -->
# Images

PNG, JPEG, GIF and APNG pictures, in the terminal’s graphics or in block characters.

[All widgets](../widgets.md)

## Image

A PNG, JPEG, GIF or APNG fitted to its cells; a GIF or APNG with frames plays on the app’s clock, each frame drawn as it comes, and kitty, which plays an animation itself, is sent all the frames once. A TickerMode that is off stands it on the frame it shows. Where the terminal has a graphics protocol (kitty, sixel, iTerm2) its pixels are placed over the cells (drawn: protocol); where it has none, or with forceBlocks, it is drawn in characters: half blocks, quadrants, sextants (Unicode 13), octants (Unicode 16), braille or plain ASCII. Left to detected, the default, it is sextants where the terminal is known to draw them itself (kitty, foot, Ghostty, WezTerm, Konsole, VTE and a few more) and half blocks elsewhere; TWK_IMAGE_BLOCKS names a mode for all images.

Package: `twk_rich`.

API: [`Image`](https://pub.dev/documentation/twk_rich/latest/image/Image-class.html).

### Code

```dart
@override
Widget build(BuildContext context) => Image.file(
  'assets/lake.jpg', // 240 × 160 pixels
  width: 44,
  height: 12,
  // in blocks wherever it runs; without it the terminal's graphics
  // protocol where it has one: kitty, sixel or iTerm2
  forceBlocks: true,
);
```

### Options

| option | values | starts at |
| --- | --- | --- |
| picture | lake.jpg, logo.png, orbit.gif | lake.jpg |
| fit | contain, cover, fill, scaleDown | contain |
| alignment | center, topLeft, centerLeft, centerRight, bottomRight | center |
| drawn | detected, half, quadrant, sextant, octant, braille, ascii, protocol | detected |
| width | 8 cells to 80 cells | 44 |
| height | 3 rows to 30 rows | 12 |

## SVG

A TinySVG document read by parseSvg (package:twk_rich/svg.dart) into a VectorPicture, which Image draws again for each box and each cell density instead of scaling pixels: widen it and the curve stays crisp, in half blocks (1 × 2 pixels a cell), quadrants (2 × 2), sextants (2 × 3), octants (2 × 4) or braille (2 × 4).

Package: `twk_rich`.

### Code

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

### Options

| option | values | starts at |
| --- | --- | --- |
| drawn | half, quadrant, sextant, octant, braille | half |
| width | 8 cells to 80 cells | 40 |
