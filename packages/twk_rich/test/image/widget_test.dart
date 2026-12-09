// The Image widget in an app run by the tester: its size in cells, the
// image placed with each protocol as the emulator records it, the block
// fallback, fit and alignment, what it keeps between frames, and its
// sources.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/image.dart';
import 'package:twk_rich/src/image/zlib.dart';
import 'package:twk_test/twk_test.dart';

import 'fixtures.dart';
import 'gif_builder.dart';

const red = 0xFFFF0000;
const blue = 0xFF0000FF;

/// [width] × [height] pixels, [top] in the rows above [split] and [bottom]
/// in the rest, [left] in the columns left of [splitX] where given.
Bitmap picture(
  int width,
  int height, {
  int top = red,
  int bottom = red,
  int split = 0,
  int? left,
  int splitX = 0,
}) {
  final b = Bitmap(width, height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      b.setPixel(
        x,
        y,
        left != null && x < splitX ? left : (y < split ? top : bottom),
      );
    }
  }
  return b;
}

/// [image] at the top left of the screen, as big as it likes.
Widget topLeft(Widget image) =>
    Align(alignment: Alignment.topLeft, child: image);

/// The size the image was laid out at.
(int, int) sizeOf(TwkTester t) {
  final r = t.renderObject<RenderImage>(find.byType(Image));
  return (r.width, r.height);
}

List<String> shown(TwkTester t) => [for (final i in t.vt.images) '$i'];

/// What kitty was sent by each transmission (`a=T`): its keys and the
/// decoded data.
List<(Map<String, String>, Uint8List)> kittyTransmissions(TwkTester t) {
  final s = latin1.decode([for (final f in t.terminal.frames) ...f]);
  final out = <(Map<String, String>, Uint8List)>[];
  Map<String, String>? keys;
  StringBuffer? data;
  for (final m in RegExp(
    r'\x1b_G([^;\x1b]*)(?:;([^\x1b]*))?\x1b\\',
  ).allMatches(s)) {
    final k = {
      for (final kv in m[1]!.split(',').where((e) => e.contains('=')))
        kv.split('=')[0]: kv.split('=')[1],
    };
    if (data == null && k['a'] != 'T') {
      continue;
    }
    keys ??= k;
    (data ??= StringBuffer()).write(m[2] ?? '');
    if (k['m'] != '1') {
      out.add((keys, base64.decode('$data')));
      keys = null;
      data = null;
    }
  }
  return out;
}

/// The files iTerm2 was sent (`OSC 1337 ; File=...:base64 BEL`).
List<Uint8List> iterm2Files(TwkTester t) {
  final s = latin1.decode([for (final f in t.terminal.frames) ...f]);
  return [
    for (final m in RegExp(
      r'\x1b\]1337;File=[^:]*:([^\x07\x1b]*)',
    ).allMatches(s))
      base64.decode(m[1]!),
  ];
}

/// The JPEG file [jpeg] with an EXIF segment of [orientation] after its SOI.
Uint8List withOrientation(Uint8List jpeg, int orientation) {
  final seg = ByteData(32)
    ..setUint16(0, 0xFFE1)
    ..setUint16(2, 30)
    ..setUint8(4, 0x45)
    ..setUint8(5, 0x78)
    ..setUint8(6, 0x69)
    ..setUint8(7, 0x66)
    ..setUint16(10, 0x4D4D)
    ..setUint16(12, 42)
    ..setUint32(14, 8)
    ..setUint16(18, 1)
    ..setUint16(20, 0x0112)
    ..setUint16(22, 3)
    ..setUint32(24, 1)
    ..setUint16(28, orientation);
  return Uint8List.fromList([
    0xFF,
    0xD8,
    ...seg.buffer.asUint8List(),
    ...jpeg.sublist(2),
  ]);
}

/// The raster attributes of the sixel images sent: their size in pixels.
List<String> sixelSizes(TwkTester t) {
  final s = latin1.decode([for (final f in t.terminal.frames) ...f]);
  return [
    for (final m in RegExp(r'\x1bP0;1;0q"1;1;(\d+);(\d+)').allMatches(s))
      '${m[1]}x${m[2]}',
  ];
}

/// The color [argb] as the emulator's cells hold it.
int cellColor(int argb) =>
    Color.rgb(argb >> 16 & 0xFF, argb >> 8 & 0xFF, argb & 0xFF).value;

void main() {
  group('size', () {
    testTwk('as many cells as its pixels take, 10 × 20 where the terminal '
        'reports no cell size', (t) async {
      await t.pumpWidget(topLeft(Image.bitmap(picture(40, 40))));
      expect(sizeOf(t), (4, 2));
    });

    testTwk('at the cell size the terminal reports', (t) async {
      await t.pumpWidget(
        topLeft(Image.bitmap(picture(40, 40))),
        cellPixels: (8, 16),
      );
      expect(sizeOf(t), (5, 3));
    });

    testTwk('a width or a height given, the other follows by its aspect; '
        'both given, the box is theirs', (t) async {
      final b = picture(40, 40);
      await t.pumpWidget(topLeft(Image.bitmap(b, width: 8)));
      expect(sizeOf(t), (8, 4));
      await t.pumpWidget(topLeft(Image.bitmap(b, height: 1)));
      expect(sizeOf(t), (2, 1));
      await t.pumpWidget(topLeft(Image.bitmap(b, width: 10, height: 2)));
      expect(sizeOf(t), (10, 2));
    });

    testTwk('within the constraints, its aspect kept; tight ones are '
        'taken as they are', (t) async {
      await t.pumpWidget(topLeft(Image.bitmap(picture(1600, 800))));
      expect(sizeOf(t), (80, 20), reason: 'as wide as the screen');
      await t.pumpWidget(topLeft(Image.bitmap(picture(400, 2000))));
      expect(sizeOf(t), (10, 24), reason: 'as tall as the screen');
      await t.pumpWidget(
        topLeft(
          SizedBox(width: 20, height: 3, child: Image.bitmap(picture(40, 40))),
        ),
      );
      expect(sizeOf(t), (20, 3));
    });

    for (final (name, offset) in [('width', 6), ('height', 8)]) {
      testTwk('a file whose header says a $name of 0 is a FormatException in '
          'layout, not an UnsupportedError', (t) async {
        final gif = Uint8List.fromList(
          gifBytes(
            2,
            2,
            const [255, 0, 0, 0, 0, 255],
            // its first image of no size too: else the screen is that's
            [GifImage(0, 0, [])],
          ),
        );
        gif[offset] = 0;
        gif[offset + 1] = 0;
        // a minimum in both axes makes the layout scale by the aspect
        await t.pumpWidget(
          topLeft(
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 10, minHeight: 3),
              child: Image.memory(gif),
            ),
          ),
        );
        final errors = t.takeErrors();
        expect(errors, hasLength(1));
        expect(errors.single.error, isA<FormatException>());
      });
    }

    test('its intrinsic sizes follow from the other axis by its aspect', () {
      final r = RenderImage(ImageSource.bitmap(picture(40, 40)));
      expect(r.getMaxIntrinsicWidth(4), 8);
      expect(r.getMinIntrinsicWidth(4), 8);
      expect(r.getMaxIntrinsicHeight(8), 4);
      expect(r.getMinIntrinsicHeight(8), 4);
      expect(r.getMaxIntrinsicWidth(BoxConstraints.unbounded), 4);
      expect(r.getMaxIntrinsicHeight(BoxConstraints.unbounded), 2);
    });
  });

  group('protocols', () {
    for (final protocol in [
      GraphicsProtocol.kitty,
      GraphicsProtocol.sixel,
      GraphicsProtocol.iterm2,
    ]) {
      testTwk('${protocol.name}: placed in its cells, which stay blank', (
        t,
      ) async {
        await t.pumpWidget(
          topLeft(Image.bitmap(picture(40, 40))),
          graphics: protocol,
        );
        final id = protocol == GraphicsProtocol.kitty ? ' 1/1' : '';
        expect(shown(t), [startsWith('${protocol.name}$id 4x2 at (0, 0), ')]);
        expect(t.lines.take(2), ['', '']);
      });
    }

    testTwk('kitty: the pixels as they are, once; the terminal fits them to '
        'the cells', (t) async {
      await t.pumpWidget(
        topLeft(Image.bitmap(picture(35, 40))),
        graphics: GraphicsProtocol.kitty,
      );
      final (keys, data) = kittyTransmissions(t).single;
      final pixels = zlibCompresses
          ? zlibInflate(data)
          : decodePng(data).pixels;
      expect(keys['f'], zlibCompresses ? '32' : '100');
      expect(keys['s'], zlibCompresses ? '35' : null);
      expect(pixels, picture(35, 40).pixels);
    });

    testTwk('sixel: in whole bands of six pixels, no taller than its cells', (
      t,
    ) async {
      await t.pumpWidget(
        topLeft(Image.bitmap(picture(40, 40))),
        graphics: GraphicsProtocol.sixel,
      );
      expect(sixelSizes(t), ['36x36']);
      expect(shown(t), [startsWith('sixel 4x2 at (0, 0), ')]);
    });

    testTwk("none: half blocks in the image's colours", (t) async {
      final b = picture(40, 40, bottom: blue, split: 10);
      await t.pumpWidget(topLeft(Image.bitmap(b)));
      expect(shown(t), isEmpty);
      final upper = t.cell(0, 0);
      expect(
        (upper.text, upper.fg, upper.bg),
        (
          '▀',
          cellColor(red),
          cellColor(blue),
        ),
      );
      final lower = t.cell(3, 1);
      expect(
        (lower.text, lower.fg, lower.bg),
        (
          '▀',
          cellColor(blue),
          cellColor(blue),
        ),
      );
      expect(t.cell(4, 0).text, ' ', reason: 'past the image');
    });

    for (final mode in [
      BlockMode.quadrant,
      BlockMode.sextant,
      BlockMode.octant,
      BlockMode.braille,
      BlockMode.ascii,
    ]) {
      testTwk('none: ${mode.name}, cell for cell as '
          'BlockImage draws them', (t) async {
        final b = picture(40, 40, left: red, splitX: 15, bottom: blue);
        await t.pumpWidget(
          topLeft(Image.bitmap(b, blockMode: mode)),
        );
        final blocks = BlockImage(b, columns: 4, rows: 2, mode: mode);
        for (var row = 0; row < blocks.rows; row++) {
          for (var column = 0; column < blocks.columns; column++) {
            final want = blocks.cellAt(column, row);
            final got = t.cell(column, row);
            expect(
              (got.text, got.fg, got.bg),
              (
                want.glyph,
                want.fg == null ? 0 : cellColor(want.fg! | 0xFF000000),
                want.bg == null ? 0 : cellColor(want.bg! | 0xFF000000),
              ),
              reason: 'cell ($column, $row)',
            );
          }
        }
      });
    }

    testTwk('none: an octant past the Basic Multilingual Plane is one cell', (
      t,
    ) async {
      // 2 × 4 pixels, one red among blue: an octant of U+1CD00
      final b = Bitmap(2, 4);
      for (var y = 0; y < 4; y++) {
        for (var x = 0; x < 2; x++) {
          b.setPixel(x, y, x == 0 && y == 2 ? 0xFFFF0000 : 0xFF0000FF);
        }
      }
      await t.pumpWidget(
        topLeft(Image.bitmap(b, blockMode: BlockMode.octant)),
      );
      expect(t.cell(0, 0).text.runes.single, greaterThan(0xFFFF));
      expect(t.cell(1, 0).text, ' ');
    });

    testTwk('none: a transparent pixel leaves the cell under it as it is', (
      t,
    ) async {
      final b = picture(40, 40, bottom: 0, split: 10);
      await t.pumpWidget(
        Box(
          style: const Style(bg: Color.green),
          child: Stack(
            children: [
              const Column(children: [Text('abcd'), Text('efgh')]),
              topLeft(Image.bitmap(b)),
            ],
          ),
        ),
      );
      final upper = t.cell(0, 0);
      expect(
        (upper.text, upper.fg, upper.bg),
        (
          '▀',
          cellColor(red),
          Color.green.value,
        ),
      );
      final lower = t.cell(0, 1);
      expect((lower.text, lower.bg), ('e', Color.green.value));
    });

    testTwk('forceBlocks: blocks where the terminal shows images', (t) async {
      await t.pumpWidget(
        topLeft(Image.bitmap(picture(40, 40), forceBlocks: true)),
        graphics: GraphicsProtocol.kitty,
      );
      expect(shown(t), isEmpty);
      expect(t.cell(0, 0).text, '▀');
    });

    testTwk('blocks are made once for a source, a frame and a box, and kept '
        'while another source or box comes and goes', (t) async {
      final a = picture(40, 40);
      final b = picture(40, 40, bottom: blue);
      Widget at(Bitmap bitmap, [int? width]) => topLeft(
        SizedBox(
          width: width,
          child: Image.bitmap(bitmap, forceBlocks: true),
        ),
      );
      int made() => t.renderObject<RenderImage>(find.byType(Image)).blocksMade;

      await t.pumpWidget(at(a));
      expect(made(), 1);
      await t.pump();
      await t.pumpWidget(at(a));
      expect(made(), 1, reason: 'a steady frame makes none');

      // the source changes every frame, among two
      for (var i = 0; i < 6; i++) {
        await t.pumpWidget(at(i.isEven ? b : a));
      }
      expect(made(), 2, reason: 'a source shown before is not made again');

      // a drag: the box a cell wider and narrower
      for (var i = 0; i < 40; i++) {
        await t.pumpWidget(at(a, 10 + (i % 8 < 4 ? i % 4 : 4 - i % 4)));
      }
      expect(made(), 2 + 5, reason: 'one for each width, five of them');
    });

    testTwk('keepsUnderlay: only blocks with a transparent pixel keep what '
        'is under them', (t) async {
      bool keeps() =>
          t.renderObject<RenderImage>(find.byType(Image)).keepsUnderlay;

      await t.pumpWidget(
        topLeft(Image.bitmap(picture(40, 40), forceBlocks: true)),
      );
      expect(keeps(), isFalse);

      final clear = picture(40, 40);
      for (var x = 0; x < 20; x++) {
        for (var y = 0; y < 40; y++) {
          clear.setPixel(x, y, 0x00000000);
        }
      }
      await t.pumpWidget(topLeft(Image.bitmap(clear, forceBlocks: true)));
      expect(keeps(), isTrue);
    });

    testTwk('keepsUnderlay: an image sent to the terminal covers its cells', (
      t,
    ) async {
      final clear = picture(40, 40, top: 0);
      await t.pumpWidget(
        topLeft(Image.bitmap(clear)),
        graphics: GraphicsProtocol.kitty,
      );
      expect(shown(t), isNotEmpty);
      expect(
        t.renderObject<RenderImage>(find.byType(Image)).keepsUnderlay,
        isFalse,
      );
    });
  });

  testTwk('fit and alignment: placed in the cells the box leaves', (t) async {
    final b = picture(40, 40);
    final cases = {
      (ImageFit.contain, Alignment.center): '4x2 at (3, 0)',
      (ImageFit.contain, Alignment.topLeft): '4x2 at (0, 0)',
      (ImageFit.contain, Alignment.bottomRight): '4x2 at (6, 0)',
      (ImageFit.scaleDown, Alignment.center): '4x2 at (3, 0)',
      (ImageFit.cover, Alignment.center): '10x2 at (0, 0)',
      (ImageFit.fill, Alignment.center): '10x2 at (0, 0)',
    };
    for (final MapEntry(key: (fit, alignment), :value) in cases.entries) {
      final image = Image.bitmap(
        b,
        width: 10,
        height: 2,
        fit: fit,
        alignment: alignment,
      );
      await t.pumpWidget(topLeft(image), graphics: GraphicsProtocol.kitty);
      expect(shown(t), [
        matches('^kitty \\d+/\\d+ ${RegExp.escape(value)}, '),
      ], reason: '${fit.name} ${describeAlignment(alignment)}');
    }
  });

  testTwk('the image is placed again as it is until its box or a property '
      'changes, then placed again, never encoded anew', (t) async {
    final b = picture(40, 40);
    Widget app(String text, Image image) => topLeft(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [Text(text), image],
      ),
    );
    await t.pumpWidget(
      app('first', Image.bitmap(b, width: 4)),
      graphics: GraphicsProtocol.kitty,
    );
    await t.pumpWidget(app('second', Image.bitmap(b, width: 4)));
    expect(t.lines.first, 'second');
    expect(kittyTransmissions(t), hasLength(1), reason: 'repainted, same');
    await t.pumpWidget(app('second', Image.bitmap(b, width: 6)));
    expect(
      kittyTransmissions(t),
      hasLength(1),
      reason: 'a box of 6 × 3: placed again, not encoded',
    );
    expect(shown(t), [startsWith('kitty 1/1 6x3 at (0, 1), ')]);
    await t.pumpWidget(app('second', Image.bitmap(b, width: 6, fit: .fill)));
    expect(kittyTransmissions(t), hasLength(1), reason: 'another fit');
  });

  group('the default block mode', () {
    // a cell's 2 × 3 sextant pixels: blue on the left, red on the right; in
    // half blocks one pixel across, a half block in their mean
    final b = picture(10, 30, left: blue, splitX: 5);

    testTwk('half blocks where the terminal is not known to draw sextants', (
      t,
    ) async {
      await t.pumpWidget(topLeft(Image.bitmap(b)));
      expect(t.cell(0, 0).text, '▀');
    });

    testTwk('TWK_IMAGE_BLOCKS names the mode: sextant', (t) async {
      await t.pumpWidget(
        topLeft(Image.bitmap(b)),
        environment: {'TWK_IMAGE_BLOCKS': 'sextant'},
      );
      expect(t.cell(0, 0).text, isIn(['🬏', '🬷', '▌', '▐']));
      expect(t.cell(0, 0).text, isNot('▀'));
    });

    testTwk('TWK_IMAGE_BLOCKS: a name that is no mode is none', (t) async {
      await t.pumpWidget(
        topLeft(Image.bitmap(b)),
        environment: {'TWK_IMAGE_BLOCKS': 'auto'},
      );
      expect(t.cell(0, 0).text, '▀');
    });

    testTwk("the Image's own blockMode is over TWK_IMAGE_BLOCKS", (t) async {
      await t.pumpWidget(
        topLeft(Image.bitmap(b, blockMode: BlockMode.half)),
        environment: {'TWK_IMAGE_BLOCKS': 'sextant'},
      );
      expect(t.cell(0, 0).text, '▀');
    });
  });

  group('style table', () {
    testTwk('block images changing a thousand times leave no styles behind '
        'once swept', (t) async {
      // 4 × 2 cells, a different colour for each of the 16 pixels
      // each time: 16 styles a frame, none of which any later frame has
      for (var f = 0; f < 1000; f++) {
        final b = Bitmap(40, 40);
        for (var y = 0; y < 40; y++) {
          for (var x = 0; x < 40; x++) {
            b.setPixel(x, y, 0xFF000000 | (f * 40 + y ~/ 20 * 4 + x ~/ 10));
          }
        }
        await t.pumpWidget(topLeft(Image.bitmap(b)));
      }
      final styles = t.binding.twkApp.screen.styles;
      // swept when 4096 are live: far from the 16000 made
      expect(styles.length, lessThan(6000));
      t.binding.twkApp.screen.sweepIfDue();
      expect(styles.live, lessThan(5000));
    });
  });

  group('properties', () {
    testTwk('another blockMode draws the image again in its blocks', (
      t,
    ) async {
      // a cell's two by two quadrant pixels: blue on the left, red on the
      // right; one pixel, their mean, across in half blocks
      final b = picture(10, 20, left: blue, splitX: 5);
      await t.pumpWidget(topLeft(Image.bitmap(b)));
      expect(t.cell(0, 0).text, '▀');
      await t.pumpWidget(
        topLeft(Image.bitmap(b, blockMode: BlockMode.quadrant)),
      );
      expect(t.cell(0, 0).text, isIn(['▌', '▐']));
    });

    testTwk('blocks painted again with the rest of the app keep their '
        'colours', (t) async {
      final b = picture(10, 20, bottom: blue, split: 10);
      Widget app(String text) => topLeft(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [Text(text), Image.bitmap(b)],
        ),
      );
      await t.pumpWidget(app('first'));
      await t.pumpWidget(app('second'));
      expect(t.lines.first, 'second');
      final cell = t.cell(0, 1);
      expect(
        (cell.text, cell.fg, cell.bg),
        ('▀', cellColor(red), cellColor(blue)),
      );
    });

    testTwk('kitty: frames kept for a box stay when the box changes, under '
        'the limit, the new box sent; the cache lets the old ones go in a '
        'frame of their own', (t) async {
      final bytes = gifBytes(
        10,
        20,
        const [255, 0, 0, 0, 0, 255],
        [
          GifImage(10, 20, List.filled(200, 0), delayCs: 10),
          GifImage(10, 20, List.filled(200, 1), delayCs: 10),
        ],
        loop: 0,
      );
      Widget app(int width) => topLeft(Image.memory(bytes, width: width));
      await t.pumpWidget(
        app(4),
        graphics: GraphicsProtocol.kitty,
        duration: Duration.zero,
      );
      await t.pump(const Duration(milliseconds: 100));
      expect(t.vt.kittyImages.keys, {1, 2});
      await t.pumpWidget(app(6), duration: const Duration(milliseconds: 100));
      expect(
        t.vt.kittyImages.keys,
        {1, 2, 3, 4},
        reason: 'the frames of the old box stay, those of the new are sent',
      );
      t.binding.twkApp.screen.presenter.graphics.clear();
      await t.pump(const Duration(milliseconds: 100));
      expect(
        t.vt.kittyImages.keys,
        allOf(isNotEmpty, everyElement(greaterThan(2))),
        reason: 'the old box is let go of, the new box shows',
      );
    });

    testTwk('forceBlocks set and reset takes the image from the protocol to '
        'blocks and back', (t) async {
      final b = picture(40, 40);
      await t.pumpWidget(
        topLeft(Image.bitmap(b)),
        graphics: GraphicsProtocol.kitty,
      );
      expect(shown(t), hasLength(1));
      await t.pumpWidget(topLeft(Image.bitmap(b, forceBlocks: true)));
      expect(shown(t), isEmpty);
      expect(t.cell(0, 0).text, '▀');
      await t.pumpWidget(topLeft(Image.bitmap(b)));
      expect(shown(t), hasLength(1));
      expect(t.cell(0, 0).text, isNot('▀'));
    });

    test('another cell size lays the image out again at it', () {
      final r = RenderImage(ImageSource.bitmap(picture(40, 40)));
      expect(r.cell, CellSize.fallback);
      expect(r.getMaxIntrinsicWidth(BoxConstraints.unbounded), 4);
      r.cell = const CellSize(20, 20);
      expect(r.getMaxIntrinsicWidth(BoxConstraints.unbounded), 2);
    });

    testTwk('re-lays out when terminal reports a new live cellPixels size', (
      t,
    ) async {
      await t.pumpWidget(
        topLeft(Image.bitmap(picture(40, 40))),
        size: (80, 24),
        cellPixels: (10, 20),
      );
      expect(sizeOf(t), (4, 2));
      // CSI 48 ; 24 ; 80 ; 480 ; 1600 t -> 80x24 grid, 20x20 px cells.
      t.terminal.input(utf8.encode('\x1b[48;24;80;480;1600t'));
      await t.pump(const Duration(milliseconds: 50));
      expect(sizeOf(t), (2, 2));
    });

    testTwk("the render object takes the widget's properties and "
        'describes them', (t) async {
      final b = picture(40, 40);
      await t.pumpWidget(
        topLeft(
          Image(
            ImageSource.bitmap(b),
            width: 4,
            height: 3,
            fit: ImageFit.cover,
            alignment: Alignment.topLeft,
            blockMode: BlockMode.quadrant,
            forceBlocks: true,
          ),
        ),
      );
      final r = t.renderObject<RenderImage>(find.byType(Image));
      expect(
        (r.boxWidth, r.boxHeight, r.fit, r.alignment, r.blockMode),
        (4, 3, ImageFit.cover, Alignment.topLeft, BlockMode.quadrant),
      );
      expect(r.forceBlocks, isTrue);
      expect(r.source, ImageSource.bitmap(b));
      expect(
        r.describe().toStringDeep(),
        startsWith(
          'RenderImage ‹source: bitmap(40 × 40), width: 4, height: 3, '
          'fit: "cover", alignment: "topLeft", blockMode: "quadrant", '
          'forceBlocks: true, cell: "10×20", ',
        ),
      );
      await t.pumpWidget(topLeft(Image(ImageSource.bitmap(b))));
      expect(
        t
            .renderObject<RenderImage>(find.byType(Image))
            .describe()
            .toStringDeep(),
        startsWith('RenderImage ‹source: bitmap(40 × 40), cell: "10×20", '),
        reason: 'the defaults left out',
      );
    });
  });

  test('two sources are equal where they are the same bytes, the same path '
      'or the same bitmap, and say which', () {
    final bytes = Uint8List(4);
    final bitmap = picture(2, 2);
    expect(ImageSource.memory(bytes), ImageSource.memory(bytes));
    expect(
      ImageSource.memory(bytes).hashCode,
      ImageSource.memory(bytes).hashCode,
    );
    expect(ImageSource.memory(bytes), isNot(ImageSource.memory(Uint8List(4))));
    // paths made at run time, so that no two are the same constant
    ImageSource file(String name) => ImageSource.file('$name.png');
    expect(file('a'), file('a'));
    expect(file('a').hashCode, file('a').hashCode);
    expect(file('a'), isNot(file('b')));
    expect(ImageSource.bitmap(bitmap), ImageSource.bitmap(bitmap));
    expect(
      ImageSource.bitmap(bitmap).hashCode,
      ImageSource.bitmap(bitmap).hashCode,
    );
    expect(
      ImageSource.bitmap(bitmap),
      isNot(ImageSource.bitmap(picture(2, 2))),
    );
    expect('${ImageSource.memory(bytes)}', 'memory(4 bytes)');
    expect('${file('a')}', 'file(a.png)');
    expect('${ImageSource.bitmap(bitmap)}', 'bitmap(2 × 2)');
  });

  group('sources', () {
    testTwk('Image.memory: a PNG or a JPEG file', (t) async {
      final png = encodePng(picture(20, 20, bottom: blue, split: 10));
      await t.pumpWidget(topLeft(Image.memory(png)));
      expect(sizeOf(t), (2, 1));
      expect(
        (t.cell(0, 0).fg, t.cell(0, 0).bg),
        (
          cellColor(red),
          cellColor(blue),
        ),
      );
      await t.pumpWidget(topLeft(Image.memory(fixture('jpeg444.jpg'))));
      expect(sizeOf(t), (4, 2), reason: '37 × 23 pixels');
    });

    testTwk('Image.file: the file read when first laid out', (t) async {
      final dir = Directory.systemTemp.createTempSync('twk_image');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/red.png';
      File(path).writeAsBytesSync(encodePng(picture(30, 20)));
      await t.pumpWidget(topLeft(Image.file(path)));
      await waitUntil(
        () => sizeOf(t) == (3, 1),
        'the file read',
        between: () => t.pump(),
      );
      await t.pump();
      expect(t.cell(2, 0).fg, cellColor(red));
    });

    testTwk('a file that is no image, or none, is an error shown in its '
        'place', (t) async {
      await t.pumpWidget(
        topLeft(Image.memory(Uint8List.fromList(utf8.encode('not an image')))),
      );
      expect(t.lines.first, contains('Not a PNG, JPEG, GIF or WebP file'));
      await t.pumpWidget(topLeft(Image.file('/no/such/file.png')));
      await waitUntil(
        () => t.lines.first.contains('/no/such/file.png'),
        'the error of the read',
        between: () => t.pump(),
      );
      expect(t.takeErrors(), hasLength(2));
    });
  });

  group('on the wire', () {
    final png = encodePng(picture(30, 20, bottom: blue, split: 10));
    final jpeg = fixture('jpeg444.jpg');
    final jpeg6 = withOrientation(jpeg, 6);

    Future<void> pump(TwkTester t, Image image, GraphicsProtocol g) =>
        t.pumpWidget(topLeft(image), graphics: g);

    Uint8List raw(Map<String, String> keys, Uint8List data) =>
        keys['f'] == '32' ? zlibInflate(data) : decodePng(data).pixels;

    testTwk('kitty: a PNG goes as it is', (t) async {
      await pump(t, Image.memory(png, width: 6), GraphicsProtocol.kitty);
      final (keys, data) = kittyTransmissions(t).single;
      expect(keys['f'], '100');
      expect(data, png);
    });

    testTwk('kitty: a JPEG is decoded once and sent whole', (t) async {
      await pump(t, Image.memory(jpeg, width: 6), GraphicsProtocol.kitty);
      final (keys, data) = kittyTransmissions(t).single;
      expect(keys['f'], zlibCompresses ? '32' : '100');
      expect(raw(keys, data), decodeImage(jpeg).pixels);
      if (zlibCompresses) {
        expect((keys['s'], keys['v']), ('37', '23'));
        expect(keys['o'], 'z');
      }
    });

    testTwk('kitty: a JPEG of orientation 6 is sent turned', (t) async {
      await pump(t, Image.memory(jpeg6, width: 6), GraphicsProtocol.kitty);
      final (keys, data) = kittyTransmissions(t).single;
      expect(raw(keys, data), decodeImage(jpeg6).pixels);
      expect(decodeImage(jpeg6).width, 23);
      if (zlibCompresses) {
        expect((keys['s'], keys['v']), ('23', '37'));
      }
    });

    testTwk('iTerm2: a PNG and a JPEG of orientation 1 go as they are', (
      t,
    ) async {
      await pump(t, Image.memory(png, width: 6), GraphicsProtocol.iterm2);
      expect(iterm2Files(t).single, png);
      await pump(t, Image.memory(jpeg, width: 6), GraphicsProtocol.iterm2);
      expect(iterm2Files(t).last, jpeg);
    });

    testTwk('iTerm2: a JPEG of orientation 6 is sent turned, as a PNG', (
      t,
    ) async {
      await pump(t, Image.memory(jpeg6, width: 6), GraphicsProtocol.iterm2);
      final sent = iterm2Files(t).single;
      expect(ImageFormat.of(sent), ImageFormat.png);
      expect(decodePng(sent).pixels, decodeImage(jpeg6).pixels);
    });

    testTwk('a resize or another fit places the image again: no encode', (
      t,
    ) async {
      for (final g in [GraphicsProtocol.kitty, GraphicsProtocol.iterm2]) {
        for (final source in [png, jpeg]) {
          final count = g == GraphicsProtocol.kitty
              ? () => kittyTransmissions(t).length
              : () => iterm2Files(t).length;
          await pump(t, Image.memory(source, width: 4), g);
          final before = count();
          await pump(t, Image.memory(source, width: 8), g);
          await pump(t, Image.memory(source, width: 8, height: 2), g);
          await pump(
            t,
            Image.memory(source, width: 8, height: 2, fit: .fill),
            g,
          );
          expect(count(), before, reason: '${g.name}: no encode');
        }
      }
    });

    testTwk('kitty: a cover fit crops the source, which is sent whole', (
      t,
    ) async {
      await pump(
        t,
        Image.memory(png, width: 6, height: 1, fit: .cover),
        GraphicsProtocol.kitty,
      );
      final (keys, data) = kittyTransmissions(t).single;
      expect(data, png);
      final s = latin1.decode([for (final f in t.terminal.frames) ...f]);
      expect(s, matches(r'a=T[^;]*,x=0,y=\d+,w=30,h=\d+'));
    });
  });
}
