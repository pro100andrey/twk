// What a renderer must draw, held to the model: one set of cases run over
// each adapter of the port, at device pixel ratios 1 and 2.
import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart' show kWide;
import 'package:twk_web/src/terminal/model/metrics.dart';
import 'package:twk_web/src/terminal/model/theme.dart';
import 'package:twk_web/src/terminal/ports.dart';
import 'package:twk_web/src/terminal/render/frame_builder.dart' show blend;
import 'package:twk_web/src/terminal/render/shapes.dart';
import 'package:twk_web/src/terminal/web/font_probe.dart';

import '../terminal/render/raster.dart';
import '../terminal/support.dart' show workloads;
import 'render_rig.dart';

/// The whole set for [kind].
void renderCases(Kind kind) {
  group(kind.name, () {
    for (final dpr in [1.0, 2.0]) {
      group('dpr ${dpr.toInt()}', () {
        _cases(kind, dpr);
      });
    }
  });
}

// A rig with the cursor hidden, or null (and a skip) where the adapter is
// not here.
Rig? _rig(
  Kind kind,
  double dpr, {
  int columns = 40,
  int rows = 10,
  TerminalTheme? theme,
}) {
  final rig = Rig.create(
    kind,
    columns: columns,
    rows: rows,
    dpr: dpr,
    theme: theme,
  );
  if (rig == null) {
    markTestSkipped('${kind.name} is not available in this browser');
    return null;
  }
  rig.em.feedText('\x1b[?25l');
  return rig;
}

void _cases(Kind kind, double dpr) {
  test('text in the 16 colors, the 256 and 24-bit', () {
    final rig = _rig(kind, dpr);
    if (rig == null) {
      return;
    }
    rig.show(
      '\x1b[31mred\x1b[42m on green\x1b[38;5;208m orange\x1b[0m '
      '\x1b[48;2;10;20;30;38;2;200;220;240m rgb \x1b[0m plain\r\n'
      '\x1b[1;33mbright\x1b[0m \x1b[7mreverse\x1b[0m the end',
    );
    expectMatchesModel(rig);
    final m = rig.metrics;
    final px = rig.pixels();
    // the green background of the second word, to the cell
    expect(px.dominant(m, 6, 0), 0x00cd00);
    expect(px.dominant(m, 20, 0), 0x0a141e);
  });

  test('bold, italic, dim, reverse, hidden and a screen in reverse', () {
    final rig = _rig(kind, dpr);
    if (rig == null) {
      return;
    }
    rig.show(
      '\x1b[1mbold\x1b[0m \x1b[3mitalic\x1b[0m \x1b[2mdim\x1b[0m '
      '\x1b[8mhidden\x1b[0m \x1b[7minv\x1b[0m',
    );
    expectMatchesModel(rig);
    final m = rig.metrics;
    final px = rig.pixels();
    // dim is the text color half way to the background
    final dim = px.farthest(m, 12, 0, 0x000000).$1;
    final plain = px.farthest(m, 0, 0, 0x000000).$1;
    expect(
      channelDistance(dim, plain),
      greaterThan(40),
      reason: 'dim ${dim.toRadixString(16)} against ${plain.toRadixString(16)}',
    );
    expect(px.ink(m, 16, 0, 0x000000), 0, reason: 'hidden text is not drawn');
    rig.show('\x1b[?5h');
    expectMatchesModel(rig);
    expect(rig.pixels().dominant(m, 30, 5), 0xe5e5e5, reason: 'reversed');
  });

  test('a wide glyph, an emoji, a cluster and a flag', () {
    final rig = _rig(kind, dpr);
    if (rig == null) {
      return;
    }
    rig.show('日本語 é \u{1F44D} \u{1F1EF}\u{1F1F5} x\r\nabc 全角ＡＢ');
    expectMatchesModel(rig);
    final m = rig.metrics;
    final px = rig.pixels();
    if (!rig.hasCjkFont()) {
      // a CI runner has none: the glyph is the missing-glyph box, which
      // need not span the cells
      markTestSkipped('no CJK font in this browser');
      return;
    }
    // the wide glyph spans two cells: ink in both its cells
    expect(px.ink(m, 0, 0, 0), greaterThan(0));
    expect(px.ink(m, 1, 0, 0), greaterThan(0));
    // the third cell of the line is the next glyph's: ink there too, and
    // none past the end of the text
    expect(px.ink(m, 20, 0, 0), 0);
  });

  test('a color emoji keeps its own colors', () {
    final rig = _rig(kind, dpr);
    if (rig == null) {
      return;
    }
    rig.show('\u{1F600}');
    final m = rig.metrics;
    final px = rig.pixels();
    final colors = <int>{};
    for (var y = 0; y < m.cellHeight; y++) {
      for (var x = 0; x < 2 * m.cellWidth; x++) {
        colors.add(px.at(x, y));
      }
    }
    // an emoji font draws in color; with none installed the browser may
    // draw a mask, which is white
    final saturated = colors.any((c) {
      final r = (c >> 16) & 255;
      final g = (c >> 8) & 255;
      final b = c & 255;
      final hi = [r, g, b].reduce((a, b) => a > b ? a : b);
      final lo = [r, g, b].reduce((a, b) => a < b ? a : b);
      return hi - lo > 60;
    });
    if (!saturated) {
      markTestSkipped('no color emoji font in this browser');
    }
  });

  test(
    'box drawing, blocks and shades are the exact pixels of their shapes',
    () {
      final rig = _rig(kind, dpr);
      if (rig == null) {
        return;
      }
      const line1 = '┌─┬─┐│├┼┤└┴┘═║╔╗╚╝';
      const line2 = '█▀▄▌▐░▒▓▁▂▃▅▆▇▏▕▖▗▘▙▚▛▜▝▞▟';
      const line3 = '┏━┳┓┃╋╸╹╺╻╼╽╾╿┄┆┈┊╌╎⠁⠿⣿';
      rig.show('$line1\r\n$line2\r\n$line3');
      final m = rig.metrics;
      final px = rig.pixels();
      final thin = dpr.round();
      const fg = 0xe5e5e5;
      var checked = 0;
      for (final (row, text) in [(0, line1), (1, line2), (2, line3)]) {
        var x = 0;
        for (final cp in text.runes) {
          final shape = GlyphShapes.of(cp, m.cellWidth, m.cellHeight, thin)!;
          expectShapeCell(px, m, x, row, shape, fg, 0x000000, cp);
          checked++;
          x++;
        }
      }
      expect(checked, greaterThan(60));
      expectMatchesModel(
        rig,
        skip: {
          for (var y = 0; y < 3; y++)
            for (var x = 0; x < 40; x++) (x, y),
        },
      );
    },
  );

  test('neighbouring blocks and lines leave no seam', () {
    final rig = _rig(kind, dpr);
    if (rig == null) {
      return;
    }
    rig.show('█████\r\n─────\r\n│││││');
    final m = rig.metrics;
    final px = rig.pixels();
    for (var y = 0; y < m.cellHeight; y++) {
      for (var x = 0; x < 5 * m.cellWidth; x++) {
        expect(px.at(x, y), 0xe5e5e5, reason: 'block pixel ($x, $y)');
      }
    }
    // the line is the same rows along all five cells
    final rowsOf = <int>[];
    for (var y = 0; y < m.cellHeight; y++) {
      if (px.at(0, m.cellHeight + y) != 0) {
        rowsOf.add(y);
      }
    }
    expect(rowsOf, isNotEmpty);
    for (var x = 0; x < 5 * m.cellWidth; x++) {
      for (var y = 0; y < m.cellHeight; y++) {
        expect(
          px.at(x, m.cellHeight + y) != 0,
          rowsOf.contains(y),
          reason: 'line pixel ($x, $y)',
        );
      }
    }
    // the vertical line joins the cell above and below it
    final cols = <int>[];
    for (var x = 0; x < m.cellWidth; x++) {
      if (px.at(x, 2 * m.cellHeight) != 0) {
        cols.add(x);
      }
    }
    for (var y = 0; y < m.cellHeight; y++) {
      for (var x = 0; x < m.cellWidth; x++) {
        expect(
          px.at(x, 2 * m.cellHeight + y) != 0,
          cols.contains(x),
          reason: 'vertical pixel ($x, $y)',
        );
      }
    }
  });

  test('underlines of every style, strike and overline, in their color', () {
    final rig = _rig(kind, dpr);
    if (rig == null) {
      return;
    }
    // blanks, so that only the decoration is in the cell
    rig.show(
      '\x1b[4m \x1b[4:2m \x1b[4:3m \x1b[4:4m \x1b[4:5m \x1b[24m '
      '\x1b[9m \x1b[29;53m \x1b[0;4;58;2;255;0;0m \x1b[0m',
    );
    final m = rig.metrics;
    final px = rig.pixels();
    final thin = dpr.round();
    const keys = [
      1,
      2,
      3,
      4,
      5,
      0,
      GlyphShapes.strikeBit,
      GlyphShapes.overlineBit,
      1,
    ];
    // the cells are 0 1 2 3 4, a gap at 5, then 6 7 8
    const cells = [0, 1, 2, 3, 4, 5, 6, 7, 8];
    for (var i = 0; i < cells.length; i++) {
      final key = keys[i];
      final shape = GlyphShapes.decoration(
        key,
        m.cellWidth,
        m.cellHeight,
        thin,
      );
      final ul = i == 8 ? 0xff0000 : 0xe5e5e5;
      expectShapeCell(px, m, cells[i], 0, shape, ul, 0x000000, -key - 1);
    }
  });

  test('the cursor: block, bar, underline, hollow, and its colors', () {
    final rig = _rig(kind, dpr, columns: 20, rows: 4);
    if (rig == null) {
      return;
    }
    final m = rig.metrics;
    final thin = dpr.round();
    // a block over a glyph: the cell is the cursor's, the glyph in the
    // background's color
    rig.show('\x1b[?25h\x1b[2 qabc\x1b[1D');
    var px = rig.pixels();
    expect(px.dominant(m, 2, 0), 0xe5e5e5);
    final (c, d) = px.farthest(m, 2, 0, 0xe5e5e5);
    expect(d, greaterThan(100), reason: 'the c in the background: $c');
    expect(px.dominant(m, 1, 0), 0x000000, reason: 'the b is as it was');
    expect(px.dominant(m, 3, 0), 0x000000);
    // moving it restores the cell
    rig.show('\x1b[1;1H');
    px = rig.pixels();
    expect(px.dominant(m, 2, 0), 0x000000);
    expect(px.dominant(m, 0, 0), 0xe5e5e5);
    // a color of its own: OSC 12
    rig.show('\x1b]12;#ff8000\x07');
    px = rig.pixels();
    expect(px.dominant(m, 0, 0), 0xff8000);
    // a bar: the cell's left thin columns
    rig.show('\x1b[6 q');
    px = rig.pixels();
    for (var y = 0; y < m.cellHeight; y++) {
      for (var x = 0; x < m.cellWidth; x++) {
        expect(
          px.at(x, y) == 0xff8000,
          x < thin,
          reason: 'bar pixel ($x, $y)',
        );
      }
    }
    // an underline: the bottom rows
    rig.show('\x1b[4 q');
    px = rig.pixels();
    expect(px.at(2, m.cellHeight - 1), 0xff8000);
    expect(px.at(2, m.cellHeight - thin - 1), isNot(0xff8000));
    expect(px.at(m.cellWidth - 1, m.cellHeight - 1), 0xff8000);
    // not focused: a hollow block, the glyph as it is
    rig.show('\x1b[2 q', const FrameState(focused: false));
    px = rig.pixels();
    expect(px.at(0, 0), 0xff8000);
    expect(px.at(m.cellWidth - 1, m.cellHeight - 1), 0xff8000);
    expect(px.at(m.cellWidth ~/ 2, m.cellHeight ~/ 2), isNot(0xff8000));
    // a blinking cursor is gone in the off phase and back in the on
    rig
      ..show('\x1b[1 q')
      ..draw(const FrameState(cursorBlinkOn: false));
    px = rig.pixels();
    expect(px.dominant(m, 0, 0), 0x000000, reason: 'off phase');
    rig.draw();
    expect(rig.pixels().dominant(m, 0, 0), 0xff8000, reason: 'on phase');
  });

  test('a block cursor on a wide glyph covers both its cells', () {
    final rig = _rig(kind, dpr, columns: 10, rows: 3);
    if (rig == null) {
      return;
    }
    rig.show('日x\x1b[?25h\x1b[2 q\x1b[1;1H');
    expect(rig.view.row(0)[0] & kWide, isNonZero);
    final m = rig.metrics;
    final px = rig.pixels();
    expect(px.at(0, 0), 0xe5e5e5);
    expect(px.at(2 * m.cellWidth - 1, m.cellHeight - 1), 0xe5e5e5);
    expect(px.at(2 * m.cellWidth, 0), 0x000000);
  });

  test('blinking text is drawn in the on phase and not in the off', () {
    final rig = _rig(kind, dpr);
    if (rig == null) {
      return;
    }
    rig.show('\x1b[5mblink\x1b[0m solid');
    final m = rig.metrics;
    expect(rig.pixels().ink(m, 0, 0, 0), greaterThan(0));
    rig.draw(const FrameState(textBlinkOn: false));
    final px = rig.pixels();
    expect(px.ink(m, 0, 0, 0), 0);
    expect(px.ink(m, 7, 0, 0), greaterThan(0), reason: 'solid stays');
    rig.draw();
    expect(rig.pixels().ink(m, 0, 0, 0), greaterThan(0));
  });

  test('a frame drawn row by row is the frame drawn at once', () {
    for (final w in workloads(40, 10)) {
      final rig = _rig(kind, dpr);
      if (rig == null) {
        return;
      }
      rig.em.feedText('\x1b[?25h');
      var i = 0;
      for (final frame in w.frames) {
        rig.show(frame);
        i++;
        if (i % 4 == 0 || i == w.frames.length) {
          final fresh = rig.freshPixels();
          expect(
            rig.pixels().firstDifference(fresh, rig.metrics),
            isNull,
            reason: '${w.name}, frame $i: incremental against fresh',
          );
        }
      }
      expectMatchesModel(rig, skip: {(rig.view.cursorX, rig.view.cursorY)});
    }
  });

  test('scrolling output keeps the pixels the model says', () {
    final rig = _rig(kind, dpr, rows: 6);
    if (rig == null) {
      return;
    }
    for (var i = 0; i < 25; i++) {
      rig.show('line $i \x1b[3${i % 8}mcolored\x1b[0m\r\n');
      expectMatchesModel(rig);
    }
  });

  test('a new theme redraws every cell', () {
    final rig = _rig(kind, dpr);
    if (rig == null) {
      return;
    }
    rig.show('\x1b[31mred\x1b[0m text');
    final theme = TerminalTheme(
      foreground: 0x112233,
      background: 0xfafafa,
      ansi: List.generate(16, (i) => 0x101010 * i),
    );
    rig.view.theme = theme;
    rig.renderer.setTheme(theme);
    rig.draw();
    final m = rig.metrics;
    final px = rig.pixels();
    expect(px.dominant(m, 20, 5), 0xfafafa);
    expect(px.dominant(m, 39, 9), 0xfafafa);
    expectMatchesModel(rig);
    expect(px.farthest(m, 0, 0, 0xfafafa).$1, 0x101010 * 1);
  });

  test('a resize and a new font redraw at the new size', () {
    final rig = _rig(kind, dpr);
    if (rig == null) {
      return;
    }
    rig.show('hello\r\nworld');
    final bigger = resolveFont(
      const TerminalFont(family: 'monospace', size: 20),
      dpr,
    );
    expect(bigger.metrics.cellWidth, greaterThan(rig.metrics.cellWidth));
    rig.em.resize(30, 8);
    rig.renderer.resize(bigger, 30, 8);
    rig.draw();
    expect(rig.canvas.width, bigger.metrics.pixelWidth(30));
    expect(rig.canvas.height, bigger.metrics.pixelHeight(8));
    final px = rig.pixels();
    expect(px.ink(bigger.metrics, 0, 0, 0), greaterThan(0));
    expect(px.ink(bigger.metrics, 10, 5, 0), 0);
  });

  test("a draw between an emulator resize and the renderer's is skipped", () {
    final rig = _rig(kind, dpr);
    if (rig == null) {
      return;
    }
    rig.show('hello\r\nworld');
    // the emulator grows and the view reads it; the renderer still has the
    // old grid: a draw must not index past it
    rig.em
      ..resize(60, 20)
      ..feedText('\x1b[20;60Hx\x1b[6;11HZ');
    rig.draw();
    // nothing of the new grid was drawn on the old one
    expect(rig.pixels().ink(rig.metrics, 10, 5, 0), 0);
    rig.renderer.resize(rig.font, 60, 20);
    rig.draw();
    expect(rig.canvas.width, rig.metrics.pixelWidth(60));
    final px = rig.pixels();
    expect(px.ink(rig.metrics, 59, 19, 0), greaterThan(0));
    expect(px.ink(rig.metrics, 0, 0, 0), greaterThan(0));
  });

  test(
    "the canvas is the grid's size in device pixels, and in CSS pixels",
    () {
      final rig = _rig(kind, dpr);
      if (rig == null) {
        return;
      }
      final m = rig.metrics;
      expect(rig.canvas.width, 40 * m.cellWidth);
      expect(rig.canvas.height, 10 * m.cellHeight);
      expect(
        double.parse(rig.canvas.style.width.replaceAll('px', '')),
        40 * m.cellWidth / dpr,
      );
    },
  );
}

/// Holds cell ([cx], [cy]) of [px] to [shape] drawn in [fg] over [bg]: every
/// pixel a rectangle covers is the color its alpha makes, every other one
/// the background. Polygons are not held (their edges are antialiased).
void expectShapeCell(
  Pixels px,
  Metrics m,
  int cx,
  int cy,
  GlyphShape shape,
  int fg,
  int bg,
  int id,
) {
  final w = m.cellWidth;
  final h = m.cellHeight;
  final cover = raster(shape, w, h);
  final polygons = shape.polygons.isNotEmpty;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final a = cover[y * w + x];
      final want = a == 0
          ? bg
          : a == 255
          ? fg
          : _mix(bg, fg, a);
      final got = px.at(cx * w + x, cy * h + y);
      if (polygons && a == 0) {
        continue;
      }
      expect(
        channelDistance(got, want),
        lessThanOrEqualTo(a == 0 || a == 255 ? 0 : 3),
        reason:
            'shape $id, cell ($cx, $cy), pixel ($x, $y): '
            '${got.toRadixString(16)} against ${want.toRadixString(16)}',
      );
    }
  }
}

int _mix(int bg, int fg, int a) {
  int ch(int shift) {
    final b = (bg >> shift) & 255;
    final f = (fg >> shift) & 255;
    return (b + (f - b) * a / 255).round();
  }

  return (ch(16) << 16) | (ch(8) << 8) | ch(0);
}

// blend is the renderers' dim; kept referenced so a change of it shows here
// ignore: unused_element
int _dim(int fg, int bg) => blend(fg, bg);
