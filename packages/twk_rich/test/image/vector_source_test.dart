// A vector source is drawn again at the size and the density it is shown
// in, on the worker pool where it can be sent, on the app's isolate where
// not, and never scaled from pixels.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/image.dart';
import 'package:twk_rich/src/image/worker_jobs.dart';
import 'package:twk_test/twk_test.dart';

// a triangle with a slanted edge, 8 × 4 units
VectorPicture triangle() =>
    (PixelCanvas(8, 4)..fillPath(
          VectorPath()
            ..moveTo(0, 4)
            ..lineTo(8, 0)
            ..lineTo(8, 4)
            ..close(),
          const VectorPaint.solid(0xFFFFFFFF),
        ))
        .finish();

/// A renderer of the app's own: no pool can take it, and it says what it
/// was asked for.
final class Spy implements VectorRenderer {
  Spy(this.inner);

  final VectorPicture inner;
  final asked = <(int, int)>[];

  @override
  double get width => inner.width;

  @override
  double get height => inner.height;

  @override
  Bitmap render(
    int pixelWidth,
    int pixelHeight, {
    double x = 0,
    double y = 0,
    double? sourceWidth,
    double? sourceHeight,
  }) {
    asked.add((pixelWidth, pixelHeight));
    return inner.render(
      pixelWidth,
      pixelHeight,
      x: x,
      y: y,
      sourceWidth: sourceWidth,
      sourceHeight: sourceHeight,
    );
  }
}

Widget topLeft(Widget image) =>
    Align(alignment: Alignment.topLeft, child: image);

void main() {
  group('BlockImage.vector', () {
    test('draws for the pixels a cell of the mode holds', () {
      for (final mode in [
        BlockMode.half,
        BlockMode.quadrant,
        BlockMode.sextant,
        BlockMode.octant,
      ]) {
        final spy = Spy(triangle());
        BlockImage.vector(spy, columns: 8, rows: 2, mode: mode);
        // the box is 80 × 40 pixels of 10 × 20 cells, the picture's aspect
        // 2:1 fills it: a cell holds across × down pixels of the mode
        expect(
          spy.asked,
          [(8 * mode.across, 2 * mode.down)],
          reason: '$mode',
        );
      }
    });

    test('is the picture drawn at the density, not the pixels it takes '
        'blown up', () {
      final picture = triangle();
      final vector = BlockImage.vector(
        picture,
        columns: 16,
        rows: 4,
        mode: BlockMode.octant,
      );
      final drawn = BlockImage.fromPixels(
        picture.render(32, 16),
        mode: BlockMode.octant,
      );
      expect(vector.glyphs, drawn.glyphs);
      expect(vector.fgRgba, drawn.fgRgba);
      expect(vector.bgRgba, drawn.bgRgba);
      // the picture's 8 × 4 pixels scaled to the box are another picture
      final scaled = BlockImage(
        picture.render(8, 4),
        columns: 16,
        rows: 4,
        mode: BlockMode.octant,
      );
      expect(scaled.glyphs, isNot(vector.glyphs));
    });

    test('a cover fit crops the picture and draws what is shown only', () {
      final spy = Spy(triangle());
      BlockImage.vector(spy, columns: 4, rows: 4, fit: ImageFit.cover);
      expect(spy.asked, [(4, 8)]);
    });
  });

  group('in an app', () {
    testTwk('a half-block cell is drawn for 1 × 2 pixels and a resize '
        'draws it again at the new size', (t) async {
      final spy = Spy(triangle());
      Widget app(int width) =>
          topLeft(Image(ImageSource.vector(spy), width: width));
      await t.pumpWidget(app(8));
      expect(spy.asked.last, (8, 4), reason: '8 × 2 cells of 1 × 2 pixels');
      await t.pumpWidget(app(16));
      expect(spy.asked.last, (16, 8));
      await t.pumpWidget(app(4));
      expect(spy.asked.last, (4, 2));
    });

    testTwk('sextants have the density of sextants', (t) async {
      final spy = Spy(triangle());
      await t.pumpWidget(
        topLeft(
          Image(
            ImageSource.vector(spy),
            width: 8,
            blockMode: BlockMode.sextant,
          ),
        ),
      );
      expect(spy.asked.last, (16, 6), reason: '8 × 2 cells of 2 × 3 pixels');
    });

    testTwk('a sixel is drawn at the pixels of its box', (t) async {
      final spy = Spy(triangle());
      await t.pumpWidget(
        topLeft(Image(ImageSource.vector(spy), width: 8)),
        graphics: GraphicsProtocol.sixel,
      );
      // 80 × 40 pixels of box, its height in whole bands of six
      expect(spy.asked.last, (72, 36), reason: 'whole bands of six pixels');
    });

    testTwk('on a pool it is the same picture as without one', (t) async {
      final picture = triangle();
      String screen(TwkTester t) => t.lines.join('\n');
      await t.pumpWidget(
        topLeft(
          Image(ImageSource.vector(picture), width: 12, forceBlocks: true),
        ),
      );
      final plain = screen(t);
      final cache = ImageDecodeCache(pool: ImageWorkerPool.inline());
      addTearDown(cache.dispose);
      await t.pumpWidget(
        topLeft(
          Image(
            ImageSource.vector(picture),
            width: 12,
            forceBlocks: true,
            cache: cache,
          ),
        ),
      );
      await t.pump();
      await t.pump();
      expect(screen(t), plain);
      expect(plain.trim(), isNotEmpty);
    });

    testTwk('a renderer no worker can take is drawn on the isolate that paints '
        'even where the cache has a pool', (t) async {
      final spy = Spy(triangle());
      final cache = ImageDecodeCache(pool: ImageWorkerPool.inline());
      addTearDown(cache.dispose);
      await t.pumpWidget(
        topLeft(Image(ImageSource.vector(spy), width: 8, cache: cache)),
      );
      await t.pump();
      expect(spy.asked, isNotEmpty);
    });

    test('two equal sources are one renderer', () {
      final a = triangle();
      expect(ImageSource.vector(a), ImageSource.vector(a));
      expect(ImageSource.vector(a), isNot(ImageSource.vector(triangle())));
    });
  });

  group('pool jobs', () {
    test('a worker isolate makes the blocks and the sixel of a picture it '
        'is sent, as the app would', () async {
      final picture = triangle();
      final pool = ImageWorkerPool();
      addTearDown(pool.dispose);
      final source = makePoolSource(1, null, null, 0, picture.toTransfer());
      final box = makePoolBox(8, 2, CellSize.fallback, ImageFit.contain);
      final blocks = await pool.run(blocksTask, (
        source: source,
        box: box,
        mode: BlockMode.sextant.index,
      )).result;
      final here = BlockImage.vector(
        picture,
        columns: 8,
        rows: 2,
        mode: BlockMode.sextant,
      );
      expect(blocks!.glyphs, here.glyphs);
      expect(blocks.fgRgba, here.fgRgba);
      final sixel = await pool.run(scaledTask, (
        source: source,
        box: box,
        sixel: true,
      )).result;
      expect(sixel!.pixelWidth, 72);
      expect(sixel.columns, 8);
    });
  });
}
