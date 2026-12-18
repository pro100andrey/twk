// The instance data of a frame, over a real emulator and a painter that
// records what it was asked to draw.
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart' show TextMode;
import 'package:twk_term/emulator.dart';
import 'package:twk_web/src/terminal/model/metrics.dart';
import 'package:twk_web/src/terminal/model/screen_view.dart';
import 'package:twk_web/src/terminal/render/frame_builder.dart';
import 'package:twk_web/src/terminal/render/shapes.dart';

final class _Painted {
  _Painted(this.kind, this.x, this.y, this.w, this.what, this.flags);
  final String kind;
  final int x;
  final int y;
  final int w;
  final Object what;
  final String flags;
}

final class _Recorder implements GlyphPainter {
  final painted = <_Painted>[];

  @override
  void text(
    int x,
    int y,
    int width,
    int height,
    String text, {
    required bool bold,
    required bool italic,
    required bool color,
  }) => painted.add(
    _Painted(
      'text',
      x,
      y,
      width,
      text,
      '${bold ? 'b' : ''}${italic ? 'i' : ''}${color ? 'c' : ''}',
    ),
  );

  @override
  void shape(int x, int y, int width, int height, GlyphShape shape) =>
      painted.add(_Painted('shape', x, y, width, shape, ''));
}

void main() {
  final metrics = Metrics(advance: 8, lineHeight: 16);
  late TerminalEmulator em;
  late ScreenView view;
  late _Recorder painter;
  late FrameBuilder builder;
  late Uint32List out;

  void setUp0({int width = 10, int height = 3, int atlas = 128}) {
    em = TerminalEmulator(
      width: width,
      height: height,
      textMode: TextMode.graphemes,
    );
    view = ScreenView(em);
    painter = _Recorder();
    builder = FrameBuilder(painter)..configure(metrics, atlas, atlas);
    out = Uint32List(width * height * kInstanceWords);
  }

  void build([int y = 0]) {
    view.update();
    builder.buildRow(view, y, out, y * view.columns * kInstanceWords);
  }

  int slotAt(int x, [int y = 0]) =>
      out[(y * view.columns + x) * kInstanceWords] & kNoSlot;
  int wordAt(int x, int i, [int y = 0]) =>
      out[(y * view.columns + x) * kInstanceWords + i];

  setUp(setUp0);

  test('a glyph is drawn into the atlas once, wherever it is used', () {
    em.feedText('abab');
    build();
    expect(painter.painted.map((p) => p.what), ['a', 'b']);
    expect(slotAt(0), slotAt(2));
    expect(slotAt(1), slotAt(3));
    expect(slotAt(0), isNot(slotAt(1)));
    build();
    expect(painter.painted, hasLength(2), reason: 'a second frame draws none');
  });

  test('a blank, an unwritten cell and a hidden one have no glyph', () {
    em.feedText('a b\x1b[8mc');
    build();
    expect(slotAt(1), kNoSlot);
    expect(slotAt(3), kNoSlot);
    expect(slotAt(5), kNoSlot);
    expect(slotAt(0), isNot(kNoSlot));
  });

  test('the slot is where the atlas puts the glyph, in cells', () {
    em.feedText('xy');
    build();
    // 128 / 8 = 16 slots across; the first glyph is slot 0, at pixel 0,0
    expect(painter.painted[0].x, 0);
    expect(painter.painted[0].y, 0);
    expect(painter.painted[1].x, 8);
    expect(painter.painted[1].w, 8);
    expect(slotAt(0), 0);
    expect(slotAt(1), 1);
  });

  test('bold and italic are glyphs of their own', () {
    em.feedText('a\x1b[1ma\x1b[3ma\x1b[22ma');
    build();
    expect(painter.painted.map((p) => p.flags), ['', 'b', 'bi', 'i']);
    expect({slotAt(0), slotAt(1), slotAt(2), slotAt(3)}, hasLength(4));
  });

  test("colors are the style's, dim is blended, reverse swaps", () {
    em.feedText('\x1b[38;2;200;100;50;48;2;0;0;100ma\x1b[2mb\x1b[22;7mc');
    build();
    expect(wordAt(0, 1), 0xC86432);
    expect(wordAt(0, 2), 0x000064);
    // dim: halfway to the background
    expect(wordAt(1, 1), blend(0xC86432, 0x000064));
    // reverse: text on the background's color
    expect(wordAt(2, 1), 0x000064);
    expect(wordAt(2, 2), 0xC86432);
  });

  test('a color glyph and a blink are bits of word 0', () {
    em.feedText('\x1b[5ma\x1b[25m\u{1F600}');
    build();
    expect(wordAt(0, 0) & kBlinkBit, kBlinkBit);
    expect(wordAt(0, 0) & kColorBit, 0);
    expect(wordAt(1, 0) & kColorBit, kColorBit);
    expect(wordAt(1, 0) & kBlinkBit, 0);
  });

  test('a wide glyph takes two slots, one a cell, drawn two cells wide', () {
    em.feedText('日');
    build();
    expect(painter.painted, hasLength(1));
    expect(painter.painted[0].w, 16);
    expect(slotAt(1), slotAt(0) + 1);
    expect(wordAt(0, 0) & kColorBit, 0, reason: 'CJK is a mask');
  });

  test('both halves of a color emoji say color', () {
    em.feedText('\u{1F600}');
    build();
    expect(wordAt(0, 0) & kColorBit, kColorBit);
    expect(wordAt(1, 0) & kColorBit, kColorBit);
    expect(painter.painted[0].flags, 'c');
  });

  test('a cluster is one atlas entry', () {
    em.feedText('éé');
    build();
    expect(painter.painted, hasLength(1));
    expect(painter.painted[0].what, 'é');
    expect(slotAt(0), slotAt(1));
  });

  test('box drawing and blocks are shapes, not text', () {
    em.feedText('─█a');
    build();
    expect(painter.painted.map((p) => p.kind), ['shape', 'shape', 'text']);
    final shape = painter.painted[1].what as GlyphShape;
    expect(shape.rects.toList(), [0, 0, 8, 16, 255]);
  });

  test('a decoration is a slot of its own, one for the same lines', () {
    em.feedText('\x1b[4ma\x1b[24;9mb\x1b[0m\x1b[4:3mc\x1b[4ma');
    build();
    final deco = [for (var x = 0; x < 4; x++) wordAt(x, 3)];
    expect(deco[0], isNot(kNoSlot));
    expect(deco[1], isNot(kNoSlot));
    expect(deco[2], isNot(kNoSlot));
    expect(deco[3], deco[0], reason: 'a single underline again');
    expect({deco[0], deco[1], deco[2]}, hasLength(3));
    final shapes = painter.painted.where((p) => p.kind == 'shape').toList();
    expect(shapes, hasLength(3));
  });

  test('a cell without decoration has none', () {
    em.feedText('a');
    build();
    expect(wordAt(0, 3), kNoSlot);
  });

  test("the underline color is the text's unless the style sets one", () {
    em.feedText('\x1b[4;31ma\x1b[58;2;1;2;3mb');
    build();
    expect(wordAt(0, 4), wordAt(0, 1));
    expect(wordAt(1, 4), 0x010203);
  });

  test('a full atlas says so, and a reset makes room', () {
    // 16 pixels wide: two slots, a row of cells
    setUp0(atlas: 16);
    builder.configure(metrics, 16, 16); // 2 x 1 slots
    em.feedText('abc');
    build();
    expect(builder.overflowed, isTrue);
    expect(slotAt(2), kNoSlot);
    builder.resetAtlas();
    expect(builder.overflowed, isFalse);
    em.feedText('\r\x1b[Kc');
    build();
    expect(slotAt(0), isNot(kNoSlot));
  });

  test('a sweep of the glyph table drops the atlas: its ids name others', () {
    em.feedText('é');
    build();
    expect(painter.painted, hasLength(1));
    final before = em.glyphs.sweeps;
    em.glyphs.sweepWordRows((row) {});
    expect(em.glyphs.sweeps, isNot(before));
    em.feedText('\r\x1b[2Kä');
    build();
    expect(painter.painted.last.what, 'ä');
    expect(painter.painted, hasLength(2));
  });

  test('every row of a frame is built into its place in the buffer', () {
    em.feedText('ab\r\ncd\r\nef');
    view.update();
    for (var y = 0; y < 3; y++) {
      builder.buildRow(view, y, out, y * 10 * kInstanceWords);
    }
    expect(slotAt(0), isNot(slotAt(0, 1)));
    expect({for (var y = 0; y < 3; y++) slotAt(0, y)}, hasLength(3));
  });
}
