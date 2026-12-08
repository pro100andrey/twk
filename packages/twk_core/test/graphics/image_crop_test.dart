import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/src/byte_sink.dart';
import 'package:twk_core/src/graphics.dart';
import 'package:twk_core/src/presenter.dart' show TerminalCaps;

import '../support/harness.dart';

TerminalImage png(int w, int h) => TerminalImage(
  GraphicsProtocol.kitty,
  Uint8List.fromList([for (var i = 0; i < 40; i++) i]),
  pixelWidth: w,
  pixelHeight: h,
);

Harness harness() => Harness(
  20,
  8,
  caps: const TerminalCaps(graphics: GraphicsProtocol.kitty),
);

String place(ImagePlacement p, {bool transmit = false}) {
  final out = ByteSink();
  kittyPlace(out, p, id: 7, placement: 1, transmit: transmit);
  return latin1.decode(out.view);
}

void main() {
  // 80 x 80 pixels, a 4 x 2 cell rectangle
  final img = png(80, 80);

  test('the source crop is sent as x, y, w, h independent of the cells', () {
    final p = ImagePlacement(
      img,
      2,
      1,
      4,
      2,
      2,
      1,
      6,
      3, //
      srcX: 10,
      srcY: 20,
      srcW: 40,
      srcH: 20,
    );
    expect(p.whole, isTrue);
    expect(p.cropped, isTrue);
    expect(place(p), contains(',x=10,y=20,w=40,h=20,'));
    expect(place(p, transmit: true), contains(',x=10,y=20,w=40,h=20,'));
  });

  test('a cut-off part of a cropped placement is a part of the crop', () {
    // the right half of the cells: the right half of the crop
    final p = ImagePlacement(
      img,
      2,
      1,
      4,
      2,
      4,
      1,
      6,
      3, //
      srcX: 10,
      srcY: 20,
      srcW: 40,
      srcH: 20,
    );
    expect(place(p), contains(',x=30,y=20,w=20,h=20,'));
  });

  test('without a crop nothing is added to a whole image', () {
    final p = ImagePlacement(img, 2, 1, 4, 2, 2, 1, 6, 3);
    expect(p.cropped, isFalse);
    expect(place(p), isNot(contains('x=')));
  });

  test('copy carries the crop; sameAs sees a different one', () {
    final p = ImagePlacement(
      img,
      2,
      1,
      4,
      2,
      2,
      1,
      6,
      3, //
      srcX: 10,
      srcY: 20,
      srcW: 40,
      srcH: 20,
    );
    final c = p.copy();
    expect((c.srcX, c.srcY, c.srcW, c.srcH), (10, 20, 40, 20));
    expect(c.sameAs(p), isTrue);
    final q = ImagePlacement(
      img,
      2,
      1,
      4,
      2,
      2,
      1,
      6,
      3, //
      srcX: 11,
      srcY: 20,
      srcW: 40,
      srcH: 20,
    );
    expect(c.sameAs(q), isFalse);
  });

  test('a steady cropped placement sends nothing on the next frame; '
      'another crop is placed again', () {
    final hs = harness();
    void paint(int srcX) {
      hs.canvas.image(
        2,
        1,
        4,
        2,
        img,
        srcX: srcX,
        srcY: 20,
        srcW: 40,
        srcH: 20,
      );
    }

    paint(10);
    expect(hs.frame(), greaterThan(0));
    expect(hs.vt.images, hasLength(1));
    paint(10);
    expect(hs.frame(), 0);
    paint(12);
    expect(hs.frame(), greaterThan(0));
  });
}
