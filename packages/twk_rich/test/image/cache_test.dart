// Tier 1: the cache of decoded images ([ImageDecodeCache]): its keys, what
// it shares between the widgets that show one picture, its limit; and the
// one cache's frames read by several widgets, each from its own place.
// ignore_for_file: avoid_js_rounded_ints, the 64-bit hash of the VM
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/image.dart';
import 'package:twk_rich/src/image/hash.dart';
import 'package:twk_test/twk_test.dart';

import 'gif_builder.dart';

/// A GIF of [frames] frames of 100 × 100 pixels, each a colour of its own
/// (a colour of a 256 palette), 100 ms each.
Uint8List gif(int frames, {int shade = 0}) => gifBytes(
  100,
  100,
  [
    for (var i = 0; i < 256; i++) ...[i, shade, 255 - i],
  ],
  [
    for (var i = 0; i < frames; i++)
      GifImage(100, 100, List.filled(10000, i), delayCs: 10),
  ],
  loop: 0,
);

Bitmap solid(int w, int h, int argb) {
  final b = Bitmap(w, h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      b.setPixel(x, y, argb);
    }
  }
  return b;
}

void main() {
  group('the content hash', () {
    test('XXH64 agrees with the reference of its authors', () {
      expect(xxHash64(Uint8List(0)), 0xEF46DB3751D8E999);
      expect(xxHash64(Uint8List.fromList('abc'.codeUnits)), 0x44BC2CF5AD770999);
      // 32 bytes and more take the four lanes
      final long = Uint8List.fromList([for (var i = 0; i < 100; i++) i]);
      expect(xxHash64(long), isNot(xxHash64(long.sublist(0, 99))));
      expect(xxHash64(long), xxHash64(Uint8List.fromList(long)));
    });

    test('every byte counts: a change past the first 64 KB makes another '
        'key', () {
      final a = Uint8List(200000);
      final b = Uint8List.fromList(a)..[199999] = 1;
      final cache = ImageDecodeCache();
      expect(cache.bytesImage(a).key, isNot(cache.bytesImage(b).key));
    });
  });

  group('keys', () {
    test('the same bytes under another object are the same image; the same '
        'object is not hashed again', () {
      final cache = ImageDecodeCache();
      final one = gif(2);
      final copy = Uint8List.fromList(one);
      final first = cache.bytesImage(one);
      expect(identical(cache.bytesImage(one), first), isTrue);
      expect(identical(cache.bytesImage(copy), first), isTrue);
      expect(cache.length, 1);
    });

    test('a bitmap is told by identity', () {
      final cache = ImageDecodeCache();
      final b = solid(4, 4, 0xFFFF0000);
      expect(
        identical(cache.bitmapImage(b), cache.bitmapImage(b)),
        isTrue,
      );
      expect(
        identical(
          cache.bitmapImage(b),
          cache.bitmapImage(solid(4, 4, 0xFFFF0000)),
        ),
        isFalse,
      );
    });

    test('a file is told by its real path, size and time of change: read '
        'once for any number of askers, again once changed', () async {
      final dir = Directory.systemTemp.createTempSync('twk_cache');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/a.gif';
      File(path).writeAsBytesSync(gif(2));
      Link('${dir.path}/link.gif').createSync(path);
      final cache = ImageDecodeCache();
      final both = await Future.wait([
        cache.fileImage(path),
        cache.fileImage(path),
        cache.fileImage('${dir.path}/link.gif'),
      ]);
      expect(identical(both[0], both[1]), isTrue);
      expect(identical(both[0], both[2]), isTrue, reason: 'one real file');
      expect(cache.length, 1);
      File(path)
        ..writeAsBytesSync(gif(3))
        ..setLastModifiedSync(DateTime.now().add(const Duration(minutes: 5)));
      final changed = await cache.fileImage(path);
      expect(identical(changed, both[0]), isFalse);
      expect(changed.frames().frameCount, 3);
      expect(cache.length, 2);
    });

    test('a file that is not there fails with its path', () async {
      final cache = ImageDecodeCache();
      await expectLater(
        cache.fileImage('/no/such/file.png'),
        throwsA(
          isA<FileSystemException>().having(
            (e) => e.path,
            'path',
            '/no/such/file.png',
          ),
        ),
      );
      // and may be asked again
      await expectLater(
        cache.fileImage('/no/such/file.png'),
        throwsA(isA<Exception>()),
      );
    });
  });

  group('frames', () {
    test('readers of one picture compose each frame once between them, '
        'each from its own place; one AnimatedImage read by two went back '
        'to the first at every turn', () {
      const n = 12;
      final bytes = gif(n);
      // what it was: one object, one place, two readers, the frames kept
      // one at a time
      final one = decodeGif(bytes, windowBytes: 0)
        ..bitmapAt(10)
        ..bitmapAt(3)
        ..bitmapAt(11);
      expect(one.composedFrames, 23, reason: '11, then 4 back, then 12');

      final image = ImageDecodeCache().bytesImage(bytes);
      final a = image.frames();
      final b = image.frames();
      a.bitmapAt(10);
      b.bitmapAt(3);
      a.bitmapAt(11);
      // the decoder makes the first frame as it is opened
      expect(a.composed, n - 1, reason: 'the others, to the last, once');
      expect(b.composed, 0, reason: 'frame 3 was composed on the way');
      expect(b.bitmapAt(7).width, 100);
      expect(a.composed + b.composed, n - 1);
    });

    test('the frames are the same pixels whoever reads them', () {
      final image = ImageDecodeCache().bytesImage(gif(4));
      final a = image.frames();
      final b = image.frames();
      expect(identical(a.bitmapAt(2), b.bitmapAt(2)), isTrue);
      expect(a.bitmapAt(1).pixel(0, 0), isNot(a.bitmapAt(2).pixel(0, 0)));
    });

    test('a still picture is decoded once for all readers', () {
      final cache = ImageDecodeCache();
      final b = solid(8, 8, 0xFF00FF00);
      final image = cache.bitmapImage(b);
      expect(identical(image.frames().bitmapAt(0), b), isTrue);
      expect(image.isAnimated, isFalse);
      expect(image.size, (width: 8, height: 8));
    });
  });

  group('the limit', () {
    test('past it the least recently used picture goes, not the one just '
        'used, and the bytes counted are the bytes held', () {
      final a = gif(2, shade: 1);
      final b = gif(2, shade: 2);
      final c = gif(2, shade: 3);
      final cache = ImageDecodeCache(limit: a.length * 2 + 10);
      final ia = cache.bytesImage(a);
      cache
        ..bytesImage(b)
        ..bytesImage(a); // a used again
      expect(cache.bytes, a.length * 2);
      cache.bytesImage(c);
      expect(cache.length, 2);
      expect(identical(cache.bytesImage(a), ia), isTrue, reason: 'a stayed');
      cache.clear();
      expect(cache.bytes, 0);
      expect(cache.length, 0);
    });

    test('decoded frames count, within the limit', () {
      final cache = ImageDecodeCache(limit: 100000);
      final image = cache.bytesImage(gif(8));
      final before = cache.bytes;
      final frames = image.frames();
      for (var i = 0; i < 8; i++) {
        frames.bitmapAt(i);
      }
      expect(cache.bytes, greaterThan(before));
      cache.bytesImage(gif(8, shade: 9));
      expect(cache.length, 1, reason: 'the one that went had frames');
    });
  });

  group('widgets', () {
    testTwk('two images of one animation advance independently, the frames '
        'composed once', (t) async {
      final cache = ImageDecodeCache();
      final bytes = gif(3);
      await t.pumpWidget(
        ImageCacheScope(
          cache: cache,
          child: Align(
            alignment: Alignment.topLeft,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.memory(bytes),
                TickerMode(enabled: false, child: Image.memory(bytes)),
              ],
            ),
          ),
        ),
        duration: Duration.zero,
      );
      int top() => t.cell(0, 0).fg;
      int below() => t.cell(0, 5).fg;
      final first = top();
      expect(below(), first);
      await t.pump(const Duration(milliseconds: 100));
      expect(top(), isNot(first), reason: 'the first moved on');
      expect(below(), first, reason: 'the second stands where it was');
      await t.pump(const Duration(milliseconds: 100));
      expect(below(), first);
      expect(cache.length, 1, reason: 'one picture for both');
    });

    testTwk('the scope gives the cache, and an image without one has its '
        'own', (t) async {
      final cache = ImageDecodeCache();
      final bytes = gif(2);
      await t.pumpWidget(
        ImageCacheScope(cache: cache, child: Image.memory(bytes)),
      );
      expect(cache.length, 1);
      final other = ImageDecodeCache();
      await t.pumpWidget(
        ImageCacheScope(
          cache: cache,
          child: Image.memory(bytes, cache: other),
        ),
      );
      expect(other.length, 1);
      await t.pumpWidget(Image.memory(bytes));
      expect(cache.length, 1);
    });
  });
}
