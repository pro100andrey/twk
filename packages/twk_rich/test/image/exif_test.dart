import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_rich/src/image/exif.dart';

/// A TIFF header and one IFD of one entry, the orientation tag.
Uint8List _tiff(int orientation, {bool big = false}) {
  final out = ByteData(26);
  final e = big ? Endian.big : Endian.little;
  out
    ..setUint8(0, big ? 0x4D : 0x49)
    ..setUint8(1, big ? 0x4D : 0x49)
    ..setUint16(2, 42, e)
    ..setUint32(4, 8, e)
    ..setUint16(8, 1, e)
    ..setUint16(10, 0x0112, e)
    ..setUint16(12, 3, e)
    ..setUint32(14, 1, e)
    ..setUint16(18, orientation, e)
    ..setUint32(22, 0, e);
  return out.buffer.asUint8List();
}

void main() {
  group('parseTiffOrientation', () {
    for (final big in [false, true]) {
      test('reads the orientation of a bare ${big ? 'MM' : 'II'} TIFF', () {
        for (var o = 1; o <= 8; o++) {
          final t = _tiff(o, big: big);
          expect(parseTiffOrientation(t, 0, t.length), o);
        }
      });
    }

    test('reads a TIFF inside bytes, between start and end', () {
      final t = _tiff(6);
      final bytes = Uint8List.fromList([9, 9, 9, ...t, 7, 7]);
      expect(parseTiffOrientation(bytes, 3, 3 + t.length), 6);
      // the entry is past an end that cuts it
      expect(parseTiffOrientation(bytes, 3, 3 + 12), isNull);
    });

    test('gives null for a value out of 1 to 8, a wrong magic, a short '
        'range, or a range outside the bytes', () {
      expect(parseTiffOrientation(_tiff(0), 0, 26), isNull);
      expect(parseTiffOrientation(_tiff(9), 0, 26), isNull);
      final bad = _tiff(3)..[2] = 43;
      expect(parseTiffOrientation(bad, 0, 26), isNull);
      final junk = _tiff(3)..[0] = 0x4A;
      expect(parseTiffOrientation(junk, 0, 26), isNull);
      expect(parseTiffOrientation(_tiff(3), 0, 7), isNull);
      expect(parseTiffOrientation(_tiff(3), 0, 100), isNull);
      expect(parseTiffOrientation(_tiff(3), -1, 26), isNull);
    });

    test('is what parseExifOrientation reads after its Exif prefix', () {
      final t = _tiff(8);
      final bytes = Uint8List.fromList([0x45, 0x78, 0x69, 0x66, 0, 0, ...t]);
      expect(parseExifOrientation(bytes, 0, bytes.length), 8);
      expect(parseExifOrientation(t, 0, t.length), isNull);
    });
  });
}
