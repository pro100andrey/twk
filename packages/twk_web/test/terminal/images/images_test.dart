// Which placements a viewport shows, where an image is drawn, and the byte
// budget of the cache; no browser: the emulator is real and the decoder a
// fake.
// ignore_for_file: cascade_invocations
import 'dart:async';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_term/emulator.dart';
import 'package:twk_web/src/terminal/model/image_settings.dart';
import 'package:twk_web/src/terminal/model/screen_view.dart';
import 'package:twk_web/src/terminal/render/image_cache.dart';
import 'package:twk_web/src/terminal/render/image_layout.dart';

TerminalEmulator _term({int width = 20, int height = 6, int scrollback = 100}) {
  final t = TerminalEmulator(
    width: width,
    height: height,
    scrollbackLimit: scrollback,
  );
  t
    ..cellPixelWidth = 8
    ..cellPixelHeight = 16
    ..keepImages = true;
  return t;
}

/// A sixel [w] by [h] pixels, as its raster attributes say.
String _sixel(int w, int h) => '\x1bPq"1;1;$w;$h#0;2;0;0;0~\x1b\\';

String _at(int row, int col) => '\x1b[${row + 1};${col + 1}H';

final class _Decoder implements ImageDecoder {
  final pending = <(ImageCommand, Completer<DecodedGraphic?>)>[];

  @override
  Future<DecodedGraphic?> decode(ImageCommand command) {
    final c = Completer<DecodedGraphic?>();
    pending.add((command, c));
    return c.future;
  }

  void answer(int i, int w, int h) =>
      pending[i].$2.complete(RgbaImage(w, h, Uint8List(w * h * 4)));
}

void main() {
  group('the placements a viewport shows', () {
    test('none where the emulator keeps no images, and no change', () {
      final em = TerminalEmulator(width: 20, height: 6);
      final view = ScreenView(em)..update();
      expect(view.images, isEmpty);
      em.feedText(_sixel(8, 16));
      view.update();
      expect(view.images, isEmpty);
      expect(view.imagesChanged, isFalse);
    });

    test('a placement is shown at once, and found changed once', () {
      final em = _term();
      final view = ScreenView(em)..update();
      expect(view.imagesChanged, isFalse);
      em.feedText('${_at(1, 3)}${_sixel(16, 32)}');
      expect(view.update(), isTrue);
      expect(view.images.single.column, 3);
      expect(view.imagesTop, 0);
      expect(view.imagesChanged, isTrue);
      expect(view.update(), isFalse);
      expect(view.imagesChanged, isFalse);
    });

    test('scrolling moves it and the viewport back finds it again', () {
      final em = _term(height: 4);
      final view = ScreenView(em)..update();
      em.feedText(_sixel(8, 16)); // row 0, the cursor then at row 1
      em.feedText('\n\n\n\n\n\n');
      view.update();
      expect(view.images, isEmpty, reason: 'scrolled into the scrollback');
      view.scrollBy(4);
      view.update();
      expect(view.imagesChanged, isTrue);
      expect(view.images, hasLength(1));
      expect(view.images.single.row - view.imagesTop, lessThan(4));
      view.scrollBy(-4);
      view.update();
      expect(view.imagesChanged, isTrue);
      expect(view.images, isEmpty);
    });

    test('a placement partly in view is shown, one wholly out is not', () {
      final em = _term(height: 4);
      final view = ScreenView(em)..update();
      em.feedText(_sixel(8, 48)); // 3 rows from row 0
      em.feedText('\n');
      view.update();
      expect(view.images, hasLength(1));
      em.feedText('\n\n');
      view.update();
      expect(view.images, isEmpty);
    });

    test('the alternate screen has its own', () {
      final em = _term();
      final view = ScreenView(em)..update();
      em.feedText(_sixel(8, 16));
      view.update();
      expect(view.images, hasLength(1));
      em.feedText('\x1b[?1049h');
      view.update();
      expect(view.images, isEmpty);
      expect(view.imagesChanged, isTrue);
      em.feedText('\x1b[?1049l');
      view.update();
      expect(view.images, hasLength(1));
    });

    test('a placement deleted goes from the view', () {
      final em = _term();
      final view = ScreenView(em)..update();
      em.feedText(_sixel(8, 16));
      view.update();
      em.feedText('\x1b[2J');
      view.update();
      expect(view.images, isEmpty);
      expect(view.imagesChanged, isTrue);
    });
  });

  group('what a store change is to the view (review 9)', () {
    test('a store change with no placement in view is a kept change', () {
      final em = _term(height: 4);
      final view = ScreenView(em)..update();
      em.feedText(_sixel(8, 16));
      em.feedText('\n\n\n\n\n\n'); // into the scrollback, out of view
      view.update();
      expect(view.images, isEmpty);
      em.feedText('\x1bc'); // RIS: the store is emptied
      view.update();
      expect(view.imagesChanged, isFalse);
      expect(view.takeKeptChange(), isTrue);
      view.update();
      expect(view.keptChanged, isFalse);
    });

    test(
      'a kept change survives a second update until a renderer takes it',
      () {
        final em = _term(height: 4);
        final view = ScreenView(em)..update();
        em.feedText(_sixel(8, 16));
        view.update();
        view.takeKeptChange();
        em.feedText('\x1bc'); // RIS: the store is emptied
        view.update();
        view.update(syncOverdue: true); // flush() on the overdue path
        expect(view.keptChanged, isTrue);
        expect(view.takeKeptChange(), isTrue);
        expect(view.keptChanged, isFalse);
        view.update();
        expect(view.keptChanged, isFalse);
      },
    );

    test('a sixel is decoded with its DCS parameters', () {
      final em = _term();
      em.feedText(_sixel(8, 16).replaceFirst('\x1bPq', '\x1bP0;1;q'));
      final decoder = _Decoder();
      final cache = ImageTextureCache<int>(
        settings: ImageSettings()..decoder = decoder,
        realize: (g) => 1,
        free: (h) {},
      );
      cache.beginFrame();
      cache.lookup(em.images.images.single);
      expect(decoder.pending.single.$1.params.take(2), [0, 1]);
    });
  });

  group('where an image is drawn', () {
    ImagePlacement place(String sequence) {
      final em = _term();
      em.feedText(sequence);
      return em.images.placements.single;
    }

    test('at its own size where the cells were counted from it', () {
      final p = place('${_at(2, 3)}${_sixel(20, 40)}');
      final q = layoutImage(
        p,
        imageWidth: 20,
        imageHeight: 40,
        cellWidth: 8,
        cellHeight: 16,
        columns: 20,
        rows: 6,
        top: 0,
      )!;
      expect((q.dx, q.dy, q.dw, q.dh), (24, 32, 20, 40));
      expect((q.sx, q.sy, q.sw, q.sh), (0, 0, 20, 40));
    });

    test('stretched to its cells where it has other than its size', () {
      final p = place('${_at(0, 0)}${_sixel(20, 40)}');
      final q = layoutImage(
        p,
        imageWidth: 10,
        imageHeight: 10,
        cellWidth: 8,
        cellHeight: 16,
        columns: 20,
        rows: 6,
        top: 0,
      )!;
      expect((q.dw, q.dh), (24, 48));
    });

    test('cropped to the viewport, the source with it', () {
      final p = place('${_at(2, 0)}${_sixel(16, 64)}');
      // the viewport starts one row (16 px) into the image's second row:
      // the image's top 16 px are above it
      final q = layoutImage(
        p,
        imageWidth: 16,
        imageHeight: 64,
        cellWidth: 8,
        cellHeight: 16,
        columns: 20,
        rows: 6,
        top: 3,
      )!;
      expect((q.dy, q.dh), (0, 48));
      expect((q.sy, q.sh), (16, 48));
      // and below
      final b = layoutImage(
        p,
        imageWidth: 16,
        imageHeight: 64,
        cellWidth: 8,
        cellHeight: 16,
        columns: 20,
        rows: 4,
        top: 0,
      )!;
      expect((b.dy, b.dh, b.sh), (32, 32, 32));
    });

    test('nothing where it is out', () {
      final p = place('${_at(0, 0)}${_sixel(8, 16)}');
      expect(
        layoutImage(
          p,
          imageWidth: 8,
          imageHeight: 16,
          cellWidth: 8,
          cellHeight: 16,
          columns: 20,
          rows: 6,
          top: 2,
        ),
        isNull,
      );
    });
  });

  group('the texture cache', () {
    late _Decoder decoder;
    late ImageSettings settings;
    late List<int> freed;
    var ready = 0;
    late ImageTextureCache<int> cache;

    setUp(() {
      decoder = _Decoder();
      ready = 0;
      freed = [];
      settings = ImageSettings()
        ..decoder = decoder
        ..budgetBytes = 1000
        ..onReady = () => ready++;
      var next = 0;
      cache = ImageTextureCache<int>(
        settings: settings,
        realize: (g) => next++,
        free: freed.add,
      );
    });

    List<KeptImage> images(int n) {
      final em = _term(height: 12);
      for (var i = 0; i < n; i++) {
        em.feedText(_sixel(8, 16));
      }
      return em.images.images.toList();
    }

    test('decodes once, and answers after the decoder does', () async {
      final a = images(1).single;
      cache.beginFrame();
      expect(cache.lookup(a), isNull);
      expect(cache.lookup(a), isNull);
      expect(decoder.pending, hasLength(1));
      expect(decoder.pending.single.$1.protocol, ImageProtocol.sixel);
      decoder.answer(0, 5, 5);
      await pumpEventQueue();
      expect(ready, 1);
      expect(cache.lookup(a)!.width, 5);
      expect(cache.bytes, 100);
    });

    test('a decoder that cannot is asked once, and the image is drawn '
        'never', () async {
      final a = images(1).single;
      cache.lookup(a);
      decoder.pending.single.$2.complete(null);
      await pumpEventQueue();
      expect(cache.lookup(a), isNull);
      expect(decoder.pending, hasLength(1));
      expect(ready, 0);
    });

    test('no decoder, nothing drawn and nothing held', () {
      settings.decoder = null;
      expect(cache.lookup(images(1).single), isNull);
      expect(cache.length, 0);
    });

    test('past the budget the least recently drawn go first, but never '
        'what this frame draws', () async {
      final all = images(3);
      for (var i = 0; i < 3; i++) {
        cache.beginFrame();
        cache.lookup(all[i]);
        decoder.answer(i, 10, 10); // 400 bytes each
        await pumpEventQueue();
        cache.endFrame();
      }
      // 1200 bytes against 1000: the first went
      expect(freed, [0]);
      expect(cache.contains(all[0]), isFalse);
      // a frame that draws the second makes the third the oldest
      cache.beginFrame();
      cache.lookup(all[1]);
      settings.budgetBytes = 400;
      cache.endFrame();
      expect(freed, [0, 2]);
      expect(cache.bytes, 400);
      // over the budget with only what is drawn: it stays
      cache.beginFrame();
      settings.budgetBytes = 0;
      cache.lookup(all[1]);
      cache.endFrame();
      expect(cache.contains(all[1]), isTrue);
    });

    test(
      'an image the store dropped is freed, one still kept is not',
      () async {
        final all = images(2);
        cache.beginFrame();
        cache.lookup(all[0]);
        cache.lookup(all[1]);
        decoder
          ..answer(0, 4, 4)
          ..answer(1, 4, 4);
        await pumpEventQueue();
        cache.retain([all[1]]);
        expect(freed, [0]);
        expect(cache.length, 1);
        expect(cache.bytes, 64);
      },
    );

    test(
      'an image dropped while it is decoded is disposed when it is',
      () async {
        final a = images(1).single;
        cache.lookup(a);
        cache.retain(const []);
        decoder.answer(0, 4, 4);
        await pumpEventQueue();
        expect(ready, 0);
        expect(cache.length, 0);
        expect(freed, isEmpty);
      },
    );
  });
}
