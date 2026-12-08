import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart' show KittyFormat;
import 'package:twk_rich/image.dart';
import 'package:twk_rich/src/image/zlib.dart';

import 'fixtures.dart';
import 'gif_builder.dart';

void main() {
  test('kittyPixelsImage: the pixels deflated where zlib compresses, a PNG '
      'where it stores', () {
    final b = decodeImage(fixture('rgb8.png'));
    final e = kittyPixelsImage(b);
    expect((e.pixelWidth, e.pixelHeight), (b.width, b.height));
    if (zlibCompresses) {
      expect(e.kittyFormat, KittyFormat.rgbaZlib);
      expect(zlibInflate(e.data), b.pixels);
    } else {
      expect(e.kittyFormat, KittyFormat.png);
      expect(decodeImage(e.data).pixels, b.pixels);
    }
  });

  test('ImageFormat tells PNG and JPEG by their first bytes', () {
    expect(ImageFormat.of(fixture('rgb8.png')), ImageFormat.png);
    expect(ImageFormat.of(fixture('jpeg420.jpg')), ImageFormat.jpeg);
    expect(ImageFormat.of(Uint8List.fromList([0x47, 0x49, 0x46])), isNull);
  });

  test('decodeImage decodes either', () {
    expect(decodeImage(fixture('rgb8.png')).pixels, fixture('rgb8.rgba'));
    expect(decodeImage(fixture('jpeg444.jpg')).pixels, fixture('jpeg444.rgba'));
    expect(
      () => decodeImage(Uint8List.fromList([1, 2, 3, 4])),
      throwsFormatException,
    );
  });

  test('imageSize reads the size from the header', () {
    expect(imageSize(fixture('rgb8_adam7_2x3.png')), (width: 2, height: 3));
    for (final name in ['jpeg420', 'jpeg_progressive444', 'jpeg_q1']) {
      expect(imageSize(fixture('$name.jpg')), (width: 37, height: 23));
    }
    expect(
      () => imageSize(Uint8List.sublistView(fixture('jpeg420.jpg'), 0, 30)),
      throwsFormatException,
    );
  });

  test('imageSize, kittyImage and iterm2Image refuse a size of 0', () {
    final png = Uint8List.fromList(fixture('rgb8_adam7_2x3.png'));
    final jpeg = Uint8List.fromList(fixture('jpeg420.jpg'));
    var sof = 2;
    while (!(jpeg[sof] == 0xFF && jpeg[sof + 1] == 0xC0)) {
      sof += 2 + (jpeg[sof + 2] << 8 | jpeg[sof + 3]);
    }
    final zero = <Uint8List>[
      Uint8List.fromList(png)..setRange(16, 20, [0, 0, 0, 0]),
      Uint8List.fromList(png)..setRange(20, 24, [0, 0, 0, 0]),
      Uint8List.fromList(jpeg)..setRange(sof + 5, sof + 7, [0, 0]),
      Uint8List.fromList(jpeg)..setRange(sof + 7, sof + 9, [0, 0]),
      Uint8List.fromList([
        ...'GIF89a'.codeUnits, 0, 0, 3, 0, 0, 0, 0, //
      ]),
    ];
    for (final bytes in zero) {
      expect(() => imageSize(bytes), throwsFormatException);
      expect(() => kittyImage(bytes), throwsFormatException);
      expect(() => iterm2Image(bytes), throwsFormatException);
    }
  });

  test('imageSize skips stray bytes, fill bytes and markers without a '
      'length before a JPEG frame', () {
    final jpeg = Uint8List.fromList([
      0xFF, 0xD8, // SOI
      0xFF, 0xE0, 0x00, 0x04, 0x00, 0x00, // APP0 with 2 bytes
      0x00, 0x12, // stray bytes
      0xFF, 0xFF, // fill
      0xFF, 0xD0, // RST0
      0xFF, 0x01, // TEM
      0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x17, 0x00, 0x25, 0x01, // SOF0
      0x01, 0x11, 0x00,
    ]);
    expect(imageSize(jpeg), (width: 37, height: 23));
  });

  test('an encoded image and a bitmap say their size', () {
    final image = pngImage(Bitmap(3, 2));
    expect('$image', 'EncodedImage(3 × 2, ${image.data.length} bytes)');
    expect('${Bitmap(3, 2)}', 'Bitmap(3 × 2)');
  });

  group('kittyImage', () {
    test('takes a PNG file as it is', () {
      final png = fixture('rgba8.png');
      final image = kittyImage(png);
      expect(image.data, same(png));
      expect((image.pixelWidth, image.pixelHeight), (13, 11));
    });

    test('encodes a JPEG file as PNG', () {
      final image = kittyImage(fixture('jpeg420.jpg'));
      expect(ImageFormat.of(image.data), ImageFormat.png);
      expect((image.pixelWidth, image.pixelHeight), (37, 23));
      expect(decodePng(image.data).pixels, fixture('jpeg420.rgba'));
    });
  });

  test('iterm2Image takes a PNG or JPEG file as it is', () {
    final jpeg = fixture('jpeg422.jpg');
    final image = iterm2Image(jpeg);
    expect(image.data, same(jpeg));
    expect((image.pixelWidth, image.pixelHeight), (37, 23));
  });

  test('iterm2Image takes a GIF as it is, for iTerm2 to play; kittyImage '
      'makes a PNG of its first frame', () {
    final gif = gifBytes(
      2,
      1,
      const [255, 0, 0, 0, 0, 255],
      [
        GifImage(2, 1, [0, 0], delayCs: 10),
        GifImage(2, 1, [1, 1], delayCs: 10),
      ],
      loop: 0,
    );
    final iterm = iterm2Image(gif);
    expect(iterm.data, same(gif));
    expect((iterm.pixelWidth, iterm.pixelHeight), (2, 1));
    final kitty = kittyImage(gif);
    expect(ImageFormat.of(kitty.data), ImageFormat.png);
    expect((kitty.pixelWidth, kitty.pixelHeight), (2, 1));
    expect(decodePng(kitty.data).pixel(0, 0), 0xFFFF0000);
  });

  test('pngImage encodes a bitmap', () {
    final bitmap = Bitmap(3, 2)..setPixel(2, 1, 0xFF123456);
    final image = pngImage(bitmap);
    expect((image.pixelWidth, image.pixelHeight), (3, 2));
    expect(decodePng(image.data).pixel(2, 1), 0xFF123456);
  });
}
