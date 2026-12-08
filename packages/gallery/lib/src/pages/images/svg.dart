// The SVG page.
part of 'images.dart';

/// The picture the SVG page draws: a gradient circle and a stroked curve.
const _svgSource = '''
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
</svg>''';

/// The parsed picture, once: the page's builds and its Code's share it.
final VectorPicture _svgPicture = parseSvg(_svgSource);

/// The SVG page's `mode` option.
const _svgMode = ChoiceOption<String>(
  'mode',
  'drawn',
  values: ['half', 'quadrant', 'sextant', 'octant', 'braille'],
);

/// The SVG page's `width` option.
final _svgWidth = SliderOption(
  'width',
  'width',
  min: 8,
  max: 80,
  initial: 40,
  format: (v) => '$v cells',
);

/// The rows the picture takes at the option's width: its aspect (100 by
/// 60) over cells twice as tall as wide, within the room.
int _svgRows(Options o, StageRoom room) => math.min(
  (o(_svgWidth).toInt() * 3 + 9) ~/ 10,
  math.max(3, room.height),
);

final _svg = GalleryPage(
  group: _group,
  title: 'SVG',
  about:
      'A TinySVG document read by parseSvg (package:twk_rich/svg.dart) into '
      'a VectorPicture, which Image draws again for each box and each cell '
      'density instead of scaling pixels: widen it and the curve stays '
      'crisp, in half blocks (1 × 2 pixels a cell), quadrants (2 × 2), '
      'sextants (2 × 3), octants (2 × 4) or braille (2 × 4).',
  options: [_svgMode, _svgWidth],
  build: (context, o) => Image(
    ImageSource.vector(_svgPicture),
    width: o(_svgWidth).toInt(),
    blockMode: BlockMode.values.byName(o(_svgMode)),
    forceBlocks: true,
  ),
  heightIn: _svgRows,
  code: (o) => [
    "import 'package:twk_rich/svg.dart';",
    '',
    "const _svg = '''",
    ..._svgSource.split('\n'),
    "''';",
    '',
    '// read once: a bad document throws an SvgException',
    'final _picture = parseSvg(_svg);',
    '',
    '@override',
    'Widget build(BuildContext context) => Image(',
    '  ImageSource.vector(_picture),',
    '  width: ${o.nameOf(_svgWidth)},',
    '  blockMode: .${o.nameOf(_svgMode)},',
    "  // in blocks wherever it runs; without it the terminal's graphics",
    '  // protocol where it has one: kitty, sixel or iTerm2',
    '  forceBlocks: true,',
    ');',
  ].join('\n'),
);
