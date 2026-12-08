// BlockImage's packed storage, its cells' alpha, the two-colour split over
// transparency edges, the conversion's isolation from any other, and the
// dithering of the degraded colour modes.
@TestOn('vm')
library;

import 'dart:isolate';

import 'package:test/test.dart';
import 'package:twk/twk.dart' show ColorMode;
import 'package:twk_rich/image.dart';

const _red = 0xFF0000;
const _blue = 0x0000FF;
const _white = 0xFFFFFF;

/// A bitmap of the pixels of [rows], `0xAARRGGBB` each.
Bitmap _argb(List<List<int>> rows) {
  final image = Bitmap(rows.first.length, rows.length);
  for (var y = 0; y < rows.length; y++) {
    for (var x = 0; x < rows[y].length; x++) {
      image.setPixel(x, y, rows[y][x]);
    }
  }
  return image;
}

/// 8 × 8 pixels, red growing across, green down, blue half.
Bitmap _gradient() {
  final image = Bitmap(8, 8);
  for (var y = 0; y < 8; y++) {
    for (var x = 0; x < 8; x++) {
      image.setPixel(x, y, 0xFF000000 | x * 36 << 16 | y * 36 << 8 | 128);
    }
  }
  return image;
}

/// A noisy [width] × [height] image, the same for the same [seed].
Bitmap _noise(int width, int height, int seed) {
  final image = Bitmap(width, height);
  var s = seed;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      s = (s * 1103515245 + 12345) & 0x7FFFFFFF;
      image.setPixel(x, y, (s >> 3) & 0xFF | ((s >> 11) & 0xFF) << 24 | s << 8);
    }
  }
  return image;
}

/// What the conversion is, as lists, to compare.
List<List<int>> _arrays(BlockImage b) => [
  [b.columns, b.rows],
  b.glyphs,
  b.fgRgba,
  b.bgRgba,
];

List<List<int>> _convert(({int seed, BlockMode mode, ColorMode color}) job) =>
    _arrays(
      BlockImage.fromPixels(
        _noise(40, 32, job.seed),
        mode: job.mode,
        colorMode: job.color,
      ),
    );

const _levels = {0, 95, 135, 175, 215, 255};

bool _in256(int rgb) {
  final r = rgb >> 16;
  final g = rgb >> 8 & 0xFF;
  final b = rgb & 0xFF;
  if (_levels.contains(r) && _levels.contains(g) && _levels.contains(b)) {
    return true;
  }
  return r == g && g == b && r >= 8 && r <= 238 && (r - 8) % 10 == 0;
}

const _xterm16 = {
  0x000000, 0xcd0000, 0x00cd00, 0xcdcd00, 0x0000ee, 0xcd00cd, 0x00cdcd, //
  0xe5e5e5, 0x7f7f7f, 0xff0000, 0x00ff00, 0xffff00, 0x5c5cff, 0xff00ff,
  0x00ffff, 0xffffff,
};

/// The colours the cells of [b] draw, `0xRRGGBB`.
Set<int> _colours(BlockImage b) => {
  for (var i = 0; i < b.glyphs.length; i++) ...[
    if (b.fgRgba[i] >>> 24 != 0) b.fgRgba[i] & 0xFFFFFF,
    if (b.bgRgba[i] >>> 24 != 0) b.bgRgba[i] & 0xFFFFFF,
  ],
};

void main() {
  group('the cells are packed', () {
    test('12 bytes a cell: a glyph, an ink and a ground of 4 each', () {
      final b = BlockImage.fromPixels(
        _noise(64, 64, 7),
        mode: BlockMode.octant,
      );
      expect(b.columns * b.rows, 32 * 16);
      expect(b.glyphs.length, b.columns * b.rows);
      expect(b.fgRgba.length, b.columns * b.rows);
      expect(b.bgRgba.length, b.columns * b.rows);
      expect(b.byteLength / (b.columns * b.rows), 12);
    });

    test('the arrays are read only', () {
      final b = BlockImage.fromPixels(_gradient());
      expect(() => b.glyphs[0] = 0, throwsUnsupportedError);
      expect(() => b.fgRgba[0] = 0, throwsUnsupportedError);
      expect(() => b.bgRgba[0] = 0, throwsUnsupportedError);
    });

    test('a cell not drawn is glyph 0, and cellAt says it is empty', () {
      final b = BlockImage.fromPixels(
        _argb([
          [0],
          [0x00FF0000],
        ]),
      );
      expect(b.glyphs, [0]);
      expect(b.cellAt(0, 0), BlockCell.empty);
      expect(b.hasTranslucent, isTrue);
    });
  });

  group('alpha', () {
    test('a half block keeps the alpha of each of its pixels', () {
      final b = BlockImage.fromPixels(
        _argb([
          [0x80FF0000],
          [0x400000FF],
        ]),
      );
      expect(
        b.cellAt(0, 0),
        const BlockCell('▀', fg: _red, bg: _blue, fgAlpha: 0x80, bgAlpha: 0x40),
      );
      expect(b.fgRgba, [0x80FF0000]);
      expect(b.bgRgba, [0x400000FF]);
      expect(b.hasTranslucent, isTrue);
    });

    test('opaque cells all over leave nothing translucent', () {
      final b = BlockImage.fromPixels(
        _argb([
          [0xFFFF0000, 0xFF0000FF],
          [0xFF00FF00, 0xFFFFFFFF],
        ]),
        mode: BlockMode.quadrant,
      );
      expect(b.hasTranslucent, isFalse);
    });

    test('a pixel that is half there is drawn, not dropped or made whole', () {
      final b = BlockImage.fromPixels(
        _argb([
          [0x7FFF0000],
          [0xFF0000FF],
        ]),
      );
      expect(b.cellAt(0, 0).fgAlpha, 0x7F);
      expect(b.cellAt(0, 0).fg, _red);
    });

    test('a background makes every pixel opaque, blended', () {
      final b = BlockImage.fromPixels(
        _argb([
          [0x80FF0000],
          [0x00FF0000],
        ]),
        background: 0x000000,
      );
      expect(b.fgRgba, [0xFF800000]);
      expect(b.bgRgba, [0xFF000000]);
      expect(b.hasTranslucent, isFalse);
    });

    test('a sprite edge keeps both its colours on a split cell', () {
      // opaque red on the left, blue a third there on the right: a mean
      // would be one colour of a muddy alpha
      final b = BlockImage.fromPixels(
        _argb([
          [0xFFFF0000, 0x550000FF],
          [0xFFFF0000, 0x550000FF],
        ]),
        mode: BlockMode.quadrant,
      );
      expect(
        b.cellAt(0, 0),
        const BlockCell('▌', fg: _red, bg: _blue, bgAlpha: 0x55),
      );
    });

    test('opaque ink and none: the ground is none, with the colour of '
        'nothing', () {
      final b = BlockImage.fromPixels(
        _argb([
          [0xFFFF0000, 0x000000FF],
          [0xFFFF0000, 0x000000FF],
        ]),
        mode: BlockMode.quadrant,
      );
      expect(b.cellAt(0, 0), const BlockCell('▌', fg: _red));
    });

    test('unpremultiplying weighs a colour by its alpha', () {
      // two blues, one near gone, beside a white: the pair's blue is the
      // opaque one's, not their plain mean
      final b = BlockImage.fromPixels(
        _argb([
          [0xFF0000FF, 0x05FF0000, 0xFFFFFFFF, 0xFFFFFFFF],
        ]),
        mode: BlockMode.quadrant,
      );
      expect(b.columns, 2);
      expect(b.cellAt(0, 0).fg, _blue);
    });

    test(
      'braille is a dot in the colour of its dots with their mean alpha',
      () {
        final b = BlockImage.fromPixels(
          _argb([
            [0xFFFFFFFF, 0x80FFFFFF],
            [0, 0],
            [0, 0],
            [0, 0],
          ]),
          mode: BlockMode.braille,
        );
        expect(b.cellAt(0, 0).fg, _white);
        expect(b.cellAt(0, 0).fgAlpha, 0xC0);
        expect(b.cellAt(0, 0).bg, isNull);
      },
    );

    test('toAnsi writes no colour that is mostly clear', () {
      final b = BlockImage.fromPixels(
        _argb([
          [0xFFFF0000],
          [0x10FF0000],
        ]),
      );
      expect(b.toAnsi(), ['\x1b[38;2;255;0;0m▀\x1b[0m']);
    });
  });

  group('conversions do not share anything', () {
    test('two images converting at once in two isolates equal their own, '
        'made one at a time', () async {
      const jobs = [
        (seed: 1, mode: BlockMode.octant, color: ColorMode.trueColor),
        (seed: 2, mode: BlockMode.sextant, color: ColorMode.ansi256),
        (seed: 3, mode: BlockMode.quadrant, color: ColorMode.ansi16),
        (seed: 4, mode: BlockMode.octant, color: ColorMode.trueColor),
      ];
      final alone = [for (final j in jobs) _convert(j)];
      final together = await Future.wait([
        for (final j in jobs) Isolate.run(() => _convert(j)),
      ]);
      expect(together, alone);
    });

    test('one after another, a mode left no sums for the next', () {
      // the same image of octants twice with a sextant one between
      final first = _convert((
        seed: 9,
        mode: BlockMode.octant,
        color: ColorMode.trueColor,
      ));
      _convert((seed: 8, mode: BlockMode.sextant, color: ColorMode.trueColor));
      expect(
        _convert((
          seed: 9,
          mode: BlockMode.octant,
          color: ColorMode.trueColor,
        )),
        first,
      );
    });
  });

  group('degraded colour modes', () {
    test("ansi256: colours are the palette's, the gradient as it dithers", () {
      final b = BlockImage.fromPixels(
        _gradient(),
        colorMode: ColorMode.ansi256,
      );
      expect(_colours(b).every(_in256), isTrue, reason: '${_colours(b)}');
      expect(_arrays(b), _golden256);
    });

    test('ansi16: colours are the 16, the gradient as it dithers', () {
      final b = BlockImage.fromPixels(_gradient(), colorMode: ColorMode.ansi16);
      expect(
        _xterm16.containsAll(_colours(b)),
        isTrue,
        reason: '${_colours(b)}',
      );
      expect(_arrays(b), _golden16);
    });

    test("ansi16 draws in the terminal's own palette where it says", () {
      const own = [
        0x111111, 0x222222, 0x333333, 0x444444, 0x555555, 0x666666, 0x777777,
        0x888888, 0x999999, 0xaaaaaa, 0xbbbbbb, 0xcccccc, 0xdddddd, 0xeeeeee,
        0xf0f0f0, 0xffffff, //
      ];
      final b = BlockImage.fromPixels(
        _gradient(),
        colorMode: ColorMode.ansi16,
        palette: own,
      );
      expect(own.toSet().containsAll(_colours(b)), isTrue);
    });

    test('a flat colour between two of the palette is both, side by side, '
        'not the one it is nearest', () {
      // 0x40 gray: the palette's black and its 0x7f gray, half and half
      final flat = _argb([
        for (var y = 0; y < 8; y++) [for (var x = 0; x < 8; x++) 0xFF404040],
      ]);
      final b = BlockImage.fromPixels(flat, colorMode: ColorMode.ansi16);
      final colours = _colours(b);
      expect(colours, containsAll([0x000000, 0x7f7f7f]));
      var dark = 0;
      var light = 0;
      for (var i = 0; i < b.glyphs.length; i++) {
        for (final c in [b.fgRgba[i], b.bgRgba[i]]) {
          if (c & 0xFFFFFF == 0) {
            dark++;
          } else if (c & 0xFFFFFF == 0x7f7f7f) {
            light++;
          }
        }
      }
      expect((dark - light).abs(), lessThan(dark + light ~/ 4));
    });

    test('the dither is the same for the same pixels, wherever they are '
        'in the image, a cell of four pixels each way apart', () {
      final b = BlockImage.fromPixels(
        _noise(32, 16, 5),
        mode: BlockMode.sextant,
        colorMode: ColorMode.ansi256,
      );
      expect(
        _arrays(b),
        _arrays(
          BlockImage.fromPixels(
            _noise(32, 16, 5),
            mode: BlockMode.sextant,
            colorMode: ColorMode.ansi256,
          ),
        ),
      );
    });

    test('none: the block modes are braille, the shapes of the picture', () {
      for (final mode in [
        BlockMode.half,
        BlockMode.quadrant,
        BlockMode.sextant,
        BlockMode.octant,
        BlockMode.braille,
      ]) {
        final b = BlockImage.fromPixels(
          _gradient(),
          mode: mode,
          colorMode: ColorMode.none,
        );
        expect(b.mode, BlockMode.braille, reason: mode.name);
        expect((b.columns, b.rows), (4, 2), reason: mode.name);
      }
      expect(
        BlockImage.fromPixels(
          _gradient(),
          mode: BlockMode.ascii,
          colorMode: ColorMode.none,
        ).mode,
        BlockMode.ascii,
      );
    });

    test('true colour leaves the mode and the colours as they are', () {
      final b = BlockImage.fromPixels(_gradient(), mode: BlockMode.quadrant);
      expect(b.mode, BlockMode.quadrant);
      expect(_colours(b).every(_in256), isFalse);
    });
  });
}

/// The gradient as the two modes dither it, row by row.
final _golden256 = <List<int>>[
  [8, 4],
  [
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
  ],
  [
    0xff00005f,
    0xff000087,
    0xff5f005f,
    0xff5f0087,
    0xff87005f,
    0xffaf0087,
    0xffd7005f,
    0xffff0087,
    0xff005f87,
    0xff005f87,
    0xff4e4e4e,
    0xff5f5f87,
    0xff875f87,
    0xffaf5f87,
    0xffd75f5f,
    0xffff5f87,
    0xff00875f,
    0xff008787,
    0xff5f875f,
    0xff5f8787,
    0xff767676,
    0xffaf8787,
    0xffd7875f,
    0xffff8787,
    0xff00d787,
    0xff00d787,
    0xff5fd75f,
    0xff5fd787,
    0xff87d787,
    0xffafd787,
    0xffd7d75f,
    0xffffd787,
  ],
  [
    0xff000087,
    0xff000087,
    0xff5f5f87,
    0xff5f0087,
    0xff870087,
    0xffaf0087,
    0xffd75f87,
    0xffff0087,
    0xff008787,
    0xff005f87,
    0xff5f8787,
    0xff5f5f87,
    0xffaf8787,
    0xffaf5f87,
    0xffd78787,
    0xffff5f87,
    0xff00af87,
    0xff00af87,
    0xff5fd787,
    0xff5faf87,
    0xff87af87,
    0xffafaf87,
    0xffd7d787,
    0xffffaf87,
    0xff00ff87,
    0xff00ff87,
    0xff5fff87,
    0xff5fff87,
    0xffafff87,
    0xffafff87,
    0xffd7ff87,
    0xffffff87,
  ],
];
final _golden16 = <List<int>>[
  [8, 4],
  [
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
    0x2580,
  ],
  [
    0xff000000,
    0xff0000ee,
    0xff000000,
    0xffcd00cd,
    0xff000000,
    0xffcd00cd,
    0xffcd0000,
    0xffcd00cd,
    0xff000000,
    0xff7f7f7f,
    0xff000000,
    0xff7f7f7f,
    0xff7f7f7f,
    0xff7f7f7f,
    0xffcd0000,
    0xffcd00cd,
    0xff000000,
    0xff7f7f7f,
    0xff7f7f7f,
    0xff7f7f7f,
    0xff7f7f7f,
    0xff7f7f7f,
    0xff7f7f7f,
    0xffe5e5e5,
    0xff00cd00,
    0xff00cdcd,
    0xff00cd00,
    0xff7f7f7f,
    0xff7f7f7f,
    0xffe5e5e5,
    0xff7f7f7f,
    0xffe5e5e5,
  ],
  [
    0xff0000ee,
    0xff000000,
    0xff7f7f7f,
    0xff7f7f7f,
    0xff7f7f7f,
    0xffcd00cd,
    0xffcd00cd,
    0xffcd00cd,
    0xff00cdcd,
    0xff7f7f7f,
    0xff7f7f7f,
    0xff7f7f7f,
    0xff7f7f7f,
    0xff7f7f7f,
    0xffe5e5e5,
    0xff7f7f7f,
    0xff00cdcd,
    0xff00cdcd,
    0xff7f7f7f,
    0xff7f7f7f,
    0xff7f7f7f,
    0xff7f7f7f,
    0xffe5e5e5,
    0xff7f7f7f,
    0xff00cdcd,
    0xff00cdcd,
    0xff00cdcd,
    0xff7f7f7f,
    0xffe5e5e5,
    0xffe5e5e5,
    0xffe5e5e5,
    0xffffff00,
  ],
];
