// 100 pictures scrolled through a list, down and back up: what the caches
// hold stays within their limits, and a picture scrolled back to is placed
// again where the terminal still has it, sent again only where it was let
// go of.
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart' show GraphicsCache;
import 'package:twk_rich/image.dart';
import 'package:twk_test/twk_test.dart';

const count = 100;

/// The PNG of picture [i]: 120 × 120 pixels of a pattern of its own, which
/// does not compress to nothing.
Uint8List png(int i) {
  final b = Bitmap(120, 120);
  for (var y = 0; y < 120; y++) {
    for (var x = 0; x < 120; x++) {
      b.setPixel(
        x,
        y,
        0xFF000000 |
            ((x * 7 + y * 13 + i * 31) & 0xFF) << 16 |
            ((x ^ y ^ i) & 0xFF) << 8 |
            (i * 5 & 0xFF),
      );
    }
  }
  return encodePng(b);
}

String written(TwkTester t) =>
    latin1.decode([for (final f in t.terminal.frames) ...f]);

int count_(String s, String p) => RegExp(p).allMatches(s).length;

/// Scrolls [images] (a list of 4-row boxes in a screen of 12 rows) down and
/// back, a box at a time; the most the terminal held at once, in bytes.
Future<int> scrollThrough(
  TwkTester t,
  List<Uint8List> images,
  ImageDecodeCache cache, {
  void Function(GraphicsCache)? limits,
}) async {
  final scroll = ScrollController();
  addTearDown(scroll.dispose);
  await t.pumpWidget(
    ImageCacheScope(
      cache: cache,
      child: ListView.builder(
        controller: scroll,
        itemCount: count,
        itemBuilder: (_, i) => SizedBox(
          height: 4,
          child: Image.memory(images[i], width: 8, height: 4),
        ),
      ),
    ),
    size: (20, 12),
    graphics: GraphicsProtocol.kitty,
    cellPixels: (10, 20),
  );
  if (limits != null) {
    limits(t.binding.twkApp.screen.presenter.graphics);
  }
  var peak = 0;
  void note() {
    final n = t.vt.kittyImages.values.fold(0, (a, b) => a + b);
    if (n > peak) {
      peak = n;
    }
  }

  for (var y = 0; y <= 4 * count; y += 4) {
    scroll.jumpTo(y);
    await t.pump();
    note();
  }
  for (var y = 4 * count; y >= 0; y -= 4) {
    scroll.jumpTo(y);
    await t.pump();
    note();
  }
  return peak;
}

void main() {
  final images = [for (var i = 0; i < count; i++) png(i)];

  testTwk('under the limits every picture is sent once and placed again '
      'on the way back', (t) async {
    final cache = ImageDecodeCache();
    await scrollThrough(t, images, cache);
    final s = written(t);
    expect(count_(s, 'a=T'), count, reason: 'each sent once');
    expect(count_(s, 'a=p'), greaterThan(count ~/ 2));
    expect(count_(s, 'd=I'), 0, reason: 'none deleted');
    expect(t.vt.kittyImages, hasLength(count));
    final graphics = t.binding.twkApp.screen.presenter.graphics;
    expect(graphics.length, count);
    expect(graphics.hostBytes, lessThan(graphics.hostLimit));
  });

  testTwk('past the limits the memory is bounded and what goes is deleted '
      'from the terminal, with the frame asked for', (t) async {
    final cache = ImageDecodeCache(limit: 400 << 10);
    final peak = await scrollThrough(
      t,
      images,
      cache,
      limits: (g) => g
        ..hostLimit = 600 << 10
        ..vramLimit = 400 << 10,
    );
    final graphics = t.binding.twkApp.screen.presenter.graphics;
    final s = written(t);
    expect(
      cache.bytes,
      lessThanOrEqualTo((400 << 10) + images.first.length),
      reason: 'the decoded pictures within their limit',
    );
    expect(graphics.hostBytes, lessThanOrEqualTo(600 << 10));
    expect(graphics.vramBytes, lessThanOrEqualTo(400 << 10));
    expect(peak, lessThanOrEqualTo(400 << 10), reason: 'in the terminal too');
    expect(count_(s, 'd=I'), greaterThan(count ~/ 2));
    expect(
      t.vt.kittyImages.length,
      // a picture is sent at its box's 80 × 80 pixels (25.6 KB), not whole
      lessThanOrEqualTo(16),
      reason: 'the terminal keeps what the cache does',
    );
    expect(count_(s, 'a=T'), greaterThan(count), reason: 'some sent again');
  });
}
