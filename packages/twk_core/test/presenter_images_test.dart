// The presenter's image cache ([Presenter.graphics]) with the terminal: an
// image let go of by the cache is deleted in the next frame, with no other
// change to wait for; a presenter's images and ids are its own.
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';

import 'support/harness.dart';

GraphicsMade frame(ImageKeep keep, int seed) => (
  image: TerminalImage(
    GraphicsProtocol.kitty,
    Uint8List.fromList([for (var i = 0; i < 60; i++) (i + seed) & 0xFF]),
    pixelWidth: 40,
    pixelHeight: 40,
    keep: keep,
  ),
  tag: null,
);

Harness harness() => Harness(
  20,
  8,
  caps: const TerminalCaps(graphics: GraphicsProtocol.kitty),
);

String out(Harness hs) => latin1.decode(hs.presenter.out.view);

void show(Harness hs, CacheLease lease) {
  hs.canvas.image(2, 1, 4, 2, lease.image);
}

void main() {
  test('over the VRAM limit the image a scrolled-out widget left goes with '
      'the next frame, which is asked for, with nothing else changed', () {
    final hs = harness();
    final cache = hs.presenter.graphics;
    var asked = 0;
    cache
      ..onLetGo = (() => asked++)
      ..vramLimit = 2 * 40 * 40 * 4;
    final a = cache.obtain('a', (k) => frame(k, 0));
    show(hs, a);
    hs.frame();
    a.release(); // scrolled out of its list
    hs.canvas.fill(0, 0, 20, 8, hs.pens[1]);
    hs.frame();
    expect(hs.vt.kittyImages.keys, {1}, reason: 'kept, under the limit');
    final b = cache.obtain('b', (k) => frame(k, 1));
    show(hs, b);
    hs.frame();
    expect(hs.vt.kittyImages.keys, {1, 2});
    expect(asked, 0);
    final c = cache.obtain('c', (k) => frame(k, 2));
    expect(asked, 1, reason: 'a frame asked for');
    b.release();
    c.release();
    // the frame asked for changes nothing on the screen
    hs.canvas.fill(0, 0, 20, 8, hs.pens[1]);
    hs.frame();
    expect(out(hs), contains('a=d,d=I,i=1,q=2'));
    expect(hs.vt.kittyImages.keys, isNot(contains(1)));
    expect(hs.mismatches(), isEmpty);
  });

  test('scrolled back to under the limit the image is placed, not sent', () {
    final hs = harness();
    final cache = hs.presenter.graphics;
    final a = cache.obtain('a', (k) => frame(k, 0));
    show(hs, a);
    hs.frame();
    a.release();
    hs.canvas.fill(0, 0, 20, 8, hs.pens[1]);
    hs.frame();
    final again = cache.obtain('a', (k) => frame(k, 9));
    expect(identical(again.image, a.image), isTrue);
    show(hs, again);
    hs.frame();
    expect(out(hs), contains('a=p,i=1,'));
    expect(out(hs), isNot(contains('a=T')));
  });

  test('two presenters: caches, images and kitty ids of their own', () {
    final one = harness();
    final two = harness();
    expect(identical(one.presenter.graphics, two.presenter.graphics), isFalse);
    final a = one.presenter.graphics.obtain('x', (k) => frame(k, 0));
    final b = two.presenter.graphics.obtain('x', (k) => frame(k, 0));
    expect(identical(a.image, b.image), isFalse);
    show(one, a);
    one.frame();
    show(two, b);
    two.frame();
    // each starts at id 1: nothing of the one is known to the other
    expect(one.vt.kittyImages.keys, {1});
    expect(two.vt.kittyImages.keys, {1});
    a.release();
    one.presenter.graphics.clear();
    one.canvas.fill(0, 0, 20, 8, one.pens[1]);
    one.frame();
    expect(one.vt.kittyImages, isEmpty);
    expect(two.vt.kittyImages.keys, {1});
    expect(two.presenter.graphics.contains('x'), isTrue);
  });
}
