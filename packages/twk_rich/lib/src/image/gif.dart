import 'dart:typed_data';

import 'animated.dart';
import 'bitmap.dart';
import 'gif_size.dart';
import 'limits.dart';

// Examples can assume:
// import 'dart:io';

/// Whether [bytes] start with a GIF signature (`GIF87a` or `GIF89a`).
bool isGif(List<int> bytes) =>
    bytes.length >= 6 &&
    bytes[0] == 0x47 &&
    bytes[1] == 0x49 &&
    bytes[2] == 0x46 &&
    bytes[3] == 0x38 &&
    (bytes[4] == 0x37 || bytes[4] == 0x39) &&
    bytes[5] == 0x61;

/// The most frames a GIF may have.
const int _maxFrames = 1 << 14;

/// Reads a GIF file as frames composed on the logical screen as each's
/// disposal method says (none, leave, restore to the background, restore to
/// the previous), transparent pixels leaving what is under them, the screen
/// starting transparent. Interlaced frames and local colour tables are
/// read. A frame's delay is its graphic control extension's (a delay of
/// 10 ms or less shows for 100 ms, as browsers show it), and the plays are
/// those its NETSCAPE2.0 loop count asks for, a count of repeats after the
/// first play ([AnimatedImage.loops]; one play where the file has none).
///
/// The file is read through once, for its frames' places and delays, and
/// the first frame is composed; the others when [AnimatedImage.bitmapAt]
/// reaches them, so that a long animation is not in memory whole.
///
/// [windowBytes] is how much of the composed frames are kept
/// ([AnimatedImage.windowBytes]).
///
/// A frame past the screen is clipped to it. A file cut short after its
/// first frame, or with a block it does not know after one, has the frames
/// before.
///
/// A screen of 0 × 0 (some old writers leave it so) is the size of the first
/// image.
///
/// Throws a [FormatException] when [bytes] are not a GIF file, hold no
/// frame, have a screen of no size or of more than 8 Mi pixels, a frame of
/// no size or of more, an LZW code size above 8, or have a first frame that
/// does not decode. A later frame whose data is invalid throws it from
/// [AnimatedImage.bitmapAt].
///
/// ```dart
/// final gif = decodeGif(File('spinner.gif').readAsBytesSync());
/// print('${gif.frameCount} frames, ${gif.duration} a play');
/// ```
///
/// See also:
///
///  * `decodeImage`, which reads the first frame of a GIF.
AnimatedImage decodeGif(
  Uint8List bytes, {
  int windowBytes = AnimatedImage.defaultWindowBytes,
}) {
  if (!isGif(bytes)) {
    throw const FormatException('Not a GIF file');
  }
  final r = _Reader(bytes)..pos = 6;
  var width = r.u16();
  var height = r.u16();
  final flags = r.u8();
  r.take(2); // the background index and the aspect ratio
  // a screen of no size takes its first image's size, as browsers size it
  if (width == 0 || height == 0) {
    final first = gifFirstImageSize(bytes);
    width = first?.width ?? 0;
    height = first?.height ?? 0;
  }
  if (width == 0 || height == 0 || width * height > maxAnimationPixels) {
    throw FormatException('GIF of $width × $height pixels');
  }
  Uint8List? globalColors;
  if (flags & 0x80 != 0) {
    globalColors = r.take(3 << ((flags & 7) + 1));
  }
  final frames = <_GifFrame>[];
  var loops = 1;
  // the graphic control of the next image
  var delay = 0;
  var disposal = 0;
  var transparent = -1;
  try {
    for (var ended = false; !ended;) {
      switch (r.u8()) {
        case 0x3B:
          ended = true;
        case 0x21:
          final label = r.u8();
          if (label == 0xF9) {
            final size = r.u8();
            if (size < 4) {
              throw const FormatException('GIF graphic control too short');
            }
            final packed = r.u8();
            disposal = packed >> 2 & 7;
            delay = r.u16();
            final index = r.u8();
            transparent = packed & 1 != 0 ? index : -1;
            r
              ..take(size - 4)
              ..skipBlocks();
          } else if (label == 0xFF) {
            final size = r.u8();
            final id = r.take(size);
            final name = String.fromCharCodes(id);
            final isLoop = name == 'NETSCAPE2.0' || name == 'ANIMEXTS1.0';
            for (var n = r.u8(); n > 0; n = r.u8()) {
              final block = r.take(n);
              if (isLoop && n >= 3 && block[0] == 1) {
                final again = block[1] | block[2] << 8;
                // a count of repeats after the first play, 0 for ever
                loops = again == 0 ? 0 : again + 1;
              }
            }
          } else {
            r.skipBlocks();
          }
        case 0x2C:
          final left = r.u16();
          final top = r.u16();
          final w = r.u16();
          final h = r.u16();
          final packed = r.u8();
          // a frame past the screen is clipped to it, as in browsers
          if (w == 0 || h == 0 || w * h > maxAnimationPixels) {
            throw FormatException('GIF frame of $w × $h pixels');
          }
          if (frames.length >= _maxFrames) {
            throw const FormatException('GIF of too many frames');
          }
          final colors = packed & 0x80 != 0
              ? r.take(3 << ((packed & 7) + 1))
              : globalColors;
          // the LZW data: its minimum code size, then sub-blocks; read
          // when the frame is composed
          final data = r.pos;
          r
            ..u8()
            ..skipBlocks();
          frames.add(
            _GifFrame(
              rect: (left, top, w, h),
              interlaced: packed & 0x40 != 0,
              colors: colors,
              data: data,
              disposal: disposal,
              transparent: transparent,
              delay: frameDelay(delay * 10000),
            ),
          );
          delay = 0;
          disposal = 0;
          transparent = -1;
        default:
          // what follows frames read is not read, as browsers do
          if (frames.isEmpty) {
            throw const FormatException('GIF holds an unknown block');
          }
          ended = true;
      }
    }
  } on _Cut {
    if (frames.isEmpty) {
      rethrow;
    }
  }
  if (frames.isEmpty) {
    throw const FormatException('GIF without a frame');
  }
  final composer = _GifComposer(bytes, width, height, frames);
  final image = AnimatedImage.composed(
    width: width,
    height: height,
    delays: [for (final f in frames) f.delay],
    compose: composer.next,
    rewind: composer.rewind,
    loops: loops,
    windowBytes: windowBytes,
  );
  // a first frame that does not decode is refused here
  return image..bitmapAt(0);
}

/// What the file says of one frame, read ahead of composing it.
final class _GifFrame {
  _GifFrame({
    required this.rect,
    required this.interlaced,
    required this.colors,
    required this.data,
    required this.disposal,
    required this.transparent,
    required this.delay,
  });

  /// Left, top, width and height on the screen.
  final (int, int, int, int) rect;
  final bool interlaced;
  final Uint8List? colors;

  /// Where its LZW data starts in the file.
  final int data;
  final int disposal;
  final int transparent;
  final Duration delay;
}

/// Composes the frames of a GIF one after the other on one screen: what
/// the one before asks of it, then the next drawn.
final class _GifComposer {
  _GifComposer(this.bytes, this.width, this.height, this.frames)
    : canvas = Bitmap(width, height);

  final Uint8List bytes;
  final int width;
  final int height;
  final List<_GifFrame> frames;
  final Bitmap canvas;
  var _at = 0;
  _GifFrame? _last;
  // the part of the screen a frame that is to be restored covers
  Uint8List? _restore;

  void rewind() {
    canvas.pixels.fillRange(0, canvas.pixels.length, 0);
    _at = 0;
    _last = null;
    _restore = null;
  }

  /// The screen with the next frame composed, as a bitmap of its own.
  Bitmap next() {
    final frame = frames[_at];
    final indices = _lzw(
      _Reader(bytes)..pos = frame.data,
      frame.rect.$3 * frame.rect.$4,
    );
    // what the previous frame leaves under this one
    if (_last case final last?) {
      switch (last.disposal) {
        case 2:
          _clear(canvas, last.rect);
        case 3:
          if (_restore case final restore?) {
            _put(canvas, last.rect, restore);
          }
      }
    }
    _restore = frame.disposal == 3 ? _save(canvas, frame.rect) : null;
    _draw(
      canvas,
      indices,
      frame.colors,
      frame.rect,
      interlaced: frame.interlaced,
      transparent: frame.transparent,
    );
    _last = frame;
    _at++;
    return Bitmap.fromRgba(width, height, Uint8List.fromList(canvas.pixels));
  }
}

/// The width and height of [rect], left, top, width and height, within
/// [canvas].
(int, int) _visible(Bitmap canvas, (int, int, int, int) rect) {
  final (left, top, w, h) = rect;
  return (
    left >= canvas.width
        ? 0
        : (w < canvas.width - left ? w : canvas.width - left),
    top >= canvas.height
        ? 0
        : (h < canvas.height - top ? h : canvas.height - top),
  );
}

/// Makes [rect], left, top, width and height, of [canvas] transparent.
void _clear(Bitmap canvas, (int, int, int, int) rect) {
  final (w, h) = _visible(canvas, rect);
  if (w == 0 || h == 0) {
    return;
  }
  for (var y = rect.$2; y < rect.$2 + h; y++) {
    final from = (y * canvas.width + rect.$1) * 4;
    canvas.pixels.fillRange(from, from + w * 4, 0);
  }
}

/// The pixels of [rect] within [canvas], row after row.
Uint8List _save(Bitmap canvas, (int, int, int, int) rect) {
  final (w, h) = _visible(canvas, rect);
  if (w == 0 || h == 0) {
    return Uint8List(0);
  }
  final out = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    final from = ((rect.$2 + y) * canvas.width + rect.$1) * 4;
    out.setRange(y * w * 4, (y + 1) * w * 4, canvas.pixels, from);
  }
  return out;
}

/// Puts what [_save] gave back in [rect] of [canvas].
void _put(Bitmap canvas, (int, int, int, int) rect, Uint8List saved) {
  final (w, h) = _visible(canvas, rect);
  if (w == 0 || h == 0) {
    return;
  }
  for (var y = 0; y < h; y++) {
    final from = ((rect.$2 + y) * canvas.width + rect.$1) * 4;
    canvas.pixels.setRange(
      from,
      from + w * 4,
      saved,
      y * w * 4,
    );
  }
}

/// The rows of an interlaced image of [height] rows, in the order they are
/// stored: row k of the file is row `order[k]` of the image.
List<int> _interlaced(int height) => [
  for (final (start, step) in const [(0, 8), (4, 8), (2, 4), (1, 2)])
    for (var y = start; y < height; y += step) y,
];

/// Draws the colour [indices] of a frame at [rect] on [canvas]; those of
/// [transparent] leave what is there.
void _draw(
  Bitmap canvas,
  Uint8List indices,
  Uint8List? colors,
  (int, int, int, int) rect, {
  required bool interlaced,
  required int transparent,
}) {
  final (left, top, w, h) = rect;
  final out = canvas.pixels;
  final palette = colors ?? Uint8List(0);
  final order = interlaced ? _interlaced(h) : null;
  final (visibleW, visibleH) = _visible(canvas, rect);
  for (var k = 0; k < h; k++) {
    final y = order == null ? k : order[k];
    if (y >= visibleH) {
      continue;
    }
    var o = ((top + y) * canvas.width + left) * 4;
    for (var x = 0; x < visibleW; x++, o += 4) {
      final i = indices[k * w + x];
      if (i == transparent) {
        continue;
      }
      if (i * 3 + 2 < palette.length) {
        out[o] = palette[i * 3];
        out[o + 1] = palette[i * 3 + 1];
        out[o + 2] = palette[i * 3 + 2];
      } else {
        out[o] = 0;
        out[o + 1] = 0;
        out[o + 2] = 0;
      }
      out[o + 3] = 255;
    }
  }
}

/// Reads an image's LZW data (its minimum code size, then sub-blocks) into
/// [count] colour indices; a stream that ends early leaves the rest zero.
Uint8List _lzw(_Reader r, int count) {
  final minimum = r.u8();
  if (minimum < 1 || minimum > 8) {
    throw FormatException('GIF with an LZW code size of $minimum');
  }
  final compressed = BytesBuilder(copy: false);
  for (var n = r.u8(); n > 0; n = r.u8()) {
    compressed.add(r.take(n));
  }
  final data = compressed.takeBytes();
  final out = Uint8List(count);
  final clear = 1 << minimum;
  final end = clear + 1;
  // the table: each code is its prefix's string and one more byte
  final prefix = Int16List(4096);
  final suffix = Uint8List(4096);
  final lengths = Uint16List(4096);
  for (var i = 0; i < clear; i++) {
    suffix[i] = i;
    lengths[i] = 1;
  }
  var size = minimum + 1;
  var next = end + 1;
  var previous = -1;
  var bits = 0;
  var accumulated = 0;
  var pos = 0;
  var written = 0;
  while (written < count) {
    while (bits < size && pos < data.length) {
      accumulated |= data[pos++] << bits;
      bits += 8;
    }
    if (bits < size) {
      break;
    }
    final code = accumulated & ((1 << size) - 1);
    accumulated >>= size;
    bits -= size;
    if (code == clear) {
      size = minimum + 1;
      next = end + 1;
      previous = -1;
      continue;
    }
    if (code == end) {
      break;
    }
    int first;
    if (previous < 0) {
      if (code >= clear) {
        throw const FormatException('GIF LZW stream starts with a bad code');
      }
      out[written++] = code;
      previous = code;
      continue;
    }
    var entry = code;
    if (code >= next) {
      if (code > next) {
        throw const FormatException('GIF LZW code past the table');
      }
      // the string of the previous code and its own first byte
      entry = previous;
    }
    // write the string of [entry] backwards from its end
    final length = lengths[entry];
    var at = written + length - 1;
    first = entry;
    for (var c = entry; ; c = prefix[c]) {
      if (at < count) {
        out[at] = suffix[c];
      }
      at--;
      if (lengths[c] == 1) {
        first = c;
        break;
      }
    }
    var added = length;
    if (code >= next) {
      // the new code's string ends with the first byte of the previous
      if (written + added < count) {
        out[written + added] = suffix[first];
      }
      added++;
    }
    written += added;
    if (next < 4096) {
      prefix[next] = previous;
      suffix[next] = suffix[first];
      lengths[next] = lengths[previous] + 1;
      next++;
      if (next == 1 << size && size < 12) {
        size++;
      }
    }
    previous = code;
  }
  return out;
}

/// The [FormatException] of a file that ends before its data does.
final class _Cut extends FormatException {
  const _Cut() : super('GIF file cut short');
}

/// Reads [data] in order, a [_Cut] where it is cut short.
final class _Reader {
  _Reader(this.data);

  final Uint8List data;
  var pos = 0;

  static const _cut = _Cut();

  int u8() {
    if (pos >= data.length) {
      throw _cut;
    }
    return data[pos++];
  }

  int u16() {
    final low = u8();
    return low | u8() << 8;
  }

  Uint8List take(int n) {
    if (pos + n > data.length) {
      throw _cut;
    }
    final v = Uint8List.sublistView(data, pos, pos + n);
    pos += n;
    return v;
  }

  /// Skips sub-blocks up to and with the terminator.
  void skipBlocks() {
    for (var n = u8(); n > 0; n = u8()) {
      take(n);
    }
  }
}
