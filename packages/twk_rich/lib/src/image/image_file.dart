import 'dart:typed_data';

import 'animated.dart';
import 'bitmap.dart';
import 'exif.dart';
import 'gif.dart';
import 'gif_size.dart';
import 'jpeg.dart';
import 'png.dart';
import 'webp.dart';

// Examples can assume:
// import 'dart:io';

/// The formats of image files this package reads.
enum ImageFormat {
  /// PNG ([decodePng]).
  png,

  /// JPEG ([decodeJpeg]).
  jpeg,

  /// GIF ([decodeGif]); [decodeImage] reads its first frame.
  gif,

  /// WebP ([decodeWebp]); [decodeImage] reads its first frame.
  webp;

  /// The format of the file [bytes] by its first bytes; null for neither.
  static ImageFormat? of(List<int> bytes) => isPng(bytes)
      ? png
      : isJpeg(bytes)
      ? jpeg
      : isGif(bytes)
      ? gif
      : isWebp(bytes)
      ? webp
      : null;
}

/// Decodes a PNG, JPEG, GIF or WebP file, the format told by its first bytes
/// ([decodePng], [decodeJpeg], [decodeGif], [decodeWebp]): the first frame
/// of an animation ([decodeAnimation] reads them all).
///
/// Throws a [FormatException] for a file of none of the formats, or one
/// that does not decode.
///
/// ```dart
/// final image = decodeImage(File('photo.jpg').readAsBytesSync());
/// print('${image.width} × ${image.height}, opaque: ${image.isOpaque}');
/// ```
Bitmap decodeImage(Uint8List bytes) => switch (ImageFormat.of(bytes)) {
  ImageFormat.png => decodePng(bytes),
  ImageFormat.jpeg => decodeJpeg(bytes),
  ImageFormat.gif => decodeGif(bytes).bitmapAt(0),
  ImageFormat.webp => decodeWebp(bytes).bitmapAt(0),
  null => throw const FormatException('Not a PNG, JPEG, GIF or WebP file'),
};

/// The frames of the PNG, JPEG, GIF or WebP file [bytes]: those of an
/// animated GIF ([decodeGif]), APNG ([decodeApng]) or WebP ([decodeWebp]),
/// composed as they are reached and [windowBytes] of them kept at most, one
/// frame for any other image, with no delay.
///
/// Throws a [FormatException] for a file of none of the formats, or one
/// that does not decode.
///
/// ```dart
/// final image = decodeAnimation(File('spinner.gif').readAsBytesSync());
/// print(image.isAnimated ? 'plays ${image.duration}' : 'still');
/// ```
AnimatedImage decodeAnimation(
  Uint8List bytes, {
  int windowBytes = AnimatedImage.defaultWindowBytes,
}) => switch (ImageFormat.of(bytes)) {
  ImageFormat.png => decodeApng(bytes, windowBytes: windowBytes),
  ImageFormat.gif => decodeGif(bytes, windowBytes: windowBytes),
  ImageFormat.webp => decodeWebp(bytes, windowBytes: windowBytes),
  ImageFormat.jpeg => AnimatedImage([
    ImageFrame(decodeJpeg(bytes), Duration.zero),
  ]),
  null => throw const FormatException('Not a PNG, JPEG, GIF or WebP file'),
};

/// The size in pixels of the PNG, JPEG, GIF or WebP file [bytes], read from
/// its header (IHDR, the first frame's SOF, the logical screen, or the
/// WebP's canvas, turned as its EXIF orientation says) without
/// decoding it. A GIF whose logical screen is 0 × 0 (some old writers leave
/// it so, each frame having a size of its own) gives the size of its first
/// image.
///
/// Throws a [FormatException] for a file of none of the formats, one
/// whose header is cut short, or one whose header gives a width or height
/// of 0 (for a JPEG, a height of 0 means that a DNL marker gives it, which
/// is not supported; for a GIF, a screen of 0 and a first image of 0 or
/// none).
({int width, int height}) imageSize(Uint8List bytes) {
  final size = _headerSize(bytes);
  if (size.width == 0 || size.height == 0) {
    throw FormatException(
      'Image of ${size.width} × ${size.height} pixels (a JPEG height of 0 '
      'is given by a DNL marker, which is not supported)',
    );
  }
  return size;
}

({int width, int height}) _headerSize(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  switch (ImageFormat.of(bytes)) {
    case ImageFormat.png:
      if (bytes.length < 24 || data.getUint32(12) != 0x49484452) {
        throw const FormatException('PNG file does not start with IHDR');
      }
      return (width: data.getUint32(16), height: data.getUint32(20));
    case ImageFormat.jpeg:
      var pos = 2;
      var orientation = 1;
      while (pos + 4 <= bytes.length) {
        if (bytes[pos] != 0xFF) {
          pos++;
          continue;
        }
        final marker = bytes[pos + 1];
        if (marker == 0xFF) {
          pos++;
          continue;
        }
        if (marker == 0x01 || marker >= 0xD0 && marker <= 0xD8) {
          pos += 2;
          continue;
        }
        final len = data.getUint16(pos + 2);
        if (len < 2) {
          break;
        }
        if (marker == 0xE1 &&
            orientation == 1 &&
            pos + 2 + len <= bytes.length) {
          orientation =
              parseExifOrientation(bytes, pos + 4, pos + 2 + len) ?? 1;
        }
        final isFrame =
            marker >= 0xC0 &&
            marker <= 0xCF &&
            marker != 0xC4 &&
            marker != 0xC8 &&
            marker != 0xCC;
        if (isFrame) {
          if (pos + 9 > bytes.length) {
            break;
          }
          final w = data.getUint16(pos + 7);
          final h = data.getUint16(pos + 5);
          return orientation >= 5
              ? (width: h, height: w)
              : (width: w, height: h);
        }
        pos += 2 + len;
      }
      throw const FormatException('JPEG file without a frame');
    case ImageFormat.gif:
      if (bytes.length < 10) {
        throw const FormatException('GIF header cut short');
      }
      final screen = (
        width: data.getUint16(6, Endian.little),
        height: data.getUint16(8, Endian.little),
      );
      if (screen.width != 0 && screen.height != 0) {
        return screen;
      }
      return gifFirstImageSize(bytes) ?? screen;
    case ImageFormat.webp:
      return webpSize(bytes);
    case null:
      throw const FormatException('Not a PNG, JPEG, GIF or WebP file');
  }
}
