// A rig for the renderers' browser tests: an emulator, its view, a canvas in
// the page drawn by a renderer, and the pixels read back to be held against
// what the model says is in each cell.
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart' show TextMode, kCont, kGlyphMask, kWide;
import 'package:twk_term/emulator.dart';
import 'package:twk_web/src/terminal/model/metrics.dart';
import 'package:twk_web/src/terminal/model/resolved_font.dart';
import 'package:twk_web/src/terminal/model/screen_view.dart';
import 'package:twk_web/src/terminal/model/style_colors.dart';
import 'package:twk_web/src/terminal/model/theme.dart';
import 'package:twk_web/src/terminal/ports.dart';
import 'package:twk_web/src/terminal/render/emoji.dart';
import 'package:twk_web/src/terminal/render/frame_builder.dart' show blend;
import 'package:twk_web/src/terminal/web/canvas2d_renderer.dart';
import 'package:twk_web/src/terminal/web/font_probe.dart';
import 'package:twk_web/src/terminal/web/gl_renderer.dart';
import 'package:web/web.dart' as web;

/// The adapters of the port.
enum Kind {
  /// [Canvas2dRenderer].
  canvas2d,

  /// [GlRenderer].
  webgl2,
}

/// A terminal of [columns] by [rows] cells drawn by one renderer.
final class Rig {
  Rig._(
    this.kind,
    this.em,
    this.view,
    this.canvas,
    this.renderer,
    this.font,
    this.columns,
    this.rows,
  );

  /// Makes a rig, or null where [kind] is not available here (WebGL2 in a
  /// browser with none).
  static Rig? create(
    Kind kind, {
    int columns = 40,
    int rows = 10,
    double dpr = 1,
    TerminalFont? font,
    TerminalTheme? theme,
  }) {
    final canvas = web.HTMLCanvasElement();
    web.document.body!.append(canvas);
    // ignore: unnecessary_lambdas, dart2wasm tears off no interop member
    addTearDown(() => canvas.remove());
    final renderer = _renderer(kind, canvas);
    if (renderer == null) {
      canvas.remove();
      return null;
    }
    addTearDown(renderer.dispose);
    final resolved = resolveFont(
      font ?? const TerminalFont(family: 'monospace', size: 14),
      dpr,
    );
    final em = TerminalEmulator(
      width: columns,
      height: rows,
      textMode: TextMode.graphemes,
    );
    final view = ScreenView(em, theme: theme ?? TerminalTheme());
    renderer
      ..setTheme(view.theme!)
      ..resize(resolved, columns, rows);
    return Rig._(kind, em, view, canvas, renderer, resolved, columns, rows);
  }

  /// Which adapter.
  final Kind kind;

  /// The emulator fed.
  final TerminalEmulator em;

  /// The view the renderer draws.
  final ScreenView view;

  /// The canvas drawn on.
  final web.HTMLCanvasElement canvas;

  /// The renderer under test.
  final CellRenderer renderer;

  /// The font measured.
  final ResolvedFont font;

  /// Cells across.
  final int columns;

  /// Cells down.
  final int rows;

  /// The metrics of the cells.
  Metrics get metrics => font.metrics;

  /// Feeds [text] and draws the frame.
  void show(String text, [FrameState state = const FrameState()]) {
    em.feedText(text);
    draw(state);
  }

  /// Reads the emulator and draws the rows that changed.
  void draw([FrameState state = const FrameState()]) {
    view.update();
    renderer.draw(view, state);
  }

  /// Whether the browser has a font with CJK glyphs for this rig's font: two
  /// different ideographs drawn alike are the one missing-glyph box, which a
  /// runner without a CJK font draws.
  bool hasCjkFont() {
    final probe = web.HTMLCanvasElement()
      ..width = 128
      ..height = 64;
    final ctx = probe.getContext('2d')! as web.CanvasRenderingContext2D
      ..font = font.css();
    List<int> draw(String ideograph) {
      ctx
        ..clearRect(0, 0, 128, 64)
        ..fillText(ideograph, 8, 40);
      return ctx.getImageData(0, 0, 128, 64).data.toDart.toList();
    }

    final a = draw('\u65e5');
    final b = draw('\u6708');
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return true;
      }
    }
    return false;
  }

  /// The canvas's pixels, `width * height * 4` bytes, the top row first.
  Pixels pixels() {
    final w = canvas.width;
    final h = canvas.height;
    if (kind == Kind.webgl2) {
      return Pixels(w, h, (renderer as GlRenderer).readPixels());
    }
    final ctx = canvas.getContext('2d')! as web.CanvasRenderingContext2D;
    final data = ctx.getImageData(0, 0, w, h).data.toDart;
    return Pixels(w, h, data.buffer.asUint8List());
  }

  /// The pixels of a second renderer of the same kind drawing the view from
  /// scratch: the frame the first should have by drawing only what changed.
  Pixels freshPixels([FrameState state = const FrameState()]) {
    final canvas = web.HTMLCanvasElement();
    web.document.body!.append(canvas);
    final renderer = _renderer(kind, canvas)!
      ..setTheme(view.theme!)
      ..resize(font, columns, rows)
      ..draw(view, state);
    final other = Rig._(kind, em, view, canvas, renderer, font, columns, rows);
    final pixels = other.pixels();
    renderer.dispose();
    canvas.remove();
    return pixels;
  }
}

CellRenderer? _renderer(Kind kind, web.HTMLCanvasElement canvas) =>
    switch (kind) {
      Kind.canvas2d => Canvas2dRenderer(canvas),
      Kind.webgl2 => GlRenderer.tryCreate(canvas),
    };

/// A frame's pixels.
final class Pixels {
  /// [data] is [width] by [height] RGBA.
  Pixels(this.width, this.height, this.data);

  /// Width in pixels.
  final int width;

  /// Height in pixels.
  final int height;

  /// RGBA bytes.
  final Uint8List data;

  /// The color at ([x], [y]) as `0xRRGGBB`.
  int at(int x, int y) {
    final i = (y * width + x) * 4;
    return (data[i] << 16) | (data[i + 1] << 8) | data[i + 2];
  }

  /// Whether both hold the same bytes.
  bool same(Pixels other) {
    if (other.width != width || other.height != height) {
      return false;
    }
    for (var i = 0; i < data.length; i++) {
      if (data[i] != other.data[i]) {
        return false;
      }
    }
    return true;
  }

  /// The first pixel where [other] differs, as a string, or null.
  String? firstDifference(Pixels other, Metrics m) {
    if (other.width != width || other.height != height) {
      return 'sizes differ: $width x $height against '
          '${other.width} x ${other.height}';
    }
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        if (at(x, y) != other.at(x, y)) {
          return 'pixel ($x, $y) = cell (${x ~/ m.cellWidth}, '
              '${y ~/ m.cellHeight}): '
              '${at(x, y).toRadixString(16)} against '
              '${other.at(x, y).toRadixString(16)}';
        }
      }
    }
    return null;
  }
}

/// A few of the pixels of a cell, for a tolerant look at a glyph.
extension CellPixels on Pixels {
  /// The most frequent color among the pixels of cell ([cx], [cy]).
  int dominant(Metrics m, int cx, int cy) {
    final counts = <int, int>{};
    for (var y = cy * m.cellHeight; y < (cy + 1) * m.cellHeight; y++) {
      for (var x = cx * m.cellWidth; x < (cx + 1) * m.cellWidth; x++) {
        counts[at(x, y)] = (counts[at(x, y)] ?? 0) + 1;
      }
    }
    var best = 0;
    var color = 0;
    counts.forEach((c, n) {
      if (n > best) {
        best = n;
        color = c;
      }
    });
    return color;
  }

  /// The pixel of cell ([cx], [cy]) farthest from [bg], as `(color,
  /// distance)`, the distance being the largest channel difference.
  (int, int) farthest(Metrics m, int cx, int cy, int bg) {
    var best = -1;
    var color = bg;
    for (var y = cy * m.cellHeight; y < (cy + 1) * m.cellHeight; y++) {
      for (var x = cx * m.cellWidth; x < (cx + 1) * m.cellWidth; x++) {
        final c = at(x, y);
        final d = channelDistance(c, bg);
        if (d > best) {
          best = d;
          color = c;
        }
      }
    }
    return (color, best);
  }

  /// How many pixels of cell ([cx], [cy]) are not [bg].
  int ink(Metrics m, int cx, int cy, int bg, {int fromX = 0}) {
    var n = 0;
    for (var y = cy * m.cellHeight; y < (cy + 1) * m.cellHeight; y++) {
      for (var x = cx * m.cellWidth + fromX; x < (cx + 1) * m.cellWidth; x++) {
        if (at(x, y) != bg) {
          n++;
        }
      }
    }
    return n;
  }
}

/// The largest difference of a channel between two `0xRRGGBB` colors.
int channelDistance(int a, int b) {
  var d = 0;
  for (final shift in [16, 8, 0]) {
    final x = ((a >> shift) & 0xFF) - ((b >> shift) & 0xFF);
    d = d > x.abs() ? d : x.abs();
  }
  return d;
}

/// Holds the pixels of [rig] to what its view says: every cell has its
/// background, and a cell with a glyph has ink in its text color while a
/// blank has none.
///
/// [skip] names cells to leave out (the cursor's, a glyph that draws on its
/// background such as a block).
void expectMatchesModel(Rig rig, {Set<(int, int)> skip = const {}}) {
  final px = rig.pixels();
  final m = rig.metrics;
  final colors = rig.view.colors;
  expect(px.width, m.pixelWidth(rig.columns));
  expect(px.height, m.pixelHeight(rig.rows));
  for (var y = 0; y < rig.rows; y++) {
    final words = rig.view.row(y);
    for (var x = 0; x < rig.columns; x++) {
      if (skip.contains((x, y))) {
        continue;
      }
      final word = words[x];
      final id = word >>> 32;
      final bg = colors.bg(id);
      final glyph = word & kGlyphMask;
      final hidden = (colors.attrs(id) & _hidden) != 0;
      final cont = (word & kCont) != 0;
      final blank = glyph == 0 || glyph == 0x20 || hidden;
      final decorated = (colors.attrs(id) & _decorations) != 0;
      final where = 'cell ($x, $y) ${rig.kind.name} dpr ${m.dpr}';
      if (cont) {
        // the right half of a wide glyph: its ink is the glyph's
        continue;
      }
      if (blank && !decorated) {
        // a glyph may bleed a pixel or two into the cell after it (an
        // italic or an emoji a good deal more)
        final left = x > 0 ? words[x - 1] : 0;
        if (x > 0 && _mayOverhang(rig, left, colors)) {
          continue;
        }
        final fromX = (x > 0 && (left & kGlyphMask) != 0
            ? 2 * m.dpr.round()
            : 0);
        expect(
          px.ink(m, x, y, bg, fromX: fromX),
          0,
          reason:
              '$where: a blank cell is its background '
              '(${bg.toRadixString(16)})',
        );
        continue;
      }
      if (!blank) {
        final fg = (colors.attrs(id) & _dim) != 0
            ? blend(colors.fg(id), bg)
            : colors.fg(id);
        final text = rig.em.glyphs.stringOf(glyph);
        final (color, distance) = px.farthest(m, x, y, bg);
        if (isColorGlyph(text, wide: (word & kWide) != 0)) {
          expect(
            px.ink(m, x, y, bg),
            greaterThan(m.cellWidth ~/ 2),
            reason: '$where: emoji $text has ink',
          );
          continue;
        }
        final span = channelDistance(fg, bg);
        expect(
          distance,
          greaterThanOrEqualTo(span * 0.5),
          reason:
              '$where: glyph $text has ink: '
              'farthest ${color.toRadixString(16)}',
        );
      }
    }
  }
}

bool _mayOverhang(Rig rig, int word, StyleColors colors) =>
    (word & (kWide | kCont)) != 0 || (colors.attrs(word >>> 32) & _italic) != 0;

const int _italic = 1 << 2;
const int _dim = 1 << 1;
const int _hidden = 1 << 8;
const int _decorations = (7 << 3) | (1 << 9) | (1 << 10);
