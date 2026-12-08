import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_rich/image.dart';

import 'fixtures.dart';

void main() {
  group('decodeJpeg smooth', () {
    // `djpeg -dct int -ppm`: libjpeg's fancy upsampling of the chroma
    for (final (name, file, width, height) in [
      ('jpeg420', 'jpeg420.jpg', 37, 23),
      ('jpeg422', 'jpeg422.jpg', 37, 23),
      ('jpeg440', 'jpeg440.jpg', 37, 23),
      ('jpeg_progressive420', 'jpeg_progressive420.jpg', 37, 23),
      ('jpeg_restart', 'jpeg_restart.jpg', 37, 23),
      ('jpeg_optimized', 'jpeg_optimized.jpg', 37, 23),
      ('jpeg420_large', 'jpeg420_large.jpeg', 301, 199),
    ]) {
      test('$name: within a level of djpeg -dct int', () {
        final image = decodeJpeg(fixture(file), smooth: true);
        expect((image.width, image.height), (width, height));
        expect(
          _maxDifference(image.pixels, fixture('${name}_smooth.rgba')),
          lessThanOrEqualTo(1),
        );
      });
    }

    test('the chroma is interpolated, not repeated', () {
      final fast = decodeJpeg(fixture('jpeg420_large.jpeg'));
      final smooth = decodeJpeg(fixture('jpeg420_large.jpeg'), smooth: true);
      expect(smooth.pixels, isNot(fast.pixels));
    });

    test('a picture with no subsampling or one component is the same', () {
      for (final name in [
        'jpeg444',
        'jpeg_gray',
        'jpeg_progressive444',
        'jpeg_rgb',
      ]) {
        expect(
          decodeJpeg(fixture('$name.jpg'), smooth: true).pixels,
          decodeJpeg(fixture('$name.jpg')).pixels,
          reason: name,
        );
      }
    });
  });

  group('decodeJpeg', () {
    for (final name in fixtureNames('jpg')) {
      // libjpeg's own conversion is followed exactly; ImageMagick converts
      // CMYK to RGB in floating point.
      final tolerance = name.contains('cmyk') || name.contains('ycck') ? 1 : 0;
      test('decodes $name as libjpeg does', () {
        final image = decodeJpeg(fixture('$name.jpg'));
        expect(
          (image.width, image.height),
          name == 'jpeg_noise' ? (48, 32) : (37, 23),
        );
        expect(
          _maxDifference(image.pixels, fixture('$name.rgba')),
          lessThanOrEqualTo(tolerance),
        );
      });
    }

    test('decodes data cut short as far as it goes', () {
      final whole = fixture('jpeg420.jpg');
      final image = decodeJpeg(
        Uint8List.sublistView(whole, 0, whole.length - 40),
      );
      expect((image.width, image.height), (37, 23));
      final expected = fixture('jpeg420.rgba');
      // The first row of MCUs is all there, the last not.
      expect(
        image.pixels.sublist(0, 37 * 16 * 4),
        expected.sublist(0, 37 * 16 * 4),
      );
      expect(image.pixels, isNot(expected));
    });

    test('steps over stray and fill bytes before a marker, and bytes '
        'after the data of a scan', () {
      final file = fixture('jpeg444.jpg');
      final at = _segment(file, 0xDB);
      final padded = Uint8List.fromList([
        ...file.sublist(0, at),
        0x00, 0x12, 0xFF, 0xFF, // a stray byte or two, fill
        ...file.sublist(at, file.length - 2),
        ...List.filled(8, 0x00), // after the scan's data
        ...file.sublist(file.length - 2),
      ]);
      expect(decodeJpeg(padded).pixels, fixture('jpeg444.rgba'));
    });

    test('steps over bytes before a restart marker', () {
      final file = fixture('jpeg_restart.jpg');
      var rst = _segment(file, 0xDA);
      while (!(file[rst] == 0xFF && file[rst + 1] == 0xD0)) {
        rst++;
      }
      final padded = Uint8List.fromList([
        ...file.sublist(0, rst),
        ...List.filled(8, 0x00),
        ...file.sublist(rst),
      ]);
      expect(decodeJpeg(padded).pixels, fixture('jpeg_restart.rgba'));
    });

    test('takes three components named R, G and B as RGB without an Adobe '
        'marker', () {
      final file = fixture('jpeg_rgb.jpg');
      final adobe = _segment(file, 0xEE);
      final length = file[adobe + 2] << 8 | file[adobe + 3];
      final named = Uint8List.fromList([
        ...file.sublist(0, adobe),
        ...file.sublist(adobe + 2 + length),
      ]);
      expect(_segment(named, 0xEE), -1);
      expect(decodeJpeg(named).pixels, fixture('jpeg_rgb.rgba'));
    });

    test('decodes data that ends at another marker where a restart marker '
        'should be as data cut short, its end grey', () {
      final file = fixture('jpeg_restart.jpg');
      // the data of the first interval, its last bytes and the restart
      // marker after them cut off
      final rst = _segment(file, 0xDA) + 200;
      final cut = Uint8List.sublistView(file, 0, rst);
      final ended = Uint8List.fromList([...cut, 0xFF, 0xD9]);
      final image = decodeJpeg(ended);
      expect((image.width, image.height), (37, 23));
      expect(image.pixels, decodeJpeg(cut).pixels);
      for (final shift in [16, 8, 0]) {
        expect(
          image.pixel(36, 22) >> shift & 0xFF,
          closeTo(128, 4),
          reason: 'the end grey',
        );
      }
      expect(image.pixels, isNot(fixture('jpeg_restart.rgba')));
    });

    test('rejects an image of more pixels than a decoder makes, of two '
        'components, or a scan of a component it has not', () {
      final file = fixture('jpeg444.jpg');
      final sof = _segment(file, 0xC0);
      final huge = Uint8List.fromList(file)
        ..setRange(sof + 5, sof + 9, [0xFF, 0xFF, 0xFF, 0xFF]);
      expect(
        () => decodeJpeg(huge),
        throwsA(
          isFormatException.having(
            (e) => e.message,
            'message',
            'JPEG of 65535 × 65535 pixels',
          ),
        ),
      );
      final two = Uint8List.fromList([
        0xFF, 0xD8, 0xFF, 0xC0, 0, 14, 8, 0, 16, 0, 16, 2, //
        1, 0x11, 0, 2, 0x11, 0, 0xFF, 0xD9,
      ]);
      expect(
        () => decodeJpeg(two),
        throwsA(
          isFormatException.having(
            (e) => e.message,
            'message',
            'JPEG of 2 components is not supported',
          ),
        ),
      );
      final sos = _segment(file, 0xDA);
      final stranger = Uint8List.fromList(file)..[sos + 5] = 9;
      expect(
        () => decodeJpeg(stranger),
        throwsA(
          isFormatException.having(
            (e) => e.message,
            'message',
            'JPEG scan of component 9',
          ),
        ),
      );
    });

    test('rejects the kinds of JPEG it does not read', () {
      List<int> frame(int marker, int precision) => [
        0xFF, 0xD8, 0xFF, marker, 0, 11, precision, 0, 16, 0, 16, 1, 1, //
        0x11, 0, 0xFF, 0xD9,
      ];
      for (final (marker, precision) in [(0xC3, 8), (0xC9, 8), (0xC1, 12)]) {
        expect(
          () => decodeJpeg(Uint8List.fromList(frame(marker, precision))),
          throwsA(isA<FormatException>()),
          reason: 'SOF ${marker.toRadixString(16)} of $precision bits',
        );
      }
    });

    group('refuses what would index outside its tables', () {
      Matcher formatError(String message) => throwsA(
        isFormatException.having((e) => e.message, 'message', message),
      );

      test('a Huffman table with more codes than its lengths hold', () {
        final file = fixture('jpeg444.jpg');
        final dht = _segment(file, 0xC4);
        final counts = dht + 5;
        final bad = Uint8List.fromList(file);
        // three codes of length 1 (two fit), the total unchanged
        var widest = counts + 1;
        for (var i = counts + 1; i < counts + 16; i++) {
          if (bad[i] > bad[widest]) {
            widest = i;
          }
        }
        expect(bad[counts], 0);
        expect(bad[widest], greaterThanOrEqualTo(3));
        bad[counts] = 3;
        bad[widest] -= 3;
        expect(
          () => decodeJpeg(bad),
          formatError('JPEG DHT with too many codes'),
        );
      });

      test('a DC table with a size above 16', () {
        final file = fixture('jpeg444.jpg');
        final dht = _segment(file, 0xC4);
        expect(file[dht + 4] >> 4, 0, reason: 'the first table is a DC one');
        final bad = Uint8List.fromList(file)..[dht + 21] = 17;
        expect(
          () => decodeJpeg(bad),
          formatError('JPEG DHT of a DC size above 16'),
        );
      });

      test('a progressive scan of a band past the 64 coefficients', () {
        final file = fixture('jpeg_progressive444.jpg');
        final scans = [
          for (var i = 0; i + 1 < file.length; i++)
            if (file[i] == 0xFF && file[i + 1] == 0xDA) i,
        ];
        final sos = scans[1];
        final count = file[sos + 4];
        final band = sos + 5 + count * 2;
        expect(file[band], greaterThan(0), reason: 'an AC scan');
        for (final (ss, se) in [(1, 255), (200, 255), (5, 4)]) {
          final bad = Uint8List.fromList(file)
            ..[band] = ss
            ..[band + 1] = se;
          expect(
            () => decodeJpeg(bad),
            throwsFormatException,
            reason: 'Ss $ss, Se $se',
          );
        }
      });
    });

    test('allows as many scans as it caps and refuses one more', () {
      final file = fixture('jpeg444.jpg');
      final sos = _segment(file, 0xDA);
      final scan = file.sublist(sos, file.length - 2);
      Uint8List withScans(int n) => Uint8List.fromList([
        ...file.sublist(0, sos),
        for (var i = 0; i < n; i++) ...scan,
        0xFF, 0xD9, //
      ]);
      expect(decodeJpeg(withScans(100)).pixels, hasLength(37 * 23 * 4));
      expect(
        () => decodeJpeg(withScans(101)),
        throwsA(
          isFormatException.having(
            (e) => e.message,
            'message',
            'JPEG of too many scans',
          ),
        ),
      );
    });

    test('rejects what is not a JPEG file', () {
      expect(
        () => decodeJpeg(Uint8List.fromList([0xFF, 0xD8])),
        throwsFormatException,
      );
      expect(
        () => decodeJpeg(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9])),
        throwsFormatException,
      );
    });

    test(
      'applies EXIF orientation 1 to 8 for both decodeJpeg and imageSize',
      () {
        final baseBytes = fixture('jpeg444.jpg');
        final base = decodeJpeg(baseBytes);
        expect((base.width, base.height), (37, 23));

        for (final little in [true, false]) {
          for (var orientation = 1; orientation <= 8; orientation++) {
            final oriented = _withExifOrientation(
              baseBytes,
              orientation,
              littleEndian: little,
            );
            final size = imageSize(oriented);
            final decoded = decodeJpeg(oriented);
            final swapped = orientation >= 5;
            expect(
              (size.width, size.height),
              swapped ? (23, 37) : (37, 23),
              reason: 'size little=$little orientation=$orientation',
            );
            expect(
              (decoded.width, decoded.height),
              (size.width, size.height),
              reason: 'decoded size little=$little orientation=$orientation',
            );
            // Map top-left corner (0, 0) back to source pixel
            final (sx, sy) = switch (orientation) {
              1 => (0, 0),
              2 => (36, 0),
              3 => (36, 22),
              4 => (0, 22),
              5 => (0, 0),
              6 => (0, 22),
              7 => (36, 22),
              8 => (36, 0),
              _ => (0, 0),
            };
            expect(
              decoded.pixel(0, 0),
              base.pixel(sx, sy),
              reason: 'top-left corner little=$little orientation=$orientation',
            );
            // Bottom-right corner (outW - 1, outH - 1)
            final (bsx, bsy) = switch (orientation) {
              1 => (36, 22),
              2 => (0, 22),
              3 => (0, 0),
              4 => (36, 0),
              5 => (36, 22),
              6 => (36, 0),
              7 => (0, 0),
              8 => (0, 22),
              _ => (36, 22),
            };
            expect(
              decoded.pixel(decoded.width - 1, decoded.height - 1),
              base.pixel(bsx, bsy),
              reason: 'bottom-right little=$little orientation=$orientation',
            );
          }
        }

        // Malformed/short EXIF APP1 is ignored safely without crashing.
        final badApp1 = Uint8List.fromList([
          0xFF,
          0xD8,
          0xFF,
          0xE1,
          0x00,
          0x08,
          0x45,
          0x78,
          0x69,
          0x66,
          0x00,
          0x00,
          ...baseBytes.sublist(2),
        ]);
        expect(decodeJpeg(badApp1).pixels, base.pixels);
      },
    );
  });
}

Uint8List _withExifOrientation(
  Uint8List jpeg,
  int orientation, {
  required bool littleEndian,
}) {
  final endian = littleEndian ? Endian.little : Endian.big;
  final segment = ByteData(32)
    // FF E1 + length (30, includes length field)
    ..setUint16(0, 0xFFE1)
    ..setUint16(2, 30)
    // "Exif\0\0"
    ..setUint8(4, 0x45)
    ..setUint8(5, 0x78)
    ..setUint8(6, 0x69)
    ..setUint8(7, 0x66)
    ..setUint8(8, 0x00)
    ..setUint8(9, 0x00)
    // TIFF header at +10 ("II" or "MM", 42, IFD0 offset = 8)
    ..setUint8(10, littleEndian ? 0x49 : 0x4D)
    ..setUint8(11, littleEndian ? 0x49 : 0x4D)
    ..setUint16(12, 42, endian)
    ..setUint32(14, 8, endian)
    // IFD0 at +18: 1 entry, tag 0x0112, type 3 (SHORT), count 1, value
    ..setUint16(18, 1, endian)
    ..setUint16(20, 0x0112, endian)
    ..setUint16(22, 3, endian)
    ..setUint32(24, 1, endian)
    ..setUint16(28, orientation, endian)
    ..setUint16(30, 0, endian);
  return Uint8List.fromList([
    0xFF,
    0xD8,
    ...segment.buffer.asUint8List(),
    ...jpeg.sublist(2),
  ]);
}

/// Where the first segment of [marker] starts in the JPEG file [bytes],
/// its 0xFF: the segments before the first scan stepped over by their
/// lengths; -1 where there is none.
int _segment(Uint8List bytes, int marker) {
  var pos = 2;
  while (pos + 3 < bytes.length && bytes[pos] == 0xFF) {
    if (bytes[pos + 1] == marker) {
      return pos;
    }
    if (bytes[pos + 1] == 0xDA) {
      break;
    }
    pos += 2 + (bytes[pos + 2] << 8 | bytes[pos + 3]);
  }
  return -1;
}

int _maxDifference(Uint8List a, Uint8List b) {
  expect(a.length, b.length);
  var max = 0;
  for (var i = 0; i < a.length; i++) {
    final d = (a[i] - b[i]).abs();
    if (d > max) {
      max = d;
    }
  }
  return max;
}
