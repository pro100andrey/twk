// The cache of the images a presenter's terminal keeps: leases hold entries,
// the limits let go of the ones nobody holds, least recently used first.
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';

GraphicsMade kitty(ImageKeep keep, {int bytes = 30, int px = 10}) => (
  image: TerminalImage(
    GraphicsProtocol.kitty,
    Uint8List(bytes),
    pixelWidth: px,
    pixelHeight: px,
    keep: keep,
  ),
  tag: 'tag',
);

void main() {
  test('an entry is made once and shared by the leases on it', () {
    final cache = GraphicsCache();
    var made = 0;
    GraphicsMade make(ImageKeep k) {
      made++;
      return kitty(k);
    }

    final a = cache.obtain('x', make);
    final b = cache.obtain('x', make);
    expect(made, 1);
    expect(identical(a.image, b.image), isTrue);
    expect(a.tag, 'tag');
    expect(cache.length, 1);
  });

  test('weights are honest: base64 and the buffer a view is of; the '
      'pixels for kitty only', () {
    final cache = GraphicsCache();
    final big = Uint8List(3000);
    cache.obtain(
      'view',
      (k) => (
        image: TerminalImage(
          GraphicsProtocol.sixel,
          Uint8List.sublistView(big, 0, 30),
          pixelWidth: 10,
          pixelHeight: 10,
          keep: k,
        ),
        tag: null,
      ),
    );
    expect(cache.hostBytes, 7000, reason: '3000 bytes held, times 2.33');
    expect(cache.vramBytes, 0);
    cache.obtain('k', (k) => kitty(k, bytes: 300, px: 100));
    expect(cache.hostBytes, 7000 + 700);
    expect(cache.vramBytes, 100 * 100 * 4);
  });

  test('past the VRAM limit the least recently used entry nobody holds is '
      'let go, its keep with it, and a frame asked for', () {
    var asked = 0;
    final cache = GraphicsCache(vramLimit: 2 * 400, onLetGo: () => asked++);
    late ImageKeep k1;
    cache.obtain('1', (k) => kitty(k1 = k)).release();
    cache.obtain('2', kitty).release();
    expect(asked, 0);
    expect(cache.length, 2);
    cache.obtain('3', kitty).release();
    expect(cache.contains('1'), isFalse);
    expect(k1.kept, isFalse);
    expect(cache.contains('2') && cache.contains('3'), isTrue);
    expect(asked, 1);
    expect(cache.vramBytes, 800);
  });

  test('an entry held stays however far over the limits; it goes once '
      'released', () {
    var asked = 0;
    final cache = GraphicsCache(vramLimit: 400, onLetGo: () => asked++);
    late ImageKeep k;
    final a = cache.obtain('a', (keep) => kitty(k = keep));
    final b = cache.obtain('b', kitty);
    expect(cache.length, 2);
    expect(k.kept, isTrue);
    b.release();
    expect(cache.contains('b'), isFalse, reason: 'released over the limit');
    a
      ..release()
      ..release(); // once
    expect(cache.contains('a'), isTrue, reason: 'at the limit');
    expect(asked, 1);
  });

  test('using an entry again makes it the most recently used', () {
    final cache = GraphicsCache(vramLimit: 800)
      ..obtain('1', kitty).release()
      ..obtain('2', kitty).release()
      ..obtain('1', kitty).release()
      ..obtain('3', kitty).release();
    expect(cache.contains('2'), isFalse);
    expect(cache.contains('1'), isTrue);
  });

  test('over the host limit the oldest goes, the rest stay', () {
    final cache = GraphicsCache(hostLimit: 100);
    cache.obtain('a', kitty).release();
    cache.obtain('b', kitty).release();
    expect(cache.contains('a'), isFalse);
    expect(cache.contains('b'), isTrue);
    expect(cache.hostBytes, 70);
  });

  test('two caches share nothing', () {
    final one = GraphicsCache();
    final two = GraphicsCache();
    final a = one.obtain('x', kitty);
    final b = two.obtain('x', kitty);
    expect(identical(a.image, b.image), isFalse);
    expect(identical(a.image.keep, b.image.keep), isFalse);
  });
}
