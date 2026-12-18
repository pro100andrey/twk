import 'dart:typed_data';

import 'decoded_image.dart';

/// How many pixels an image may have unless its decoder is told otherwise
/// (4096 x 4096): a sixel's size is what its bytes say, and 16 bytes of
/// them can say a gigapixel.
const int defaultMaxImagePixels = 1 << 24;

/// The VT340's sixteen colours, as percentages, the registers a sixel that
/// does not define its own starts with (xterm's).
const _vt340 = <int>[
  0, 0, 0, //
  20, 20, 80,
  80, 13, 13,
  20, 80, 20,
  80, 20, 80,
  20, 80, 80,
  80, 80, 20,
  53, 53, 53,
  26, 26, 26,
  33, 33, 60,
  60, 26, 26,
  33, 60, 33,
  60, 33, 60,
  33, 60, 60,
  60, 60, 33,
  80, 80, 80,
];

/// The image a sixel string draws: [data] is what follows the DCS's `q`
/// (raster attributes, colours, and the bands of six rows), [params] the
/// DCS's numbers (`ImageCommand.params`), of which the second, `P2`, says
/// what a pixel the sixel does not draw is: `1`, transparent; `0`, `2` or
/// left out, [background] (`0xRRGGBB`) where one is given, else transparent
/// too.
///
/// The size is the one the raster attributes (`"Pan;Pad;Ph;Pv`) give, grown to
/// what the data draws where that is more (its width, and its height in
/// whole bands of six); without them it is what the data draws. The pixel
/// aspect `Pan;Pad` is not applied. A colour register is `#n;2;r;g;b`
/// (percent) or `#n;1;h;l;s` (hue as the DEC terminals count it, blue at 0);
/// registers 0 to 15 start as the VT340's, the others black, and a number
/// past 255 is taken modulo 256.
///
/// Returns `null` for a string that draws nothing and has no size, or whose
/// image would have more than [maxPixels] pixels. A malformed string is
/// decoded as far as it reads, as terminals do.
RgbaImage? decodeSixel(
  Uint8List data, {
  List<int> params = const [],
  int? background,
  int maxPixels = defaultMaxImagePixels,
}) {
  final scan = _Scan(data)..measure();
  final (width, height) = scan.size();
  if (width <= 0 || height <= 0 || width > maxPixels ~/ height) {
    return null;
  }
  final opaqueBackground =
      background != null && !(params.length > 1 && params[1] == 1);
  final pixels = Uint32List(width * height);
  if (opaqueBackground) {
    final value =
        0xFF000000 |
        (background & 0xFF) << 16 |
        (background >> 8 & 0xFF) << 8 |
        (background >> 16 & 0xFF);
    for (var i = 0; i < pixels.length; i++) {
      pixels[i] = value;
    }
  }
  scan.paint(pixels, width, height);
  // Uint32 values are 0xAABBGGRR, which little-endian memory (every host
  // there is a terminal on) lays out as the bytes R, G, B, A.
  return RgbaImage(width, height, pixels.buffer.asUint8List());
}

/// The pixel size of the image [data] (what follows a sixel DCS's `q`)
/// draws, `(0, 0)` where it draws nothing and has no size: the one
/// [decodeSixel] makes the image of, so the cells an emulator reserves for a
/// sixel match it.
(int, int) sixelSize(Uint8List data) => (_Scan(data)..measure()).size();

bool _isSixel(int c) => c >= 0x3F && c <= 0x7E;

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

/// The reading of a sixel string, in two passes over it ([measure], then
/// [paint]) that share its scanner.
final class _Scan {
  _Scan(this.data);

  final Uint8List data;
  var at = 0;

  var maxX = 0;
  var lastBand = -1;
  var declaredWidth = 0;
  var declaredHeight = 0;

  /// The numbers of the last [numbers], `-1` for one left empty.
  final nums = Int32List(5);
  var count = 0;

  /// Reads `n;n;...` (at most five) from [at]; [count] says how many.
  void numbers() {
    count = 0;
    while (true) {
      var v = -1;
      while (at < data.length && _isDigit(data[at])) {
        final next = (v < 0 ? 0 : v) * 10 + data[at] - 0x30;
        v = next > 0xFFFFFF ? 0xFFFFFF : next;
        at++;
      }
      if (count < 5) {
        nums[count++] = v;
      }
      if (at < data.length && data[at] == 0x3B) {
        at++;
      } else {
        return;
      }
    }
  }

  /// The repeat count after a `!` and the sixel it repeats; moves [at] past
  /// the sixel, or leaves it where the repeat has none.
  int repeat() {
    at++;
    var r = 0;
    while (at < data.length && _isDigit(data[at])) {
      r = r * 10 + data[at] - 0x30;
      if (r > 0xFFFFFF) {
        r = 0xFFFFFF;
      }
      at++;
    }
    return r < 1 ? 1 : r;
  }

  /// The size [measure] found: the raster attributes', grown to what the
  /// data draws where that is more (its width, and its height in whole
  /// bands of six).
  (int, int) size() {
    final width = maxX > declaredWidth ? maxX : declaredWidth;
    final drawn = (lastBand + 1) * 6;
    final declared = declaredHeight;
    final height = declared > 0 && drawn <= (declared + 5) ~/ 6 * 6
        ? declared
        : drawn;
    return (width, height);
  }

  void measure() {
    final data = this.data;
    var x = 0;
    var band = 0;
    while (at < data.length) {
      final c = data[at];
      if (_isSixel(c)) {
        at++;
        x++;
        if (x > maxX) {
          maxX = x;
        }
        lastBand = band;
      } else if (c == 0x21) {
        final r = repeat();
        if (at < data.length && _isSixel(data[at])) {
          at++;
          x += r;
          if (x > maxX) {
            maxX = x;
          }
          lastBand = band;
        }
      } else if (c == 0x23) {
        at++;
        numbers();
      } else if (c == 0x22) {
        at++;
        numbers();
        if (count > 3) {
          declaredWidth = nums[2] > 0 ? nums[2] : 0;
          declaredHeight = nums[3] > 0 ? nums[3] : 0;
        }
      } else if (c == 0x24) {
        at++;
        x = 0;
      } else if (c == 0x2D) {
        at++;
        band++;
        x = 0;
      } else {
        at++;
      }
    }
  }

  void paint(Uint32List pixels, int width, int height) {
    final data = this.data;
    final palette = Uint32List(256);
    for (var i = 0; i < 256; i++) {
      palette[i] = 0xFF000000;
    }
    for (var i = 0; i < 16; i++) {
      palette[i] = _argb(
        _byte(_vt340[i * 3]),
        _byte(_vt340[i * 3 + 1]),
        _byte(_vt340[i * 3 + 2]),
      );
    }
    var color = palette[0];
    var x = 0;
    var top = 0;
    at = 0;
    while (at < data.length) {
      final c = data[at];
      if (_isSixel(c) || c == 0x21) {
        var r = 1;
        var sixel = c;
        if (c == 0x21) {
          r = repeat();
          if (at >= data.length || !_isSixel(data[at])) {
            continue;
          }
          sixel = data[at];
        }
        at++;
        final bits = sixel - 0x3F;
        if (bits != 0 && x < width) {
          final end = x + r < width ? x + r : width;
          for (var k = 0; k < 6; k++) {
            final y = top + k;
            if (y >= height) {
              break;
            }
            if (bits >> k & 1 != 0) {
              for (var o = y * width + x; o < y * width + end; o++) {
                pixels[o] = color;
              }
            }
          }
        }
        x += r;
      } else if (c == 0x23) {
        at++;
        numbers();
        final n = nums[0] < 0 ? 0 : nums[0] & 0xFF;
        if (count >= 5 && (nums[1] == 1 || nums[1] == 2)) {
          palette[n] = nums[1] == 2
              ? _argb(_byte(nums[2]), _byte(nums[3]), _byte(nums[4]))
              : _hls(nums[2], nums[3], nums[4]);
        }
        color = palette[n];
      } else if (c == 0x22) {
        at++;
        numbers();
      } else if (c == 0x24) {
        at++;
        x = 0;
      } else if (c == 0x2D) {
        at++;
        top += 6;
        x = 0;
      } else {
        at++;
      }
    }
  }
}

/// A percentage (clamped) as 0 to 255.
int _byte(int percent) {
  final p = percent < 0 ? 0 : (percent > 100 ? 100 : percent);
  return (p * 255 + 50) ~/ 100;
}

int _argb(int r, int g, int b) => 0xFF000000 | b << 16 | g << 8 | r;

/// A colour given as hue (degrees, 0 blue, 120 red, 240 green), lightness and
/// saturation (percent).
int _hls(int h, int l, int s) {
  final hue = ((h < 0 ? 0 : h) + 240) % 360 / 360;
  final light = (l < 0 ? 0 : (l > 100 ? 100 : l)) / 100;
  final sat = (s < 0 ? 0 : (s > 100 ? 100 : s)) / 100;
  if (sat == 0) {
    final v = (light * 255 + 0.5).toInt();
    return _argb(v, v, v);
  }
  final q = light < 0.5 ? light * (1 + sat) : light + sat - light * sat;
  final p = 2 * light - q;
  int channel(double t) {
    var u = t;
    if (u < 0) {
      u += 1;
    }
    if (u > 1) {
      u -= 1;
    }
    final double v;
    if (u < 1 / 6) {
      v = p + (q - p) * 6 * u;
    } else if (u < 0.5) {
      v = q;
    } else if (u < 2 / 3) {
      v = p + (q - p) * (2 / 3 - u) * 6;
    } else {
      v = p;
    }
    return (v * 255 + 0.5).toInt();
  }

  return _argb(channel(hue + 1 / 3), channel(hue), channel(hue - 1 / 3));
}
