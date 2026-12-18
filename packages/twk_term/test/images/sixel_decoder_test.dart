import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_rich/image.dart';
import 'package:twk_term/emulator.dart';

/// A colour of the sixel grid (a percent of 255, rounded as the decoder
/// rounds), which the encoder's percent and the decoder's byte give back.
int _grid(int percent) => (percent * 255 + 50) ~/ 100;

int _argb(int a, int r, int g, int b) => a << 24 | r << 16 | g << 8 | b;

/// What `encodeSixel` writes, as the payload of the DCS (after its `q`) and
/// its numbers, as the parser tells them.
({Uint8List payload, List<int> params}) _wire(Uint8List dcs) {
  var q = 0;
  while (dcs[q] != 0x71) {
    q++;
  }
  final params = [
    for (final p in ascii.decode(dcs.sublist(0, q)).split(';')) int.parse(p),
  ];
  return (payload: dcs.sublist(q + 1), params: params);
}

RgbaImage? _decode(Bitmap b, {int colors = 256, int? background}) {
  final w = _wire(
    encodeSixel(b, colors: colors, dither: false, background: background),
  );
  return decodeSixel(w.payload, params: w.params);
}

Bitmap _image(
  int w,
  int h,
  List<int> palette,
  int Function(int x, int y) pick,
) {
  final b = Bitmap(w, h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      b.setPixel(x, y, palette[pick(x, y) % palette.length]);
    }
  }
  return b;
}

List<int> _palette(int n) => [
  for (var i = 0; i < n; i++)
    _argb(255, _grid(i * 7 % 101), _grid(i * 13 % 101), _grid(i * 29 % 101)),
];

void _same(RgbaImage got, Bitmap want) {
  expect(got.width, want.width);
  expect(got.height, want.height);
  for (var y = 0; y < want.height; y++) {
    for (var x = 0; x < want.width; x++) {
      final w = want.pixel(x, y);
      if (w >> 24 == 0) {
        expect(got.pixel(x, y) >> 24, 0, reason: 'transparent at $x,$y');
      } else {
        expect(
          got.pixel(x, y),
          w,
          reason:
              'pixel $x,$y: ${got.pixel(x, y).toRadixString(16)} is not '
              '${w.toRadixString(16)}',
        );
      }
    }
  }
}

RgbaImage? _text(String s, {List<int> params = const [0, 1, 0]}) =>
    decodeSixel(Uint8List.fromList(latin1.encode(s)), params: params);

void main() {
  group("round trips of twk_rich's encoder", () {
    for (final colors in [1, 2, 3, 16, 64, 200]) {
      for (final (w, h) in [(1, 1), (7, 13), (5, 6), (31, 12), (64, 37)]) {
        test('$w x $h in $colors colours', () {
          final b = _image(
            w,
            h,
            _palette(colors),
            (x, y) => x * 3 + y * 5 + x * y,
          );
          _same(_decode(b)!, b);
        });
      }
    }

    test('runs of every length: repeat counts of 1 to 300', () {
      for (final run in [1, 2, 3, 4, 5, 9, 10, 99, 100, 255, 300]) {
        final b = _image(
          run * 2 + 1,
          6,
          _palette(3),
          (x, y) => x < run ? 0 : 1,
        );
        _same(_decode(b)!, b);
      }
    });

    test('a 256-colour image', () {
      final b = _image(90, 23, _palette(256), (x, y) => (x * 17 + y * 31) ~/ 2);
      final got = _decode(b)!;
      expect(got.width, 90);
      for (var y = 0; y < b.height; y++) {
        for (var x = 0; x < b.width; x++) {
          final want = b.pixel(x, y);
          final have = got.pixel(x, y);
          for (final shift in [0, 8, 16]) {
            expect(
              ((have >> shift & 0xFF) - (want >> shift & 0xFF)).abs(),
              lessThanOrEqualTo(2),
            );
          }
        }
      }
    });

    test('transparent pixels are not drawn', () {
      final p = [..._palette(4), 0];
      final b = _image(40, 19, p, (x, y) => (x ~/ 3 + y) % 5);
      _same(_decode(b)!, b);
    });

    test('a half-transparent pixel is drawn or not by its alpha', () {
      final b = Bitmap(2, 6)
        ..setPixel(0, 0, _argb(127, 255, 255, 255))
        ..setPixel(1, 0, _argb(129, 255, 255, 255));
      final got = _decode(b)!;
      expect(got.pixel(0, 0) >> 24, 0);
      expect(got.pixel(1, 0), 0xFFFFFFFF);
    });

    test("a background fills the encoder's transparent pixels", () {
      final b = _image(9, 8, [0, _argb(255, 255, 0, 0)], (x, y) => x % 2);
      final got = _decode(b, background: 0x0000FF)!;
      expect(got.pixel(0, 0), 0xFF0000FF);
      expect(got.pixel(1, 0), 0xFFFF0000);
    });

    test("a height that is no band: the declared size, not the band's", () {
      final b = _image(3, 7, _palette(2), (x, y) => x + y);
      expect(_decode(b)!.height, 7);
    });
  });

  group('the sixel text', () {
    test('a size of the data alone, without raster attributes', () {
      final got = _text('#1;2;100;0;0~~~-~~')!;
      expect((got.width, got.height), (3, 12));
      expect(got.pixel(2, 5), 0xFFFF0000);
      expect(got.pixel(1, 6), 0xFFFF0000);
      expect(got.pixel(2, 6) >> 24, 0);
    });

    test('raster attributes size the image past what is drawn', () {
      final got = _text('"1;1;10;4#0;2;0;0;100~')!;
      expect((got.width, got.height), (10, 4));
      expect(got.pixel(0, 3), 0xFF0000FF);
      expect(got.pixel(5, 3) >> 24, 0);
    });

    test('a graphic outside the raster attributes grows the image', () {
      final got = _text('"1;1;2;4~~~~-~')!;
      expect((got.width, got.height), (4, 12));
    });

    test('P2 0 or 2 fills with the background, none given: transparent', () {
      final data = Uint8List.fromList(latin1.encode('"1;1;2;6#1;2;100;0;0@'));
      expect(decodeSixel(data, params: [0, 0, 0])!.pixel(1, 5) >> 24, 0);
      final filled = decodeSixel(data, params: [0, 2, 0], background: 0x102030);
      expect(filled!.pixel(1, 5), 0xFF102030);
      final kept = decodeSixel(data, params: [0, 1, 0], background: 0x102030);
      expect(kept!.pixel(1, 5) >> 24, 0);
    });

    test('! repeats, and a repeat with no sixel after it draws nothing', () {
      expect(_text('!5~')!.width, 5);
      expect(_text('!5~!3#1;2;0;100;0~')!.width, 6);
      expect(_text('!5#0~')!.width, 1);
    });

    test(r'$ returns to the band start and overdraws with another colour', () {
      final got = _text(r'#1;2;100;0;0~~~$#2;2;0;100;0@@')!;
      expect(got.pixel(0, 0), 0xFF00FF00);
      expect(got.pixel(0, 1), 0xFFFF0000);
      expect(got.pixel(2, 0), 0xFFFF0000);
    });

    test('HLS colours: blue is hue 0, red 120, green 240', () {
      expect(_text('#1;1;0;50;100~')!.pixel(0, 0), 0xFF0000FF);
      expect(_text('#1;1;120;50;100~')!.pixel(0, 0), 0xFFFF0000);
      expect(_text('#1;1;240;50;100~')!.pixel(0, 0), 0xFF00FF00);
      expect(_text('#1;1;0;50;0~')!.pixel(0, 0), 0xFF808080);
    });

    test('the VT340 registers a string does not define', () {
      expect(_text('#2~')!.pixel(0, 0), 0xFFCC2121);
      expect(_text('#15~')!.pixel(0, 0), 0xFFCCCCCC);
      expect(_text('~')!.pixel(0, 0), 0xFF000000);
    });

    test('a number past 255 is taken modulo 256', () {
      expect(_text('#257;2;100;100;100#1~')!.pixel(0, 0), 0xFFFFFFFF);
    });

    test('nothing drawn and no size: null', () {
      expect(_text(''), isNull);
      expect(_text('#1;2;1;2;3'), isNull);
      expect(_text(r'$-$'), isNull);
    });

    test('maxPixels refuses a size the data only declares', () {
      final data = Uint8List.fromList(latin1.encode('"1;1;100000;100000~'));
      expect(decodeSixel(data), isNull);
    });

    test('a truncated or garbled string is decoded as far as it reads', () {
      expect(_text('"1;1;4;6#1;2;100')!.width, 4);
      expect(_text('\x00\x01~~\xff~')!.width, 3);
      expect(_text('#;;;;;;;;;~!!!~"""')!.width, 2);
    });
  });
}
