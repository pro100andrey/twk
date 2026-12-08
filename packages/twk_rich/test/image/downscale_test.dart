// What Image sends kitty and iTerm2 of a picture larger than its box: no
// more pixels than the box shows (its cells at the terminal's cell size),
// a larger box sent again from the source at that size, a box shown before
// not encoded again, and a picture no larger than the box sent as it is.
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/image.dart';
import 'package:twk_test/twk_test.dart';

import 'gif_builder.dart';
import 'widget_test.dart' show iterm2Files, kittyTransmissions, topLeft;

/// [width] × [height] pixels of a gradient with noise, which a PNG does not
/// make small.
Bitmap photo(int width, int height) {
  final b = Bitmap(width, height);
  var seed = 12345;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF;
      final n = (seed >> 16) & 0x3F;
      b.setPixel(
        x,
        y,
        0xFF000000 |
            (((x * 255 ~/ width) ^ n) & 0xFF) << 16 |
            (((y * 255 ~/ height) ^ n) & 0xFF) << 8 |
            (n * 4),
      );
    }
  }
  return b;
}

/// The size in pixels of what kitty was sent in a transmission.
(int, int) kittySize(Map<String, String> keys, Uint8List data) {
  if (keys['f'] == '32') {
    return (int.parse(keys['s']!), int.parse(keys['v']!));
  }
  final b = decodePng(data);
  return (b.width, b.height);
}

(int, int) itermSize(Uint8List file) {
  final b = decodePng(file);
  return (b.width, b.height);
}

void main() {
  // the tester's cell is 10 × 20 pixels
  final source = photo(800, 600);
  final png = encodePng(source);

  Widget app(Image image) => topLeft(image);

  group('kitty', () {
    testTwk('a picture larger than the box is sent at the box, no larger', (
      t,
    ) async {
      await t.pumpWidget(
        app(Image.bitmap(source, width: 20, height: 10)),
        graphics: GraphicsProtocol.kitty,
        size: (200, 60),
      );
      final (keys, data) = kittyTransmissions(t).single;
      final (w, h) = kittySize(keys, data);
      expect(w, lessThanOrEqualTo(20 * 10));
      expect(h, lessThanOrEqualTo(10 * 20));
      expect((w, h), (200, 160), reason: '800 × 600 contained in 200 × 200');
      expect(data.length, lessThan(800 * 600 * 4 ~/ 8));
    });

    testTwk('a PNG file is no longer sent whole into a small box', (t) async {
      await t.pumpWidget(
        app(Image.memory(png, width: 20, height: 10)),
        graphics: GraphicsProtocol.kitty,
        size: (200, 60),
      );
      final (keys, data) = kittyTransmissions(t).single;
      expect(kittySize(keys, data), (200, 160));
      expect(data.length, lessThan(png.length ~/ 4));
    });

    testTwk('a larger box sends more pixels from the source, a smaller one '
        'fewer', (t) async {
      var last = 0;
      for (final columns in [10, 20, 40, 80]) {
        await t.pumpWidget(
          app(Image.bitmap(source, width: columns, height: 30)),
          graphics: GraphicsProtocol.kitty,
          size: (200, 60),
        );
        final (keys, data) = kittyTransmissions(t).last;
        final (w, h) = kittySize(keys, data);
        expect(w, lessThanOrEqualTo(columns * 10));
        expect(w * h, greaterThan(last), reason: '$columns columns');
        last = w * h;
      }
      // 80 columns: 800 pixels, the source's own width: not scaled up
      expect(
        kittySize(kittyTransmissions(t).last.$1, kittyTransmissions(t).last.$2),
        (800, 600),
      );
    });

    testTwk('a box larger than the picture sends it as it is, once, for any '
        'box', (t) async {
      for (final columns in [100, 120]) {
        await t.pumpWidget(
          app(Image.memory(png, width: columns, height: 40)),
          graphics: GraphicsProtocol.kitty,
          size: (200, 60),
        );
      }
      final all = kittyTransmissions(t);
      expect(all, hasLength(1));
      expect(all.single.$2, png);
    });

    testTwk('a box shown before is not encoded again', (t) async {
      int encodes() =>
          t.renderObject<RenderImage>(find.byType(Image)).encodesMade;
      Widget at(int columns) =>
          app(Image.bitmap(source, width: columns, height: 10));
      await t.pumpWidget(at(20), graphics: GraphicsProtocol.kitty);
      expect(encodes(), 1);
      await t.pumpWidget(at(30));
      expect(encodes(), 2);
      final sent = kittyTransmissions(t).length;
      await t.pumpWidget(at(20));
      await t.pumpWidget(at(30));
      await t.pumpWidget(at(20));
      expect(encodes(), 2, reason: 'both boxes were made already');
      expect(kittyTransmissions(t), hasLength(sent));
    });

    testTwk('an animation follows the box: frames at its pixels', (t) async {
      final bytes = gifBytes(
        400,
        300,
        const [255, 0, 0, 0, 0, 255],
        [
          GifImage(400, 300, List.filled(400 * 300, 0), delayCs: 10),
          GifImage(400, 300, List.filled(400 * 300, 1), delayCs: 10),
        ],
        loop: 0,
      );
      await t.pumpWidget(
        app(Image.memory(bytes, width: 10, height: 10)),
        graphics: GraphicsProtocol.kitty,
        size: (200, 60),
        duration: Duration.zero,
      );
      await t.pump(const Duration(milliseconds: 100));
      final small = [
        for (final (k, d) in kittyTransmissions(t)) kittySize(k, d),
      ];
      expect(small, isNotEmpty);
      for (final (w, h) in small) {
        expect(w <= 100 && h <= 200, isTrue, reason: '$w × $h');
      }
      await t.pumpWidget(app(Image.memory(bytes, width: 30, height: 20)));
      await t.pump(const Duration(milliseconds: 100));
      final (w, _) = kittySize(
        kittyTransmissions(t).last.$1,
        kittyTransmissions(t).last.$2,
      );
      expect(w, greaterThan(100));
      expect(w, lessThanOrEqualTo(300));
    });
  });

  group('iTerm2', () {
    testTwk('a PNG file larger than the box is sent at the box', (t) async {
      await t.pumpWidget(
        app(Image.memory(png, width: 20, height: 10)),
        graphics: GraphicsProtocol.iterm2,
        size: (200, 60),
      );
      final file = iterm2Files(t).single;
      expect(itermSize(file), (200, 160));
      expect(file.length, lessThan(png.length ~/ 4));
    });

    testTwk('a larger box sends more pixels; one shown before is not '
        'encoded again', (t) async {
      int encodes() =>
          t.renderObject<RenderImage>(find.byType(Image)).encodesMade;
      Widget at(int columns) =>
          app(Image.memory(png, width: columns, height: 30));
      await t.pumpWidget(at(20), graphics: GraphicsProtocol.iterm2);
      final (a, _) = itermSize(iterm2Files(t).last);
      await t.pumpWidget(at(40));
      final (b, _) = itermSize(iterm2Files(t).last);
      expect((a, b), (200, 400));
      expect(encodes(), 2);
      await t.pumpWidget(at(20));
      expect(encodes(), 2);
    });

    testTwk('a picture no larger than the box goes as the file it is', (
      t,
    ) async {
      await t.pumpWidget(
        app(Image.memory(png, width: 100, height: 40)),
        graphics: GraphicsProtocol.iterm2,
        size: (200, 60),
      );
      expect(iterm2Files(t).single, png);
    });
  });
}
