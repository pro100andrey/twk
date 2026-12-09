// A block image with clear cells in an app: what is under them shows, after
// the image alone is painted again as after the whole app.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/image.dart';
import 'package:twk_test/twk_test.dart';

/// [width] × [height] pixels, clear on the left half, opaque red on the
/// right.
Bitmap _halfClear(int width, int height) {
  final b = Bitmap(width, height);
  for (var y = 0; y < height; y++) {
    for (var x = width ~/ 2; x < width; x++) {
      b.setPixel(x, y, 0xFFFF0000);
    }
  }
  return b;
}

void main() {
  testTwk('a clear cell shows the text under it, after the image is painted '
      'again alone', (t) async {
    await t.pumpWidget(
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 8,
          height: 1,
          child: Stack(
            children: [
              const Text('abcdefgh'),
              Image.bitmap(
                _halfClear(80, 20),
                width: 8,
                height: 1,
                forceBlocks: true,
              ),
            ],
          ),
        ),
      ),
    );
    String row() =>
        [for (var x = 0; x < 8; x++) t.cell(x, 0).text.padRight(1)].join();
    final first = row();
    expect(first.substring(0, 3), 'abc', reason: first);
    expect(first.substring(5), isNot(contains('f')), reason: first);

    t.renderObject<RenderImage>(find.byType(Image)).markNeedsPaint();
    await t.pump();
    expect(row(), first);
    expect(t.cell(0, 0).bg, 0, reason: "the text cell's own ground");
  });
}
