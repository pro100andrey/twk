// The browser's decoders: PNG, JPEG, GIF and zlib through the page's own
// codecs.
//
//   CHROME_EXECUTABLE=google-chrome-stable \
//       dart test -p chrome --compiler dart2wasm \
//       test/browser/images/image_decoder_test.dart
@TestOn('browser')
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_term/emulator.dart';
import 'package:twk_web/src/terminal/web/image_decoder.dart';

import 'fixtures.dart';

Uint8List _bytes(List<int> l) => Uint8List.fromList(l);

ImageCommand _kitty(String controls, List<int> data) => ImageCommand(
  protocol: ImageProtocol.kitty,
  payload: _bytes(latin1.encode('$controls;${base64.encode(data)}')),
  row: 0,
  column: 0,
);

void main() {
  final decoder = browserImageDecoder();

  test("PNG, GIF and JPEG: a bitmap of the file's size", () async {
    for (final (file, w, h) in [
      (png2x1, 2, 1),
      (gif3x2, 3, 2),
      (jpeg5x4, 5, 4),
    ]) {
      final got = await decodeImageFile(_bytes(file));
      expect(got, isA<BitmapGraphic>(), reason: 'a $w x $h file');
      expect((got!.width, got.height), (w, h));
      got
        ..dispose()
        ..dispose();
    }
  });

  test('kitty f=100 and iTerm2 files go through the browser', () async {
    final k = await decoder.decode(_kitty('a=T,f=100', png2x1));
    expect((k!.width, k.height), (2, 1));
    final i = await decoder.decode(
      ImageCommand(
        protocol: ImageProtocol.iterm2,
        payload: _bytes(
          latin1.encode('1337;File=inline=1:${base64.encode(gif3x2)}'),
        ),
        row: 0,
        column: 0,
      ),
    );
    expect(i, isA<BitmapGraphic>());
  });

  test('what is no image is null, not an exception', () async {
    expect(await decodeImageFile(_bytes([1, 2, 3, 4])), isNull);
    expect(await decodeImageFile(_bytes([])), isNull);
  });

  test('an image past maxPixels is closed and refused', () async {
    expect(await decodeImageFile(_bytes(png2x1), maxPixels: 1), isNull);
  });

  test(
    'zlib: RGBA pixels, RGB pixels and a length that does not fit',
    () async {
      final rgba = _bytes([for (var i = 0; i < 4 * 6 * 3; i++) i * 5 & 0xFF]);
      // deflate from the browser's own side would need a CompressionStream;
      // a stored-block zlib stream of the bytes, by hand
      final z = _stored(rgba);
      final got = await decoder.decode(_kitty('f=32,s=6,v=3,o=z', z));
      expect((got! as RgbaImage).rgba, rgba);
      expect(await inflateZlib(z, rgba.length), rgba);
      expect(await inflateZlib(z, rgba.length - 1), isNull);
      expect(await inflateZlib(z, rgba.length + 1), isNull);
      expect(await inflateZlib(_bytes([1, 2, 3]), 3), isNull);
      final rgb = _bytes(rgba.sublist(0, 6 * 3 * 3));
      final got24 = await decoder.decode(
        _kitty('f=24,s=6,v=3,o=z', _stored(rgb)),
      );
      expect(
        (got24! as RgbaImage).pixel(0, 0),
        0xFF000000 | rgb[0] << 16 | rgb[1] << 8 | rgb[2],
      );
    },
  );

  test(
    '4 MiB of zeros in a few KB is stopped at the length declared',
    () async {
      expect(await inflateZlib(_bytes(zeros4M), 16), isNull);
    },
  );

  test("sixel and raw kitty stay Dart's", () async {
    final got = await decoder.decode(
      ImageCommand(
        protocol: ImageProtocol.sixel,
        payload: _bytes(latin1.encode('"1;1;2;6#1;2;100;0;0~~')),
        params: const [0, 1, 0],
        row: 0,
        column: 0,
      ),
    );
    expect(got, isA<RgbaImage>());
  });
}

/// A zlib stream of [data] in stored (uncompressed) blocks.
Uint8List _stored(Uint8List data) {
  final out = BytesBuilder()..add([0x78, 0x01]);
  var at = 0;
  do {
    final n = data.length - at > 0xFFFF ? 0xFFFF : data.length - at;
    final last = at + n == data.length;
    out
      ..addByte(last ? 1 : 0)
      ..add([n & 0xFF, n >> 8, ~n & 0xFF, ~n >> 8 & 0xFF])
      ..add(data.sublist(at, at + n));
    at += n;
  } while (at < data.length);
  var a = 1;
  var b = 0;
  for (final v in data) {
    a = (a + v) % 65521;
    b = (b + a) % 65521;
  }
  out.add([b >> 8, b & 0xFF, a >> 8, a & 0xFF]);
  return out.takeBytes();
}
