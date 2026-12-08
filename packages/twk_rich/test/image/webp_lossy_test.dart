import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_rich/image.dart';
import 'package:twk_rich/src/image/limits.dart';
import 'package:twk_rich/src/image/webp.dart' show webpHasFrames;

import 'fixtures.dart';

/// The lossy fixtures (`webp_lossy_<name>.webp`, tool/image/webp_encode.c
/// through tool/image/webp_fixtures.py) with the pixels dwebp decodes them
/// to, `.rgba`, and the lossy images with an `ALPH` chunk.
List<String> _lossy() => [
  for (final name in fixtureNames('webp'))
    if ((name.startsWith('webp_lossy_') || name.startsWith('webp_alph_')) &&
        File('test/image/fixtures/$name.rgba').existsSync())
      name,
];

int _fnv32(Uint8List data) {
  var h = 2166136261;
  for (final b in data) {
    h = ((h ^ b) * 16777619) & 0xffffffff;
  }
  return h;
}

/// A RIFF file of one `VP8 ` chunk of [payload].
Uint8List _vp8File(List<int> payload) {
  final out = BytesBuilder()
    ..add(ascii.encode('RIFF'))
    ..add(
      (ByteData(4)..setUint32(
            0,
            12 + payload.length + (payload.length & 1),
            Endian.little,
          ))
          .buffer
          .asUint8List(),
    )
    ..add(ascii.encode('WEBPVP8 '))
    ..add(
      (ByteData(
        4,
      )..setUint32(0, payload.length, Endian.little)).buffer.asUint8List(),
    )
    ..add(payload);
  if (payload.length.isOdd) {
    out.addByte(0);
  }
  return out.toBytes();
}

/// The frame tag and header of a key frame of [width] × [height] whose
/// first partition is [first] bytes of [fill], then [rest].
List<int> _frame(
  int width,
  int height, {
  int first = 4,
  int fill = 0,
  List<int> rest = const [],
  int profile = 0,
  bool show = true,
  bool key = true,
}) {
  final tag = (key ? 0 : 1) | profile << 1 | (show ? 1 : 0) << 4 | first << 5;
  return [
    tag & 0xff,
    tag >> 8 & 0xff,
    tag >> 16 & 0xff,
    0x9d,
    0x01,
    0x2a,
    width & 0xff,
    width >> 8,
    height & 0xff,
    height >> 8,
    ...List.filled(first, fill),
    ...rest,
  ];
}

void main() {
  group('decodeWebp lossy', () {
    final names = _lossy();
    test('has fixtures', () => expect(names.length, greaterThanOrEqualTo(40)));

    for (final name in names) {
      test('decodes $name to the pixels dwebp decodes', () {
        final bytes = fixture('$name.webp');
        final expected = fixture('$name.rgba');
        final bitmap = decodeWebp(bytes).bitmapAt(0);
        expect(bitmap.width * bitmap.height * 4, expected.length);
        expect(bitmap.pixels, expected);
        final size = imageSize(bytes);
        expect((size.width, size.height), (bitmap.width, bitmap.height));
        expect(decodeImage(bytes).pixels, expected);
      });
    }

    test('an image with alpha has the plane of its ALPH chunk', () {
      final bitmap = decodeWebp(fixture('webp_lossy_alpha.webp')).bitmapAt(0);
      final alphas = {
        for (var i = 3; i < bitmap.pixels.length; i += 4) bitmap.pixels[i],
      };
      expect(alphas.length, greaterThan(20));
      final opaque = decodeWebp(fixture('webp_lossy_photo.webp')).bitmapAt(0);
      expect(
        {
          for (var i = 3; i < opaque.pixels.length; i += 4) opaque.pixels[i],
        },
        {255},
      );
    });

    test('the pool decodes a lossy file as the plain call does', () {
      final bytes = fixture('webp_lossy_edges.webp');
      expect(webpHasFrames(bytes, 1), isFalse);
      expect(
        decodeImage(bytes).pixels,
        decodeWebp(bytes).bitmapAt(0).pixels,
      );
    });
  });

  group('lossy frames of an animation', () {
    test('are composed as libwebp composes them', () {
      final bytes = fixture('webp_lossy_anim.webp');
      final expected = ByteData.sublistView(fixture('webp_lossy_anim.frames'));
      final image = decodeWebp(bytes);
      expect(image.width, expected.getUint32(0, Endian.little));
      expect(image.height, expected.getUint32(4, Endian.little));
      expect(image.frameCount, expected.getUint32(12, Endian.little));
      expect(webpHasFrames(bytes, 4), isTrue);
      var at = 16;
      final size = image.width * image.height * 4;
      for (var f = 0; f < image.frameCount; f++) {
        at += 4;
        expect(
          image.bitmapAt(f).pixels,
          Uint8List.sublistView(
            fixture('webp_lossy_anim.frames'),
            at,
            at + size,
          ),
          reason: 'frame $f',
        );
        at += size;
      }
    });
  });

  group('malformed lossy frames', () {
    void refused(List<int> payload, String reason) {
      expect(
        () => decodeWebp(_vp8File(payload)),
        throwsFormatException,
        reason: reason,
      );
    }

    test('a header that is not a displayable key frame', () {
      refused(_frame(16, 16, key: false), 'not a key frame');
      refused(_frame(16, 16, show: false), 'not displayable');
      refused(_frame(16, 16, profile: 4), 'profile 4');
      refused(_frame(0, 16), 'no width');
      refused(_frame(16, 0), 'no height');
      refused([0x10, 0, 0, 0x9d, 0x01, 0x2b, 16, 0, 16, 0], 'start code');
      refused([0x10, 0, 0, 0x9d, 0x01], 'cut short');
      refused([], 'empty');
    });

    test('a first partition longer than the chunk', () {
      refused(_frame(16, 16, first: 200).sublist(0, 60), 'cut short');
      final payload = _frame(16, 16)..addAll([1, 2, 3]);
      // the partition length is as long as the whole chunk
      final long = List<int>.of(payload);
      final tag = payload.length << 5 | 0x10;
      long[0] = tag & 0xff;
      long[1] = tag >> 8 & 0xff;
      long[2] = tag >> 16 & 0xff;
      refused(long, 'the partition is the chunk');
    });

    test('a first partition of no data, or too little', () {
      refused(_frame(16, 16, first: 0), 'no first partition');
      refused(_frame(16, 16, first: 1), 'a byte of header');
    });

    test('partitions that are not there, or cut short, or too many', () {
      // zeros: no segments, no filter, 1 partition, ... and no tokens
      refused(_frame(32, 32, first: 30), 'no token partition');
      refused(_frame(32, 32, first: 30, rest: [0]), 'one byte of tokens');
    });

    test('a size that asks for more than a decoder makes is refused before '
        'the memory for it', () {
      // 16383 × 16383 is 2^28 - 2^15 + 1 pixels: no data to fill them
      refused(_frame(16383, 16383), 'a huge frame without data');
      refused(
        _frame(16383, 16383, first: 40, rest: List.filled(40, 1)),
        'a huge frame with little data',
      );
      // a still of a size over the limit is refused by the size, not the data
      expect(
        () => decodeWebp(_vp8File(_frame(16383, 16383))),
        throwsA(isA<FormatException>()),
      );
      expect(maxAnimationPixels, lessThan(16383 * 16383));
    });

    test('a VP8X canvas of another size than its image', () {
      final good = fixture('webp_lossy_size_17x17.webp');
      final vp8 = _chunkOf(good, 'VP8 ');
      for (final (w, h) in [(18, 17), (17, 18), (1 << 24, 1 << 24), (1, 1)]) {
        final x = BytesBuilder()
          ..add([0, 0, 0, 0])
          ..add([(w - 1) & 0xff, (w - 1) >> 8 & 0xff, (w - 1) >> 16 & 0xff])
          ..add([(h - 1) & 0xff, (h - 1) >> 8 & 0xff, (h - 1) >> 16 & 0xff]);
        final file = _riff([('VP8X', x.toBytes()), ('VP8 ', vp8)]);
        expect(
          () => decodeWebp(file),
          throwsFormatException,
          reason: '$w x $h',
        );
        expect(
          () => imageSize(file),
          anyOf(throwsFormatException, returnsNormally),
        );
      }
    });

    test('truncated at every length from the headers to the end', () {
      final file = fixture('webp_lossy_edges.webp');
      var decoded = 0;
      for (var cut = 12; cut < file.length; cut += 1 + cut ~/ 40) {
        final part = Uint8List.fromList(file.sublist(0, cut));
        if (cut >= 20) {
          ByteData.sublistView(part)
            ..setUint32(4, cut - 8, Endian.little)
            ..setUint32(16, cut - 20, Endian.little);
        }
        try {
          decodeWebp(part);
          decoded++;
        } on FormatException {
          // refused
        }
      }
      // a few last bytes of the last partition may be missing and zeros read
      // in their place, as libwebp's reader does only at the end of a row's
      // data: the cuts that decode are the very last ones
      expect(decoded, lessThan(4));
    });
  });

  group('a corpus of mutated lossy files', () {
    // each with what dwebp makes of it: its pixels' hash, or a refusal
    final lines = File('test/image/fixtures/webp_lossy_mutants.txt')
        .readAsLinesSync()
        .where((l) => l.isNotEmpty)
        .toList();
    test('has files', () => expect(lines.length, greaterThanOrEqualTo(400)));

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

  group('fuzzing lossy files', () {
    test('mutated, cut and extended lossy files are decoded or refused with '
        'a FormatException, never another error', () {
      final random = Random(0x8b8);
      final files = [
        for (final name in _lossy())
          if (fixture('$name.webp').length < 6000) fixture('$name.webp'),
        fixture('webp_lossy_anim.webp'),
      ];
      var decoded = 0;
      var refused = 0;
      for (var i = 0; i < 1500; i++) {
        final data = Uint8List.fromList(files[random.nextInt(files.length)]);
        var mutant = data;
        switch (random.nextInt(6)) {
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
            // in the headers: the VP8 frame tag, the sizes, the first bytes
            for (var k = random.nextInt(3); k >= 0; k--) {
              data[12 + random.nextInt(min(60, data.length - 12))] ^=
                  1 << random.nextInt(8);
            }
          case 4:
            mutant = Uint8List.fromList([
              ...data,
              ...List.generate(random.nextInt(40), (_) => random.nextInt(256)),
            ]);
          case 5:
            // a partition's size and the start of the tokens
            final at = min(data.length - 1, 30 + random.nextInt(40));
            data[at] = random.nextInt(256);
        }
        if (mutant.length >= 16 && random.nextBool()) {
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

Uint8List _chunkOf(Uint8List file, String kind) {
  var pos = 12;
  final data = ByteData.sublistView(file);
  while (pos + 8 <= file.length) {
    final size = data.getUint32(pos + 4, Endian.little);
    if (String.fromCharCodes(file.sublist(pos, pos + 4)) == kind) {
      return Uint8List.sublistView(file, pos + 8, pos + 8 + size);
    }
    pos += 8 + size + (size & 1);
  }
  throw StateError('no $kind');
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
