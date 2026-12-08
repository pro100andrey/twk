// What the worker pool does for GIF and WebP files (their stills and their
// frames are made on its isolates, none on the app's), the smooth chroma of
// its JPEGs, and the draft of a picture not drawn before. The app's own
// decodes are counted by `ImageDecodeCache.decodes`, not timed.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/image.dart';
import 'package:twk_rich/src/image/gif_size.dart';
import 'package:twk_rich/src/image/webp.dart';
import 'package:twk_rich/src/image/worker_jobs.dart';
import 'package:twk_test/twk_test.dart';

import 'apng_test.dart' show F, apngBytes;
import 'fixtures.dart';
import 'gif_builder.dart';

const red = 0xFFFF0000;
const blue = 0xFF0000FF;

Uint8List twoFrames() => gifBytes(
  10,
  20,
  const [255, 0, 0, 0, 0, 255],
  [
    GifImage(10, 20, List.filled(200, 0), delayCs: 10),
    GifImage(10, 20, List.filled(200, 1), delayCs: 30),
  ],
  loop: 0,
);

Uint8List stillGif() => gifBytes(
  10,
  20,
  const [255, 0, 0, 0, 0, 255],
  [GifImage(10, 20, List.filled(200, 0))],
);

Widget topLeft(Widget image) =>
    Align(alignment: Alignment.topLeft, child: image);

int cellColor(int argb) =>
    Color.rgb(argb >> 16 & 0xFF, argb >> 8 & 0xFF, argb & 0xFF).value;

String written(TwkTester t) =>
    latin1.decode([for (final f in t.terminal.frames) ...f]);

int sixels(TwkTester t) => RegExp(r'\x1bP0;1;0q').allMatches(written(t)).length;

Future<void> until(TwkTester t, bool Function() done, String what) =>
    waitUntil(done, what, between: () => t.pump());

void main() {
  group('headers tell stills from animations', () {
    test('a GIF is told by its image descriptors', () {
      expect(gifHasFrames(twoFrames(), 2), isTrue);
      expect(gifHasFrames(stillGif(), 2), isFalse);
      expect(gifHasFrames(fixture('anim_plain.gif'), 2), isTrue);
    });

    test('a WebP is told by its chunks', () {
      expect(webpHasFrames(fixture('webp_anim_blend.webp'), 2), isTrue);
      expect(webpHasFrames(fixture('webp_alph_none.webp'), 2), isFalse);
      expect(webpHasFrames(Uint8List(4), 2), isFalse);
    });
  });

  group('an APNG is told by its chunks', () {
    test('two fcTL chunks after the acTL make an animation', () {
      expect(apngHasFrames(fixture('anim_background.apng'), 2), isTrue);
      expect(apngHasFrames(fixture('anim_over.apng'), 2), isTrue);
      expect(apngHasFrames(fixture('rgba8.png'), 2), isFalse);
      expect(apngHasFrames(Uint8List(4), 2), isFalse);
      expect(
        apngHasFrames(
          apngBytes(4, 4, [F(0, 0, 4, 4, 0xFFFF0000)]),
          2,
        ),
        isFalse,
        reason: 'one frame is a still',
      );
    });
  });

  group('smooth chroma in the pool jobs', () {
    test('a 4:2:0 JPEG is decoded with its chroma interpolated', () {
      final jpeg = fixture('jpeg420_large.jpeg');
      const cell = CellSize(8, 16);
      final box = makePoolBox(30, 10, cell, ImageFit.contain);
      BlockImage of(Bitmap b) => BlockImage(
        b,
        columns: 30,
        rows: 10,
        cell: cell,
      );
      final made = blocksTask((
        source: makePoolSource(1, jpeg, null),
        box: box,
        mode: BlockMode.half.index,
      ));
      expect(
        made.fgRgba,
        orderedEquals(of(decodeJpeg(jpeg, smooth: true)).fgRgba),
      );
      expect(
        made.fgRgba,
        isNot(orderedEquals(of(decodeJpeg(jpeg)).fgRgba)),
        reason: 'not the replicated chroma',
      );
    });
  });

  group('GIF and WebP on the pool, none on the app isolate', () {
    testTwk('a still GIF is made by the pool and decoded not at all by the '
        'app', (t) async {
      final cache = ImageDecodeCache(pool: ImageWorkerPool.inline());
      addTearDown(cache.dispose);
      await t.pumpWidget(
        topLeft(Image.memory(stillGif(), cache: cache)),
        graphics: GraphicsProtocol.sixel,
      );
      await until(t, () => sixels(t) > 0, 'the sixel of the GIF');
      expect(cache.decodes, 0);
    });

    testTwk('the frames of an APNG come from the pool, none decoded by the '
        'app', (t) async {
      final cache = ImageDecodeCache(pool: ImageWorkerPool.inline());
      addTearDown(cache.dispose);
      await t.pumpWidget(
        topLeft(
          Image.memory(
            apngBytes(4, 4, [
              F(0, 0, 4, 4, red),
              F(0, 0, 4, 4, blue, num: 3),
            ]),
            cache: cache,
          ),
        ),
        duration: Duration.zero,
      );
      await until(
        t,
        () => t.cell(0, 0).fg == cellColor(red),
        'the first frame',
      );
      await t.pump(const Duration(milliseconds: 100));
      await until(
        t,
        () => t.cell(0, 0).fg == cellColor(blue),
        'the second frame',
      );
      expect(cache.decodes, 0);
    });

    testTwk('a still WebP too', (t) async {
      final cache = ImageDecodeCache(pool: ImageWorkerPool.inline());
      addTearDown(cache.dispose);
      await t.pumpWidget(
        topLeft(Image.memory(fixture('webp_column.webp'), cache: cache)),
        graphics: GraphicsProtocol.sixel,
      );
      await until(t, () => sixels(t) > 0, 'the sixel of the WebP');
      expect(cache.decodes, 0);
    });

    testTwk('the frames of a GIF are made one after the other by the pool, '
        'each shown for its delay on the app clock', (t) async {
      final cache = ImageDecodeCache(pool: ImageWorkerPool.inline());
      addTearDown(cache.dispose);
      await t.pumpWidget(
        topLeft(Image.memory(twoFrames(), cache: cache)),
        duration: Duration.zero,
      );
      await until(
        t,
        () => t.cell(0, 0).fg == cellColor(red),
        'the first frame',
      );
      await t.pump(const Duration(milliseconds: 100));
      await until(
        t,
        () => t.cell(0, 0).fg == cellColor(blue),
        'the second frame',
      );
      await t.pump(const Duration(milliseconds: 300));
      await until(
        t,
        () => t.cell(0, 0).fg == cellColor(red),
        'the second play',
      );
      expect(cache.decodes, 0, reason: 'no decode and no frame on the app');
    });

    testTwk('a kitty that plays its animations: the frames after the first '
        'come from the pool in jobs', (t) async {
      final cache = ImageDecodeCache(pool: ImageWorkerPool.inline());
      addTearDown(cache.dispose);
      await t.pumpWidget(
        topLeft(Image.memory(twoFrames(), cache: cache)),
        graphics: GraphicsProtocol.kitty,
        kittyAnimation: true,
        duration: Duration.zero,
      );
      await until(t, () => t.vt.kittyFrames[1] == 1, 'the second frame');
      expect(t.vt.kittyAnimations, {1: (playing: true, loops: 0)});
      expect(cache.decodes, 0);
    });

    testTwk('animations on isolates: the frames come, and no isolate is left '
        'once the cache is disposed', (t) async {
      final pool = ImageWorkerPool();
      final cache = ImageDecodeCache(pool: pool);
      await t.pumpWidget(
        topLeft(Image.memory(twoFrames(), cache: cache)),
        duration: Duration.zero,
      );
      await until(
        t,
        () => t.cell(0, 0).fg == cellColor(red),
        'the first frame made on an isolate',
      );
      await t.pump(const Duration(milliseconds: 100));
      await until(
        t,
        () => t.cell(0, 0).fg == cellColor(blue),
        'the second frame',
      );
      expect(cache.decodes, 0);
      expect(pool.liveWorkers, 1);
      var exited = 0;
      for (final e in pool.workerExits) {
        unawaited(e.then((_) => exited++));
      }
      expect(pool.workerExits, hasLength(1));
      unawaited(cache.dispose());
      await until(t, () => exited == 1, 'the isolate has exited');
      expect(pool.liveWorkers, 0);
    });
  });

  group('an APNG on isolates', () {
    testTwk('the frames come, none decoded by the app, and no isolate is '
        'left once the cache is disposed', (t) async {
      final pool = ImageWorkerPool();
      final cache = ImageDecodeCache(pool: pool);
      await t.pumpWidget(
        topLeft(
          Image.memory(
            apngBytes(4, 4, [
              F(0, 0, 4, 4, red),
              F(0, 0, 4, 4, blue, num: 3),
            ]),
            cache: cache,
          ),
        ),
        duration: Duration.zero,
      );
      await until(
        t,
        () => t.cell(0, 0).fg == cellColor(red),
        'the first frame',
      );
      await t.pump(const Duration(milliseconds: 100));
      await until(
        t,
        () => t.cell(0, 0).fg == cellColor(blue),
        'the second frame',
      );
      expect(cache.decodes, 0);
      var exited = 0;
      for (final e in pool.workerExits) {
        unawaited(e.then((_) => exited++));
      }
      unawaited(cache.dispose());
      await until(t, () => exited == pool.workerExits.length, 'exited');
      expect(pool.liveWorkers, 0);
    });
  });

  group('a picture not drawn before', () {
    testTwk('shows a draft of half blocks until its sixel is made', (t) async {
      final picture = Bitmap(60, 60);
      for (var y = 0; y < 60; y++) {
        for (var x = 0; x < 60; x++) {
          picture.setPixel(x, y, 0xFF000000 | (x * 4 & 0xFF) << 16);
        }
      }
      final cache = ImageDecodeCache(pool: ImageWorkerPool.inline());
      addTearDown(cache.dispose);
      var draft = false;
      await t.pumpWidget(
        topLeft(Image.bitmap(picture, width: 4, cache: cache)),
        graphics: GraphicsProtocol.sixel,
        duration: Duration.zero,
      );
      for (var i = 0; i < 40 && sixels(t) == 0; i++) {
        draft = draft || t.lines.first.startsWith('▀');
        await t.pump();
      }
      expect(draft, isTrue, reason: 'something showed before the sixel');
      expect(sixels(t), 1);
    });
  });
}
