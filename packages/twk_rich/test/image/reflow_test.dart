// Where the cache has a worker pool, a picture is made off the app's
// isolate: while the box of an image changes it shows a quick draft, and
// the picture in full is made once the box has been still for the settle
// time of the app's frame clock.
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/image.dart';
import 'package:twk_test/twk_test.dart';

Bitmap gradient(int width, int height) {
  final b = Bitmap(width, height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      b.setPixel(x, y, 0xFF000000 | (x * 6 & 0xFF) << 16 | (y * 6 & 0xFF) << 8);
    }
  }
  return b;
}

Widget topLeft(Widget image) =>
    Align(alignment: Alignment.topLeft, child: image);

List<String> sixelSizes(TwkTester t) {
  final s = latin1.decode([for (final f in t.terminal.frames) ...f]);
  return [
    for (final m in RegExp(r'\x1bP0;1;0q"1;1;(\d+);(\d+)').allMatches(s))
      '${m[1]}x${m[2]}',
  ];
}

RenderImage renderOf(TwkTester t) =>
    t.renderObject<RenderImage>(find.byType(Image));

void main() {
  final picture = gradient(60, 60);

  testTwk('a drag shows half blocks and sends nothing; once the box has '
      'been still for the settle time the sixel is made and shown', (t) async {
    final cache = ImageDecodeCache(pool: ImageWorkerPool.inline());
    addTearDown(cache.dispose);
    Widget app(int width) =>
        topLeft(Image.bitmap(picture, width: width, cache: cache));
    await t.pumpWidget(app(4), graphics: GraphicsProtocol.sixel);
    await t.pump();
    await t.pump();
    expect(sixelSizes(t), hasLength(1), reason: 'the first picture in full');
    final r = renderOf(t);
    expect(r.drafting, isFalse);

    await t.pumpWidget(app(6));
    await t.pump();
    expect(r.drafting, isTrue, reason: 'the box changed: a draft');
    expect(t.lines.first[0], '▀', reason: 'half blocks');
    await t.pump(const Duration(milliseconds: 60));
    await t.pumpWidget(app(8));
    await t.pump(const Duration(milliseconds: 60));
    expect(r.drafting, isTrue, reason: 'still being dragged: settle restarts');
    expect(sixelSizes(t), hasLength(1), reason: 'nothing encoded in a drag');

    await t.pump(const Duration(milliseconds: 100));
    await t.pump();
    expect(r.drafting, isFalse);
    expect(sixelSizes(t), hasLength(2), reason: 'one picture, the last box');
    expect(sixelSizes(t).last, isNot(sixelSizes(t).first));
    expect(t.lines.first, isNot(contains('▀')), reason: 'not the draft');
    expect(t.vt.images, hasLength(1), reason: 'the sixel is shown');
  });

  testTwk('a box that does not change is made once and kept', (t) async {
    final cache = ImageDecodeCache(pool: ImageWorkerPool.inline());
    addTearDown(cache.dispose);
    await t.pumpWidget(
      topLeft(Image.bitmap(picture, width: 4, cache: cache)),
      graphics: GraphicsProtocol.sixel,
    );
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    expect(sixelSizes(t), hasLength(1));
    expect(renderOf(t).drafting, isFalse);
  });

  testTwk('with no pool nothing changes: the picture is made in the paint, '
      'a resize is not a draft', (t) async {
    await t.pumpWidget(
      topLeft(Image.bitmap(picture, width: 4)),
      graphics: GraphicsProtocol.sixel,
    );
    expect(sixelSizes(t), hasLength(1));
    await t.pumpWidget(topLeft(Image.bitmap(picture, width: 6)));
    expect(sixelSizes(t), hasLength(2));
    expect(renderOf(t).drafting, isFalse);
  });

  testTwk('blocks in sextants: a draft in half blocks, then sextants', (
    t,
  ) async {
    final cache = ImageDecodeCache(pool: ImageWorkerPool.inline());
    addTearDown(cache.dispose);
    Widget app(int width) => topLeft(
      Image.bitmap(
        picture,
        width: width,
        cache: cache,
        blockMode: BlockMode.sextant,
      ),
    );
    await t.pumpWidget(app(4));
    await t.pump();
    final r = renderOf(t);
    expect(r.drafting, isFalse);
    await t.pumpWidget(app(5));
    await t.pump();
    expect(r.drafting, isTrue);
    expect(t.lines.first, contains('▀'), reason: 'the draft is half blocks');
    await t.pump(const Duration(milliseconds: 150));
    await t.pump();
    expect(r.drafting, isFalse);
    expect(
      t.lines.first.runes.any((c) => c >= 0x1FB00 && c <= 0x1FB3B),
      isTrue,
      reason: 'settled: sextants',
    );
  });

  testTwk('a pool of isolates makes the sixel too', (t) async {
    final cache = ImageDecodeCache(pool: ImageWorkerPool());
    addTearDown(cache.dispose);
    await t.pumpWidget(
      topLeft(Image.bitmap(picture, width: 4, cache: cache)),
      graphics: GraphicsProtocol.sixel,
    );
    await waitUntil(
      () => sixelSizes(t).isNotEmpty,
      'the sixel made on an isolate',
      between: () => t.pump(const Duration(milliseconds: 20)),
    );
    expect(sixelSizes(t), hasLength(1));
    expect(cache.pool!.liveWorkers, 1);
  });
}
