import 'dart:typed_data';

import 'bitmap.dart';

/// Parses the TIFF orientation tag (`0x0112`, values 1..8) from an EXIF `APP1`
/// payload starting with `Exif\0\0`; returns null when absent or malformed.
int? parseExifOrientation(Uint8List bytes, int start, int end) {
  if (end - start < 14 ||
      bytes[start] != 0x45 || // E
      bytes[start + 1] != 0x78 || // x
      bytes[start + 2] != 0x69 || // i
      bytes[start + 3] != 0x66 || // f
      bytes[start + 4] != 0x00 ||
      bytes[start + 5] != 0x00) {
    return null;
  }
  return parseTiffOrientation(bytes, start + 6, end);
}

/// Parses the orientation tag (`0x0112`, values 1..8) from the bare TIFF
/// structure (`II*\0` or `MM\0*`) in `bytes[start]` to `bytes[end - 1]`, as
/// a WebP `EXIF` chunk holds it, or after the `Exif\0\0` of a JPEG's;
/// returns null when absent or malformed.
int? parseTiffOrientation(Uint8List bytes, int start, int end) {
  if (start < 0 || end > bytes.length || end - start < 8) {
    return null;
  }
  final tiff = start;
  final Endian endian;
  if (bytes[tiff] == 0x49 && bytes[tiff + 1] == 0x49) {
    endian = Endian.little;
  } else if (bytes[tiff] == 0x4D && bytes[tiff + 1] == 0x4D) {
    endian = Endian.big;
  } else {
    return null;
  }
  final data = ByteData.sublistView(bytes);
  if (data.getUint16(tiff + 2, endian) != 42) {
    return null;
  }
  final ifdOffset = data.getUint32(tiff + 4, endian);
  final ifd = tiff + ifdOffset;
  if (ifdOffset < 8 || ifd + 2 > end) {
    return null;
  }
  final count = data.getUint16(ifd, endian);
  final entriesStart = ifd + 2;
  for (var i = 0; i < count; i++) {
    final entry = entriesStart + i * 12;
    if (entry + 12 > end) {
      break;
    }
    if (data.getUint16(entry, endian) == 0x0112 &&
        data.getUint16(entry + 2, endian) == 3 &&
        data.getUint32(entry + 4, endian) == 1) {
      final value = data.getUint16(entry + 8, endian);
      return value >= 1 && value <= 8 ? value : null;
    }
  }
  return null;
}

/// Returns a bitmap transformed according to EXIF [orientation] (1..8).
Bitmap orientBitmap(Bitmap src, int orientation) {
  if (orientation <= 1 || orientation > 8) {
    return src;
  }
  final w = src.width;
  final h = src.height;
  final swapped = orientation >= 5;
  final outW = swapped ? h : w;
  final outH = swapped ? w : h;
  final s = src.pixels;
  final out = Uint8List(outW * outH * 4);
  for (var dy = 0; dy < outH; dy++) {
    for (var dx = 0; dx < outW; dx++) {
      final int sx;
      final int sy;
      switch (orientation) {
        case 2:
          sx = w - 1 - dx;
          sy = dy;
        case 3:
          sx = w - 1 - dx;
          sy = h - 1 - dy;
        case 4:
          sx = dx;
          sy = h - 1 - dy;
        case 5:
          sx = dy;
          sy = dx;
        case 6:
          sx = dy;
          sy = h - 1 - dx;
        case 7:
          sx = w - 1 - dy;
          sy = h - 1 - dx;
        case 8:
          sx = w - 1 - dy;
          sy = dx;
        default:
          sx = dx;
          sy = dy;
      }
      final si = (sy * w + sx) * 4;
      final di = (dy * outW + dx) * 4;
      out[di] = s[si];
      out[di + 1] = s[si + 1];
      out[di + 2] = s[si + 2];
      out[di + 3] = s[si + 3];
    }
  }
  return Bitmap.fromRgba(outW, outH, out);
}
