import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_rich/image.dart';
import 'package:twk_rich/src/image/limits.dart';
import 'package:twk_rich/src/image/webp.dart' show webpHasFrames;

import 'fixtures.dart';

/// The lossless stills among the fixtures: `webp_<name>.webp` with the
/// pixels dwebp decodes it to, `.rgba`, beside it (tool/image/webp_fixtures.py).
List<String> _stills() => [
  for (final name in fixtureNames('webp'))
    if (File('test/image/fixtures/$name.rgba').existsSync()) name,
];

/// The animations among them, with `.frames`: libwebp's animation decoder.
List<String> _animations() => [
  for (final name in fixtureNames('webp'))
    if (File('test/image/fixtures/$name.frames').existsSync()) name,
];

/// The lossy images with an `ALPH` chunk, and the `.alpha` plane dwebp
/// decodes them to.
List<String> _alphas() => [
  for (final name in fixtureNames('webp'))
    if (File('test/image/fixtures/$name.alpha').existsSync()) name,
];

void main() {
  group('decodeWebp stills', () {
    final stills = _stills();
    test('has fixtures', () => expect(stills.length, greaterThanOrEqualTo(30)));
    for (final name in stills) {
      test('decodes $name as dwebp does', () {
        final bytes = fixture('$name.webp');
        final expected = fixture('$name.rgba');
        final image = decodeWebp(bytes);
        expect(image.frameCount, 1);
        final bitmap = image.bitmapAt(0);
        expect(bitmap.width * bitmap.height * 4, expected.length);
        expect(bitmap.pixels, expected);
        final size = imageSize(bytes);
        expect((size.width, size.height), (bitmap.width, bitmap.height));
        expect(decodeImage(bytes).pixels, expected);
      });
    }

    test('turns an image as its EXIF orientation says, bare TIFF or with '
        'the JPEG prefix, and gives the size so', () {
      final plain = decodeWebp(fixture('webp_exif1.webp')).bitmapAt(0);
      expect((plain.width, plain.height), (40, 30));
      for (final o in [5, 6, 7, 8]) {
        final bytes = fixture('webp_exif$o.webp');
        final image = decodeWebp(bytes).bitmapAt(0);
        expect((image.width, image.height), (30, 40), reason: 'turned $o');
        final size = imageSize(bytes);
        expect((size.width, size.height), (30, 40));
      }
      for (final o in [2, 3]) {
        final image = decodeWebp(fixture('webp_exif$o.webp')).bitmapAt(0);
        expect((image.width, image.height), (40, 30));
      }
    });

    test('refuses a VP8X canvas that its image does not fill', () {
      final file = fixture('webp_exif6.webp');
      expect(String.fromCharCodes(file.sublist(12, 16)), 'VP8X');
      final bad = Uint8List.fromList(file)..[24] = 0x20; // canvas width
      expect(() => decodeWebp(bad), throwsFormatException);
    });
  });

  group('decodeWebp animations', () {
    for (final name in _animations()) {
      test('composes $name as libwebp does', () {
        final expected = fixture('$name.frames');
        final data = ByteData.sublistView(expected);
        final width = data.getUint32(0, Endian.little);
        final height = data.getUint32(4, Endian.little);
        final image = decodeWebp(fixture('$name.webp'));
        expect((image.width, image.height), (width, height));
        expect(image.loops, data.getUint32(8, Endian.little));
        expect(image.frameCount, data.getUint32(12, Endian.little));
        var at = 16;
        for (var i = 0; i < image.frameCount; i++) {
          expect(
            image.delays[i].inMilliseconds,
            data.getUint32(at, Endian.little),
            reason: 'delay of frame $i',
          );
          final size = width * height * 4;
          expect(
            image.bitmapAt(i).pixels,
            expected.sublist(at + 4, at + 4 + size),
            reason: 'pixels of frame $i',
          );
          at += 4 + size;
        }
      });
    }

    test('composes the frames again from the first after a jump back, with a '
        'window of one frame', () {
      final name = _animations().firstWhere((n) => n.contains('blend'));
      final reference = decodeWebp(fixture('$name.webp'));
      final small = decodeWebp(fixture('$name.webp'), windowBytes: 1);
      final last = reference.frameCount - 1;
      expect(small.bitmapAt(last).pixels, reference.bitmapAt(last).pixels);
      expect(small.bitmapAt(1).pixels, reference.bitmapAt(1).pixels);
      expect(small.keptFrames, 1);
    });

    test('is routed by decodeAnimation, and decodeImage gives its first '
        'frame', () {
      final bytes = fixture('webp_anim_rects.webp');
      expect(ImageFormat.of(bytes), ImageFormat.webp);
      final image = decodeAnimation(bytes);
      expect(image.isAnimated, isTrue);
      expect(decodeImage(bytes).pixels, image.bitmapAt(0).pixels);
      final size = imageSize(bytes);
      expect((size.width, size.height), (image.width, image.height));
    });

    test("refuses a VP8L chunk after an ALPH chunk in a frame, as libwebp's "
        'demuxer does (tool/image/webp_fixtures.py checks it with Pillow)', () {
      final bytes = fixture('webp_anim_alph_vp8l.webp');
      expect(() => decodeWebp(bytes), throwsFormatException);
      expect(() => decodeAnimation(bytes), throwsFormatException);
      expect(webpHasFrames(bytes, 2), isFalse);
    });
  });

  group('decodeWebpAlpha', () {
    for (final name in _alphas()) {
      test('decodes the ALPH chunk of $name as dwebp does', () {
        final file = fixture('$name.webp');
        final chunk = _chunk(file, 'ALPH')!;
        final vp8 = _chunk(file, 'VP8 ')!;
        final width = (vp8[6] | vp8[7] << 8) & 0x3fff;
        final height = (vp8[8] | vp8[9] << 8) & 0x3fff;
        final alpha = decodeWebpAlpha(chunk, width, height);
        expect(alpha, fixture('$name.alpha'));
        final size = imageSize(file);
        expect((size.width, size.height), (width, height));
      });
    }

    test('refuses an unknown compression, raw data cut short, and data that '
        'is no stream', () {
      final good = Uint8List.fromList(
        _chunk(fixture('webp_alph_raw.webp'), 'ALPH')!,
      );
      expect(
        () => decodeWebpAlpha(Uint8List.fromList([2, ...good.skip(1)]), 45, 30),
        throwsFormatException,
      );
      expect(
        () => decodeWebpAlpha(Uint8List.sublistView(good, 0, 100), 45, 30),
        throwsFormatException,
      );
      expect(
        () => decodeWebpAlpha(Uint8List.fromList([1, 0xff, 0xff]), 45, 30),
        throwsFormatException,
      );
      expect(
        () => decodeWebpAlpha(Uint8List(0), 45, 30),
        throwsFormatException,
      );
    });
  });

  group('limits', () {
    test('a canvas of 2^24 × 2^24 pixels is refused before anything is '
        'made', () {
      final file = _riff([
        _vp8x(flags: 0, width: 1 << 24, height: 1 << 24),
        ('VP8L', _vp8lHeader(1, 1)),
      ]);
      expect(
        () => decodeWebp(file),
        throwsA(
          isFormatException.having(
            (e) => e.message,
            'message',
            contains('canvas of 16777216 × 16777216'),
          ),
        ),
      );
      expect(() => imageSize(file), throwsFormatException);
    });

    test('the canvas of an animation is capped at $maxAnimationPixels '
        'pixels, that of a still image at $maxImagePixels', () {
      final animated = _riff([
        _vp8x(flags: 2, width: 4000, height: 4000),
        ('ANIM', Uint8List(6)),
      ]);
      expect(() => decodeWebp(animated), throwsFormatException);
      final still = _riff([
        _vp8x(flags: 0, width: 1 << 15, height: 1 << 14),
        ('VP8L', _vp8lHeader(1, 1)),
      ]);
      expect(() => decodeWebp(still), throwsFormatException);
    });

    test('a frame is outside its canvas once its offsets are doubled', () {
      Uint8List frame(int x) => _riff([
        _vp8x(flags: 2, width: 10, height: 10),
        ('ANIM', Uint8List(6)),
        ('ANMF', _anmf(x: x, y: 0, width: 4, height: 4)),
      ]);
      // x = 3 units are 6 pixels: 6 + 4 = 10 fits; 4 units are 8: it does not
      expect(
        () => decodeWebp(frame(4)),
        throwsA(
          isFormatException.having(
            (e) => e.message,
            'message',
            contains('outside its canvas'),
          ),
        ),
      );
      expect(decodeWebp(frame(3)).bitmapAt(0).width, 10);
    });

    test('more than $maxWebpChunks chunks are refused', () {
      final chunks = <(String, Uint8List)>[
        _vp8x(flags: 0, width: 1, height: 1),
        for (var i = 0; i < maxWebpChunks + 1; i++) ('JUNK', Uint8List(0)),
        ('VP8L', _vp8lHeader(1, 1)),
      ];
      expect(
        () => decodeWebp(_riff(chunks)),
        throwsA(
          isFormatException.having(
            (e) => e.message,
            'message',
            contains('too many chunks'),
          ),
        ),
      );
    });

    test('a file whose RIFF size or chunk size runs past its end is cut '
        'short', () {
      final file = fixture('webp_photo.webp');
      expect(
        () => decodeWebp(Uint8List.sublistView(file, 0, 40)),
        throwsFormatException,
      );
      final chunk = Uint8List.fromList(file)..[16] += 8;
      expect(() => decodeWebp(chunk), throwsFormatException);
      expect(() => decodeWebp(Uint8List(5)), throwsFormatException);
    });
  });

  group('VP8L streams that must be refused', () {
    test('a meta Huffman image of 65536 groups is refused at once', () {
      final w = _Bits()
        ..write(0, 1) // no transform
        ..write(0, 1) // no color cache
        ..write(1, 1) // meta Huffman image
        ..write(0, 3); // of 4 × 4 pixel blocks
      _metaImage(w, red: 0xff, green: 0xff);
      expect(
        () => decodeWebp(_still(w, 8, 8)),
        throwsA(
          isFormatException.having(
            (e) => e.message,
            'message',
            contains('65536 Huffman groups'),
          ),
        ),
      );
    });

    test('groups whose tables together pass 16 MiB are refused', () {
      final w = _Bits()
        ..write(0, 1)
        ..write(0, 1)
        ..write(1, 1)
        ..write(0, 3);
      _metaImage(w, red: 0x0f, green: 0xa0); // group 4000
      for (var g = 0; g < 4001; g++) {
        for (var c = 0; c < 5; c++) {
          w.simpleCode([1, 2]);
        }
      }
      expect(
        () => decodeWebp(_still(w, 8, 8)),
        throwsA(
          isFormatException.having(
            (e) => e.message,
            'message',
            contains('tables too large'),
          ),
        ),
      );
    });

    test('16384 groups are read, and data that ends first is cut short', () {
      final w = _Bits()
        ..write(0, 1)
        ..write(0, 1)
        ..write(1, 1)
        ..write(0, 3);
      _metaImage(w, red: 0x3f, green: 0xff); // group 16383
      for (var g = 0; g < 100; g++) {
        for (var c = 0; c < 5; c++) {
          w.simpleCode([0]);
        }
      }
      expect(
        () => decodeWebp(_still(w, 8, 8)),
        throwsA(
          isFormatException.having(
            (e) => e.message,
            'message',
            contains('cut short'),
          ),
        ),
      );
    });

    for (final (name, lengths, message) in [
      ('over-subscribed', [1, 1, 1], 'over-subscribed'),
      ('incomplete', [2, 2], 'incomplete'),
      ('incomplete by one', [1, 2], 'incomplete'),
      ('empty', <int>[], 'without symbols'),
    ]) {
      test('a $name prefix code (the Kraft sum is not 1) is refused', () {
        final w = _Bits()
          ..write(0, 1)
          ..write(0, 1)
          ..write(0, 1)
          ..simpleCode([0]) // green
          ..normalCode(lengths, 256); // red
        expect(
          () => decodeWebp(_still(w, 4, 4)),
          throwsA(
            isFormatException.having(
              (e) => e.message,
              'message',
              contains(message),
            ),
          ),
        );
      });
    }

    test('a code of exactly one symbol of any length reads no bits, a '
        'complete one decodes', () {
      // red: one symbol of length 3, a single symbol; the rest simple
      final w = _Bits()
        ..write(0, 1)
        ..write(0, 1)
        ..write(0, 1)
        ..simpleCode([7]) // green 7
        ..normalCode([0, 0, 3], 256) // red 2, without bits
        ..simpleCode([5]) // blue
        ..simpleCode([255]) // alpha
        ..simpleCode([0]); // distance
      final image = decodeWebp(_still(w, 3, 2)).bitmapAt(0);
      expect(image.pixels, [
        for (var i = 0; i < 6; i++) ...[2, 7, 5, 255],
      ]);
    });

    test('a copy from before the image, or past its end, is refused; one at '
        'distance 0 reads as distance 1', () {
      // green: 256 (a length) and 3, one bit each; distance: symbol 3
      Uint8List stream(List<int> bits) {
        final w = _Bits()
          ..write(0, 1)
          ..write(0, 1)
          ..write(0, 1)
          ..normalCode([
            for (var i = 0; i < 257; i++)
              if (i == 3 || i == 256) 1 else 0,
          ], 280)
          ..simpleCode([0])
          ..simpleCode([0])
          ..simpleCode([255])
          ..simpleCode([3]); // distance code 4, the pixel above-right
        for (final b in bits) {
          w.write(b, 1);
        }
        return _still(w, 1, 4);
      }

      // a copy of 1 (symbol 256, distance code 4, no extra bits) first
      expect(
        () => decodeWebp(stream([1])),
        throwsA(
          isFormatException.having(
            (e) => e.message,
            'message',
            contains('before'),
          ),
        ),
      );
      // a pixel, then a copy of 1: distance code 4 is (-1, 1) = 0 in a
      // width of 1, which is read as 1; pixels left are filled by literals
      final image = decodeWebp(stream([0, 1, 0, 0])).bitmapAt(0);
      expect(image.pixels, [
        for (var i = 0; i < 4; i++) ...[0, 3, 0, 255],
      ]);
    });

    test('the predictor of mode 13 halves a difference towards zero', () {
      // every pixel's residual is the same; the predictor is 13 for all
      final w = _Bits()
        ..write(1, 1) // a transform
        ..write(0, 2) // the predictor
        ..write(0, 3) // in blocks of 4 × 4
        ..write(0, 1) // its image has no color cache
        ..simpleCode([13]) // green, the mode
        ..simpleCode([0])
        ..simpleCode([0])
        ..simpleCode([0])
        ..simpleCode([0])
        ..write(0, 1) // no more transforms
        ..write(0, 1) // no color cache
        ..write(0, 1) // no meta Huffman image
        ..simpleCode([200]) // green
        ..simpleCode([10]) // red
        ..simpleCode([77]) // blue
        ..simpleCode([3]) // alpha
        ..simpleCode([0]);
      // computed from the spec's formula with C's division
      expect(decodeWebp(_still(w, 4, 3)).bitmapAt(0).pixels, [
        10, 200, 77, 2, 20, 144, 154, 5, 30, 88, 231, 8, 40, 32, 52, 11, //
        20, 144, 154, 5, 35, 60, 13, 9, 48, 239, 183, 12, 61, 102, 137, 15, //
        30, 88, 231, 8, 48, 239, 183, 12, 64, 199, 76, 16, 79, 50, 145, 19,
      ]);
    });

    test('a stream cut short is refused, not read past its end', () {
      final file = fixture('webp_mixed.webp');
      for (final cut in [25, 40, 100, 400, file.length - 3]) {
        final part = Uint8List.fromList(file.sublist(0, cut));
        // the RIFF and chunk sizes are in step with the cut
        ByteData.sublistView(part)
          ..setUint32(4, cut - 8, Endian.little)
          ..setUint32(16, cut - 20, Endian.little);
        expect(() => decodeWebp(part), throwsFormatException, reason: '$cut');
      }
    });
  });

  group('a corpus of mutated files', () {
    // each file with what dwebp makes of it: its pixels' hash, or a refusal
    final lines = File('test/image/fixtures/webp_mutants.txt')
        .readAsLinesSync()
        .where((l) => l.isNotEmpty)
        .toList();
    test('has files', () => expect(lines.length, greaterThan(300)));

    test('every one decodes as dwebp decodes it, or is refused as it is', () {
      final differences = <String>[];
      for (final (i, line) in lines.indexed) {
        final parts = line.split(' ');
        final bytes = base64Decode(parts[0]);
        Bitmap? image;
        try {
          image = decodeWebp(bytes).bitmapAt(0);
        } on FormatException {
          image = null;
        }
        if (parts[1] == 'err') {
          if (image != null) {
            differences.add('#$i: dwebp refuses it, decoded');
          }
        } else if (image == null) {
          differences.add('#$i: dwebp decodes it, refused');
        } else if (image.width != int.parse(parts[2]) ||
            image.height != int.parse(parts[3]) ||
            _fnv32(image.pixels) != int.parse(parts[4], radix: 16)) {
          differences.add('#$i: pixels differ');
        }
      }
      expect(differences, isEmpty);
    });
  });

  group('fuzzing', () {
    test('mutated, cut and extended fixtures are decoded or refused with a '
        'FormatException, never another error', () {
      final random = Random(0x57e8);
      final files = [
        for (final name in _stills())
          if (fixture('$name.webp').length < 12000) fixture('$name.webp'),
        for (final name in _animations()) fixture('$name.webp'),
        for (final name in _alphas()) fixture('$name.webp'),
      ];
      var decoded = 0;
      var refused = 0;
      for (var i = 0; i < 1500; i++) {
        final data = Uint8List.fromList(files[random.nextInt(files.length)]);
        var mutant = data;
        switch (random.nextInt(5)) {
          case 0:
            mutant = Uint8List.sublistView(
              data,
              0,
              random.nextInt(data.length),
            );
          case 1:
            for (var k = random.nextInt(4); k >= 0; k--) {
              data[random.nextInt(data.length)] ^= 1 << random.nextInt(8);
            }
          case 2:
            for (var k = random.nextInt(4); k >= 0; k--) {
              data[random.nextInt(data.length)] = random.nextInt(256);
            }
          case 3:
            // in the headers and the first codes, with the sizes kept right
            for (var k = random.nextInt(3); k >= 0; k--) {
              data[12 + random.nextInt(min(60, data.length - 12))] ^=
                  1 << random.nextInt(8);
            }
          case 4:
            mutant = Uint8List.fromList([
              ...data,
              ...List.generate(random.nextInt(40), (_) => random.nextInt(256)),
            ]);
        }
        if (mutant.length >= 16 && random.nextBool()) {
          // RIFF size in step, so that the chunks are what is wrong
          mutant = Uint8List.fromList(mutant);
          ByteData.sublistView(
            mutant,
          ).setUint32(4, mutant.length - 8, Endian.little);
        }
        try {
          final image = decodeWebp(mutant, windowBytes: 1 << 20);
          for (var f = 0; f < min(image.frameCount, 4); f++) {
            image.bitmapAt(f);
          }
          decoded++;
        } on FormatException {
          refused++;
        }
        try {
          imageSize(mutant);
        } on FormatException {
          // fine
        }
      }
      expect(decoded, greaterThan(50));
      expect(refused, greaterThan(300));
    });
  });
}

int _fnv32(Uint8List data) {
  var h = 2166136261;
  for (final b in data) {
    h = ((h ^ b) * 16777619) & 0xffffffff;
  }
  return h;
}

/// The payload of the first chunk [kind] of the RIFF file [file].
Uint8List? _chunk(Uint8List file, String kind) {
  var pos = 12;
  final data = ByteData.sublistView(file);
  while (pos + 8 <= file.length) {
    final size = data.getUint32(pos + 4, Endian.little);
    if (String.fromCharCodes(file.sublist(pos, pos + 4)) == kind) {
      return Uint8List.sublistView(file, pos + 8, pos + 8 + size);
    }
    pos += 8 + size + (size & 1);
  }
  return null;
}

Uint8List _riff(List<(String, Uint8List)> chunks) {
  final out = BytesBuilder()..add(ascii.encode('WEBP'));
  for (final (kind, payload) in chunks) {
    final size = ByteData(4)..setUint32(0, payload.length, Endian.little);
    out
      ..add(ascii.encode(kind))
      ..add(size.buffer.asUint8List())
      ..add(payload);
    if (payload.length.isOdd) {
      out.addByte(0);
    }
  }
  final body = out.toBytes();
  final head = ByteData(8)..setUint32(4, body.length, Endian.little);
  final bytes = head.buffer.asUint8List()..setRange(0, 4, ascii.encode('RIFF'));
  return Uint8List.fromList([...bytes, ...body]);
}

(String, Uint8List) _vp8x({
  required int flags,
  required int width,
  required int height,
}) {
  final b = Uint8List(10)..[0] = flags;
  for (var i = 0; i < 3; i++) {
    b[4 + i] = (width - 1) >> 8 * i & 0xff;
    b[7 + i] = (height - 1) >> 8 * i & 0xff;
  }
  return ('VP8X', b);
}

Uint8List _anmf({
  required int x,
  required int y,
  required int width,
  required int height,
}) {
  final b = Uint8List(16);
  void u24(int at, int v) {
    for (var i = 0; i < 3; i++) {
      b[at + i] = v >> 8 * i & 0xff;
    }
  }

  u24(0, x);
  u24(3, y);
  u24(6, width - 1);
  u24(9, height - 1);
  return Uint8List.fromList([
    ...b,
    ...(() {
      final w = _Bits()
        ..write(0, 1)
        ..write(0, 1)
        ..write(0, 1)
        ..simpleCode([0])
        ..simpleCode([0])
        ..simpleCode([0])
        ..simpleCode([255])
        ..simpleCode([0]);
      final chunk = _vp8lChunk(width, height, w);
      return [
        ...ascii.encode('VP8L'),
        chunk.length & 0xff,
        chunk.length >> 8 & 0xff,
        0,
        0,
        ...chunk,
        if (chunk.length.isOdd) 0,
      ];
    })(),
  ]);
}

Uint8List _vp8lHeader(int width, int height) {
  final bits = (width - 1) | (height - 1) << 14;
  return Uint8List.fromList([
    0x2f,
    bits & 0xff,
    bits >> 8 & 0xff,
    bits >> 16 & 0xff,
    bits >> 24 & 0xff,
  ]);
}

Uint8List _vp8lChunk(int width, int height, _Bits body) =>
    Uint8List.fromList([..._vp8lHeader(width, height), ...body.finish()]);

Uint8List _still(_Bits body, int width, int height) =>
    _riff([('VP8L', _vp8lChunk(width, height, body))]);

/// The meta Huffman image of one pixel, red and green as given, whose
/// codes take no bits.
void _metaImage(_Bits w, {required int red, required int green}) {
  w
    ..write(0, 1) // no color cache
    ..simpleCode([green])
    ..simpleCode([red])
    ..simpleCode([0])
    ..simpleCode([0])
    ..simpleCode([0]);
}

/// A writer of the bits of a VP8L stream, least significant first.
final class _Bits {
  final _bytes = <int>[];
  var _acc = 0;
  var _n = 0;

  void write(int value, int count) {
    for (var i = 0; i < count; i++) {
      _acc |= (value >> i & 1) << _n++;
      if (_n == 8) {
        _bytes.add(_acc);
        _acc = 0;
        _n = 0;
      }
    }
  }

  /// A code of one or two symbols (simple code).
  void simpleCode(List<int> symbols) {
    write(1, 1);
    write(symbols.length - 1, 1);
    if (symbols[0] < 2) {
      write(0, 1);
      write(symbols[0], 1);
    } else {
      write(1, 1);
      write(symbols[0], 8);
    }
    if (symbols.length == 2) {
      write(symbols[1], 8);
    }
  }

  /// A code whose lengths are [lengths] (the rest of an alphabet of
  /// [alphabet] symbols 0), the lengths written with a code of 4 bits for
  /// each of the symbols 0 to 15.
  void normalCode(List<int> lengths, int alphabet) {
    write(0, 1);
    write(15, 4); // 19 lengths of the length code
    const order = [
      17,
      18,
      0,
      1,
      2,
      3,
      4,
      5,
      16,
      6,
      7,
      8,
      9,
      10,
      11,
      12,
      13,
      14,
      15,
    ];
    for (final s in order) {
      write(s <= 15 ? 4 : 0, 3);
    }
    write(0, 1); // all the symbols
    for (var i = 0; i < alphabet; i++) {
      final length = i < lengths.length ? lengths[i] : 0;
      for (var b = 3; b >= 0; b--) {
        write(length >> b & 1, 1);
      }
    }
  }

  Uint8List finish() {
    final out = [..._bytes];
    if (_n > 0) {
      out.add(_acc);
    }
    return Uint8List.fromList(out);
  }
}
