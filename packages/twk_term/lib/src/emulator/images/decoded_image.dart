import 'dart:typed_data';

import '../events.dart' show ImageCommand;

/// A decoded image the host can draw: its size in pixels, and whatever
/// the host's decoder made it into.
///
/// The decoders here make an [RgbaImage]; a browser adapter makes one over
/// an `ImageBitmap`, which the renderer uploads without the pixels passing
/// through Dart.
abstract interface class DecodedGraphic {
  /// How many pixels each row has.
  int get width;

  /// How many rows of pixels it has.
  int get height;

  /// Frees what the host holds for it (a bitmap's memory); the image is not
  /// drawn after. Calling it twice is harmless.
  void dispose();
}

/// A [DecodedGraphic] in Dart memory: 8-bit red, green, blue and alpha for each
/// pixel, row by row from the top left, alpha not premultiplied.
final class RgbaImage implements DecodedGraphic {
  /// An image over [rgba], 4 bytes for each pixel, not copied.
  RgbaImage(this.width, this.height, this.rgba)
    : assert(width > 0 && height > 0, 'an image has pixels'),
      assert(rgba.length == width * height * 4, 'RGBA for every pixel');

  @override
  final int width;

  @override
  final int height;

  /// The bytes of the pixels, `(y * width + x) * 4` the first of (x, y).
  final Uint8List rgba;

  /// The pixel at ([x], [y]) as `0xAARRGGBB`.
  int pixel(int x, int y) {
    final i = (y * width + x) * 4;
    return rgba[i + 3] << 24 | rgba[i] << 16 | rgba[i + 1] << 8 | rgba[i + 2];
  }

  @override
  void dispose() {}

  @override
  String toString() => 'RgbaImage($width x $height)';
}

/// What turns an [ImageCommand] into pixels, asynchronously: the placement of
/// an image exists at once and is drawn when this answers.
abstract interface class ImageDecoder {
  /// The image [command] carries, or `null` where it carries none this
  /// decoder can make: a format it does not know, a malformed or too large
  /// one, a kitty chunk (`m=1`) or a kitty image in shared memory. It never
  /// throws for a bad image.
  Future<DecodedGraphic?> decode(ImageCommand command);
}
