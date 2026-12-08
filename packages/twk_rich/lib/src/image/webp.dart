import 'dart:typed_data';

import 'animated.dart';
import 'bitmap.dart';
import 'exif.dart';
import 'limits.dart';
import 'webp/vp8.dart';
import 'webp/vp8l.dart';

// Examples can assume:
// import 'dart:io';

/// Whether [bytes] start as a WebP file: `RIFF`, a size, `WEBP`.
bool isWebp(List<int> bytes) =>
    bytes.length >= 12 &&
    bytes[0] == 0x52 &&
    bytes[1] == 0x49 &&
    bytes[2] == 0x46 &&
    bytes[3] == 0x46 &&
    bytes[8] == 0x57 &&
    bytes[9] == 0x45 &&
    bytes[10] == 0x42 &&
    bytes[11] == 0x50;

/// Reads a WebP file: a still image as one frame, an animation as frames
/// composed on its canvas as each's blend and dispose bits say, the way
/// libwebp's animation decoder does (the background colour of the file is
/// not used, the canvas starts transparent), with the delays and plays
/// ([AnimatedImage.loops]) its `ANIM` and `ANMF` chunks give. A frame is
/// composed when [AnimatedImage.bitmapAt] reaches it, and only
/// [windowBytes] of the frames composed are kept.
///
/// The lossless images (`VP8L`, RFC 9649) and the lossy ones (`VP8 `, a
/// key frame of RFC 6386, with libwebp's bilinear upsampling of the chroma,
/// its `ALPH` chunk giving the alpha) are decoded, to the byte as libwebp's
/// `dwebp` does. A still image is turned as its
/// `EXIF` chunk's orientation (1 to 8) says; the frames of an animation
/// are not.
///
/// Throws a [FormatException] for a file that is not WebP, whose chunks or
/// pixels do not decode, which is cut short, or which asks for more than a
/// decoder makes ([maxImagePixels] pixels in a still image,
/// [maxAnimationPixels] in the canvas of an animation,
/// [maxAnimationFrames] frames, [maxWebpChunks] chunks). What it asks for
/// is checked before any memory is made for it.
///
/// ```dart
/// final image = decodeWebp(File('banner.webp').readAsBytesSync());
/// print('${image.width} × ${image.height}, ${image.frameCount} frames');
/// ```
AnimatedImage decodeWebp(
  Uint8List bytes, {
  int windowBytes = AnimatedImage.defaultWindowBytes,
}) {
  final file = _readFile(bytes);
  if (!file.animated) {
    final frame = file.frames.single;
    final pixels = _decodeFrame(bytes, frame);
    final still = Bitmap.fromRgba(
      frame.width,
      frame.height,
      _toRgba(pixels, frame.width * frame.height),
    );
    final orientation = file.orientation;
    return AnimatedImage([
      ImageFrame(
        orientation == 1 ? still : orientBitmap(still, orientation),
        Duration.zero,
      ),
    ]);
  }
  final composer = _WebpComposer(bytes, file);
  return AnimatedImage.composed(
    width: file.width,
    height: file.height,
    delays: [for (final f in file.frames) frameDelay(f.durationMs * 1000)],
    compose: composer.next,
    rewind: composer.rewind,
    loops: file.loops,
    windowBytes: windowBytes,
  )..bitmapAt(0);
}

/// The size in pixels of the WebP file [bytes] as it is shown, read from
/// its headers without decoding it: its canvas, turned as its `EXIF`
/// chunk's orientation says for a still image (as [decodeWebp] turns it).
///
/// Throws a [FormatException] for a file that is not WebP or whose chunks
/// do not make a WebP image.
({int width, int height}) webpSize(Uint8List bytes) {
  final file = _readFile(bytes);
  return !file.animated && file.orientation >= 5
      ? (width: file.height, height: file.width)
      : (width: file.width, height: file.height);
}

/// Whether the WebP file [bytes] is an animation of at least [count]
/// frames, told by its chunks without decoding any; false for a file whose
/// chunks do not make a WebP image (decoding it says why).
bool webpHasFrames(Uint8List bytes, int count) {
  try {
    final file = _readFile(bytes);
    return file.animated && file.frames.length >= count;
  } on FormatException {
    return false;
  }
}

/// The alpha plane of an `ALPH` chunk (`alph`, its header byte first) of an
/// image of [width] × [height]: a byte for each pixel, row by row, its
/// filtering undone, for the decoder of lossy images to put in the alpha of
/// its pixels.
///
/// Throws a [FormatException] for data that does not decode.
Uint8List decodeWebpAlpha(Uint8List alph, int width, int height) {
  if (width <= 0 || height <= 0 || width * height > maxImagePixels) {
    throw FormatException('WebP of $width × $height pixels');
  }
  return decodeAlph(alph, 0, alph.length, width, height);
}

// ---------------------------------------------------------------------------

final class _Frame {
  _Frame({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.durationMs,
    required this.blend,
    required this.disposeToBackground,
    required this.hasAlpha,
    required this.imageStart,
    required this.imageEnd,
    required this.lossless,
    required this.chunkEnd,
    required this.alphaStart,
    required this.alphaEnd,
  });

  final int x;
  final int y;
  final int width;
  final int height;
  final int durationMs;
  final bool blend;
  final bool disposeToBackground;
  final bool hasAlpha;
  final int imageStart;
  final int imageEnd;
  final bool lossless;

  /// The end of the image chunk (`imageEnd` is where the data it may read
  /// end), and the `ALPH` data of a lossy image, or -1.
  final int chunkEnd;
  final int alphaStart;
  final int alphaEnd;

  bool coversCanvas(_WebpFile file) =>
      width == file.width && height == file.height;
}

final class _WebpFile {
  _WebpFile({
    required this.width,
    required this.height,
    required this.animated,
    required this.loops,
    required this.frames,
    required this.orientation,
  });

  final int width;
  final int height;
  final bool animated;
  final int loops;
  final List<_Frame> frames;
  final int orientation;
}

int _u24(Uint8List b, int at) => b[at] | b[at + 1] << 8 | b[at + 2] << 16;

int _u32(Uint8List b, int at) =>
    b[at] | b[at + 1] << 8 | b[at + 2] << 16 | b[at + 3] << 24;

int _fourcc(String s) =>
    s.codeUnitAt(0) |
    s.codeUnitAt(1) << 8 |
    s.codeUnitAt(2) << 16 |
    s.codeUnitAt(3) << 24;

final int _vp8 = _fourcc('VP8 ');
final int _vp8l = _fourcc('VP8L');
final int _vp8x = _fourcc('VP8X');
final int _alph = _fourcc('ALPH');
final int _anim = _fourcc('ANIM');
final int _anmf = _fourcc('ANMF');
final int _exif = _fourcc('EXIF');

/// The chunks in `bytes[start]` ... `bytes[end - 1]`, as (fourcc, payload
/// start, payload end), at most [maxWebpChunks] of them; every one is
/// inside the range, its padding byte not needed.
Iterable<(int, int, int)> _chunks(Uint8List bytes, int start, int end) sync* {
  var pos = start;
  var count = 0;
  while (pos < end) {
    if (end - pos < 8) {
      throw const FormatException('WebP chunk cut short');
    }
    if (++count > maxWebpChunks) {
      throw const FormatException('WebP of too many chunks');
    }
    final size = _u32(bytes, pos + 4);
    final from = pos + 8;
    if (size > end - from) {
      throw const FormatException('WebP chunk cut short');
    }
    yield (_u32(bytes, pos), from, from + size);
    pos = from + size + (size & 1);
  }
}

_WebpFile _readFile(Uint8List bytes) {
  if (!isWebp(bytes)) {
    throw const FormatException('Not a WebP file');
  }
  final riffSize = _u32(bytes, 4);
  if (riffSize < 4 + 8) {
    throw const FormatException('WebP file of no chunks');
  }
  if (riffSize > bytes.length - 8) {
    throw const FormatException('WebP file cut short');
  }
  final end = 8 + riffSize;
  var canvasWidth = 0;
  var canvasHeight = 0;
  var animated = false;
  var extended = false;
  var loops = 0;
  var orientation = 1;
  var first = true;
  var sawAnim = false;
  var alphStart = -1;
  var alphEnd = -1;
  final frames = <_Frame>[];
  try {
    for (final (kind, from, to) in _chunks(bytes, 12, end)) {
      if (first) {
        first = false;
        if (kind == _vp8x) {
          if (to - from < 10) {
            throw const FormatException('WebP VP8X chunk too short');
          }
          extended = true;
          animated = bytes[from] & 2 != 0;
          canvasWidth = _u24(bytes, from + 4) + 1;
          canvasHeight = _u24(bytes, from + 7) + 1;
          // 24 bits each: the product fits an int of 53 bits
          final limit = animated ? maxAnimationPixels : maxImagePixels;
          if (canvasWidth * canvasHeight > limit) {
            throw FormatException(
              'WebP canvas of $canvasWidth × $canvasHeight pixels',
            );
          }
          continue;
        }
        if (kind != _vp8 && kind != _vp8l) {
          throw const FormatException('WebP file without an image');
        }
      }
      if (kind == _exif) {
        final o = _orientationOf(bytes, from, to);
        if (o != null && orientation == 1) {
          orientation = o;
        }
      } else if (kind == _anim) {
        if (!animated || to - from < 6) {
          throw const FormatException('WebP ANIM chunk out of place');
        }
        sawAnim = true;
        loops = bytes[from + 4] | bytes[from + 5] << 8;
      } else if (kind == _anmf && animated) {
        if (!sawAnim) {
          throw const FormatException('WebP ANMF chunk before ANIM');
        }
        if (frames.length >= maxAnimationFrames) {
          throw const FormatException('WebP of too many frames');
        }
        frames.add(_readFrame(bytes, from, to, canvasWidth, canvasHeight));
      } else if (kind == _alph && !animated) {
        alphStart = from;
        alphEnd = to;
      } else if ((kind == _vp8 || kind == _vp8l) && !animated) {
        if (frames.isNotEmpty) {
          continue;
        }
        final frame = _imageFrame(
          bytes,
          kind,
          from,
          // libwebp reads the stream of a still image to the end of the
          // file, not of its chunk
          end,
          alph: alphStart >= 0,
          chunkEnd: to,
          alphaStart: alphStart,
          alphaEnd: alphEnd,
        );
        if (extended &&
            (frame.width != canvasWidth || frame.height != canvasHeight)) {
          throw const FormatException(
            'WebP image is not the size of its canvas',
          );
        }
        frames.add(frame);
      }
    }
  } on FormatException {
    // what follows the image of a still file is not read by libwebp
    if (animated || frames.isEmpty) {
      rethrow;
    }
  }
  if (frames.isEmpty) {
    throw FormatException(
      animated ? 'WebP animation without frames' : 'WebP file without an image',
    );
  }
  if (!extended) {
    canvasWidth = frames.single.width;
    canvasHeight = frames.single.height;
  }
  return _WebpFile(
    width: canvasWidth,
    height: canvasHeight,
    animated: animated,
    loops: loops,
    frames: frames,
    orientation: orientation,
  );
}

int? _orientationOf(Uint8List bytes, int from, int to) =>
    parseExifOrientation(bytes, from, to) ??
    parseTiffOrientation(bytes, from, to);

/// The image of the VP8 or VP8L chunk at [from]..[to], its size read from
/// the header.
_Frame _imageFrame(
  Uint8List bytes,
  int kind,
  int from,
  int to, {
  required bool alph,
  required int chunkEnd,
  int alphaStart = -1,
  int alphaEnd = -1,
  int x = 0,
  int y = 0,
  int durationMs = 0,
  bool blend = true,
  bool dispose = false,
}) {
  final int width;
  final int height;
  var hasAlpha = alph;
  if (kind == _vp8l) {
    final header = readVp8lHeader(bytes, from, to);
    width = header.width;
    height = header.height;
    hasAlpha = header.hasAlpha;
  } else {
    final header = readVp8Header(bytes, from, to, chunkEnd);
    width = header.width;
    height = header.height;
  }
  return _Frame(
    x: x,
    y: y,
    width: width,
    height: height,
    durationMs: durationMs,
    blend: blend,
    disposeToBackground: dispose,
    hasAlpha: hasAlpha,
    imageStart: from,
    imageEnd: to,
    lossless: kind == _vp8l,
    chunkEnd: chunkEnd,
    alphaStart: kind == _vp8l ? -1 : alphaStart,
    alphaEnd: alphaEnd,
  );
}

_Frame _readFrame(
  Uint8List bytes,
  int from,
  int to,
  int canvasWidth,
  int canvasHeight,
) {
  if (to - from < 16) {
    throw const FormatException('WebP ANMF chunk too short');
  }
  // the offsets are in units of two pixels
  final x = _u24(bytes, from) * 2;
  final y = _u24(bytes, from + 3) * 2;
  final width = _u24(bytes, from + 6) + 1;
  final height = _u24(bytes, from + 9) + 1;
  final flags = bytes[from + 15];
  if (x + width > canvasWidth || y + height > canvasHeight) {
    throw const FormatException('WebP frame outside its canvas');
  }
  var alph = false;
  var alphaStart = -1;
  var alphaEnd = -1;
  _Frame? frame;
  for (final (kind, a, b) in _chunks(bytes, from + 16, to)) {
    if (kind == _vp8l && alph) {
      // libwebp's demuxer (StoreFrame): a VP8L image has its own alpha
      throw const FormatException('WebP frame of an ALPH and a VP8L chunk');
    }
    if (kind == _alph) {
      alph = true;
      if (alphaStart < 0) {
        alphaStart = a;
        alphaEnd = b;
      }
    } else if ((kind == _vp8 || kind == _vp8l) && frame == null) {
      frame = _imageFrame(
        bytes,
        kind,
        a,
        b,
        alph: alph,
        chunkEnd: b,
        alphaStart: alphaStart,
        alphaEnd: alphaEnd,
        x: x,
        y: y,
        durationMs: _u24(bytes, from + 12),
        // the blend bit is set for no blending, unlike APNG's
        blend: flags & 2 == 0,
        dispose: flags & 1 != 0,
      );
    }
  }
  if (frame == null) {
    throw const FormatException('WebP frame without an image');
  }
  if (frame.width != width || frame.height != height) {
    throw const FormatException('WebP frame is not the size its image is');
  }
  return frame;
}

/// The pixels of the image of [frame], `0xAARRGGBB`.
Uint32List _decodeFrame(Uint8List bytes, _Frame frame) {
  if (!frame.lossless) {
    return decodeVp8(
      bytes,
      frame.imageStart,
      frame.imageEnd,
      frame.chunkEnd,
      maxPixels: maxImagePixels,
      alphaFrom: frame.alphaStart,
      alphaEnd: frame.alphaEnd,
    );
  }
  return decodeVp8l(
    bytes,
    frame.imageStart,
    frame.imageEnd,
    maxPixels: maxImagePixels,
  );
}

Uint8List _toRgba(Uint32List argb, int count) {
  final out = Uint8List(count * 4);
  for (var i = 0, o = 0; i < count; i++, o += 4) {
    final p = argb[i];
    out[o] = p >> 16;
    out[o + 1] = p >> 8;
    out[o + 2] = p;
    out[o + 3] = p >> 24;
  }
  return out;
}

/// Composes the frames of an animation one after the other on one canvas,
/// as libwebp's animation decoder does, to the byte.
final class _WebpComposer {
  _WebpComposer(this.bytes, this.file)
    : canvas = Uint8List(file.width * file.height * 4);

  final Uint8List bytes;
  final _WebpFile file;
  final Uint8List canvas;
  var _at = 0;
  var _previousWasKey = false;

  void rewind() {
    canvas.fillRange(0, canvas.length, 0);
    _at = 0;
    _previousWasKey = false;
  }

  Bitmap next() {
    final frame = file.frames[_at];
    final previous = _at > 0 ? file.frames[_at - 1] : null;
    final argb = _decodeFrame(bytes, frame);
    if (previous != null && previous.disposeToBackground) {
      _clear(previous);
    }
    final isKey =
        previous == null ||
        (!frame.hasAlpha || !frame.blend) && frame.coversCanvas(file) ||
        previous.disposeToBackground &&
            (previous.coversCanvas(file) || _previousWasKey);
    if (isKey) {
      canvas.fillRange(0, canvas.length, 0);
    }
    // inside the rectangle of the frame disposed to the background, the
    // canvas is transparent and libwebp copies the pixels there, not blends
    _draw(
      frame,
      argb,
      blend: frame.blend && !isKey,
      copyIn: previous != null && previous.disposeToBackground
          ? previous
          : null,
    );
    _previousWasKey = isKey;
    _at++;
    return Bitmap.fromRgba(file.width, file.height, Uint8List.fromList(canvas));
  }

  void _clear(_Frame f) {
    for (var y = f.y; y < f.y + f.height; y++) {
      final from = (y * file.width + f.x) * 4;
      canvas.fillRange(from, from + f.width * 4, 0);
    }
  }

  void _draw(
    _Frame f,
    Uint32List argb, {
    required bool blend,
    required _Frame? copyIn,
  }) {
    var i = 0;
    for (var y = 0; y < f.height; y++) {
      var o = ((f.y + y) * file.width + f.x) * 4;
      for (var x = 0; x < f.width; x++, i++, o += 4) {
        final p = argb[i];
        final a = p >> 24;
        final cx = f.x + x;
        final cy = f.y + y;
        final plain =
            copyIn != null &&
            cx >= copyIn.x &&
            cx < copyIn.x + copyIn.width &&
            cy >= copyIn.y &&
            cy < copyIn.y + copyIn.height;
        if (blend && a != 255 && !plain) {
          if (a != 0) {
            _blend(o, p >> 16 & 0xff, p >> 8 & 0xff, p & 0xff, a);
          }
        } else {
          canvas[o] = p >> 16;
          canvas[o + 1] = p >> 8;
          canvas[o + 2] = p;
          canvas[o + 3] = a;
        }
      }
    }
  }

  /// The pixel at [o] with the one of [r], [g], [b] and [a] (not 0 or 255)
  /// over it, in libwebp's integer arithmetic for straight alpha.
  void _blend(int o, int r, int g, int b, int a) {
    final dstA = canvas[o + 3];
    final dstFactor = dstA * (256 - a) >> 8;
    final blendA = a + dstFactor;
    final scale = (1 << 24) ~/ blendA;
    canvas[o] = (r * a + canvas[o] * dstFactor) * scale >> 24;
    canvas[o + 1] = (g * a + canvas[o + 1] * dstFactor) * scale >> 24;
    canvas[o + 2] = (b * a + canvas[o + 2] * dstFactor) * scale >> 24;
    canvas[o + 3] = blendA;
  }
}
