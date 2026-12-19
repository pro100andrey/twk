/// The terminal drawn on a 2D canvas: the adapter for a host without WebGL2,
/// or whose WebGL2 context was lost.
library;

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:twk_core/twk_core.dart'
    show Attr, CursorShape, kCont, kGlyphHalf, kGlyphMask, kWide;
import 'package:twk_term/emulator.dart' show DecodedGraphic, RgbaImage;
import 'package:web/web.dart' as web;

import '../model/image_settings.dart';
import '../model/resolved_font.dart';
import '../model/screen_view.dart';
import '../model/style_colors.dart';
import '../model/theme.dart';
import '../ports.dart';
import '../render/frame_builder.dart' show blend;
import '../render/image_cache.dart';
import '../render/shapes.dart';
import 'image_decoder.dart' show BitmapGraphic;

/// Draws the rows of a [ScreenView] with the 2D canvas API: a rectangle per
/// run of one background, a `fillText` per run of ASCII of one style (the
/// canvas's `letterSpacing` makes the glyphs advance exactly a cell, so a
/// run does not drift from the grid), a `fillText` per cell for what is not
/// ASCII (wide glyphs, clusters, emoji), and the generated shapes of box
/// drawing, blocks and decoration as rectangles.
///
/// It repaints the rows that changed and the cursor's, never the whole
/// canvas but on a resize, a font or color change, and while an image is in
/// view: an image is `drawImage` over (or, for a negative z, between) the
/// rows' backgrounds and text, so those frames repaint every row.
final class Canvas2dRenderer implements CellRenderer {
  /// A renderer drawing on [canvas], which must not have another kind of
  /// context.
  Canvas2dRenderer(this.canvas)
    : _ctx =
          canvas.getContext('2d', {'alpha': false}.jsify())!
              as web.CanvasRenderingContext2D {
    _images = ImageTextureCache<_Drawable>(
      settings: imageSettings,
      realize: _realizeImage,
      free: (d) => d.free(),
    );
  }

  @override
  final imageSettings = ImageSettings();

  late final ImageTextureCache<_Drawable> _images;
  var _imagesShown = false;

  /// The canvas drawn on.
  final web.HTMLCanvasElement canvas;

  final web.CanvasRenderingContext2D _ctx;

  ResolvedFont? _font;
  var _columns = 0;
  var _rows = 0;
  var _theme = TerminalTheme();
  var _needFull = true;
  var _generation = -1;

  // state of the context, which a resize forgets
  var _fontSet = -1;
  var _fillColor = -1;

  final _fillCache = <int, JSString>{};
  final _fonts = <JSString>[];
  final _shapes = <int, GlyphShape>{};
  var _codes = Uint16List(0);
  var _blinkRows = Uint8List(0);
  var _dirty = Uint8List(0);

  // the cursor and phases of the last frame
  var _cursorY = -1;
  var _state = const FrameState();

  @override
  bool get hasBlinkingCells => _blinkRows.any((b) => b != 0);

  @override
  void resize(ResolvedFont font, int columns, int rows) {
    _font = font;
    _columns = columns;
    _rows = rows;
    final m = font.metrics;
    canvas
      ..width = m.pixelWidth(columns)
      ..height = m.pixelHeight(rows);
    canvas.style
      ..width = '${m.pixelWidth(columns) / m.dpr}px'
      ..height = '${m.pixelHeight(rows) / m.dpr}px';
    _fonts.clear();
    for (var i = 0; i < 4; i++) {
      _fonts.add(font.css(bold: i & 1 != 0, italic: i & 2 != 0).toJS);
    }
    _shapes.clear();
    _codes = Uint16List(columns);
    _blinkRows = Uint8List(rows);
    _dirty = Uint8List(rows);
    _forgetContext();
    _needFull = true;
  }

  @override
  void setTheme(TerminalTheme theme) {
    _theme = theme;
    _needFull = true;
  }

  void _forgetContext() {
    _fontSet = -1;
    _fillColor = -1;
    _ctx
      ..textBaseline = 'alphabetic'
      ..letterSpacing = '${_font!.letterSpacing}px';
  }

  @override
  void draw(ScreenView view, [FrameState state = const FrameState()]) {
    final font = _font;
    if (font == null || view.columns != _columns || view.rows != _rows) {
      // the emulator was resized and resize() has not followed yet
      return;
    }
    final cursorY = view.cursorVisible ? view.cursorY : -1;
    final dirty = _dirty..fillRange(0, _rows, 0);
    final withImages = imageSettings.decoder != null && view.images.isNotEmpty;
    if (!withImages && view.takeKeptChange() && _images.length > 0) {
      _images.retain(view.keptImages);
    }
    if (withImages || _imagesShown) {
      // an image drawn is not in any row: all of them are painted again,
      // once more when the last has gone, to wipe it
      _imagesShown = withImages;
      _generation = view.generation;
      _needFull = false;
      _drawWithImages(view, state, cursorY);
      return;
    }
    if (_needFull || view.full || view.generation != _generation) {
      if (_needFull || view.generation != _generation) {
        _fill(_theme.background);
        _ctx.fillRect(
          0,
          0,
          canvas.width.toDouble(),
          canvas.height.toDouble(),
        );
      }
      dirty.fillRange(0, _rows, 1);
      _needFull = false;
    } else {
      for (var i = 0; i < view.changedCount; i++) {
        dirty[view.changedAt(i)] = 1;
      }
      if (state.textBlinkOn != _state.textBlinkOn) {
        for (var y = 0; y < _rows; y++) {
          if (_blinkRows[y] != 0) {
            dirty[y] = 1;
          }
        }
      }
    }
    _generation = view.generation;
    if (_cursorY >= 0 && _cursorY < _rows) {
      dirty[_cursorY] = 1;
    }
    if (cursorY >= 0 && cursorY < _rows) {
      dirty[cursorY] = 1;
    }
    for (var y = 0; y < _rows; y++) {
      if (dirty[y] != 0) {
        _row(view, y, state);
      }
    }
    _cursor(view, state);
    _state = state;
    _cursorY = cursorY;
  }

  // -------------------------------------------------------------- images --

  void _drawWithImages(ScreenView view, FrameState state, int cursorY) {
    final m = _font!.metrics;
    final cache = _images;
    if (view.takeKeptChange()) {
      cache.retain(view.keptImages);
    }
    final layers = cache.layers(
      view,
      cellWidth: m.cellWidth,
      cellHeight: m.cellHeight,
      columns: _columns,
      rows: _rows,
    );
    if (!layers.underText) {
      for (var y = 0; y < _rows; y++) {
        _row(view, y, state);
      }
    } else {
      _fill(view.colors.bg(0));
      _ctx.fillRect(0, 0, canvas.width.toDouble(), canvas.height.toDouble());
      _paint(layers.below);
      for (var y = 0; y < _rows; y++) {
        _row(view, y, state, text: false, skipDefault: view.colors.bg(0));
      }
      _paint(layers.middle);
      for (var y = 0; y < _rows; y++) {
        _row(view, y, state, background: false);
      }
    }
    _paint(layers.above);
    _cursor(view, state);
    _state = state;
    _cursorY = cursorY;
    cache.endFrame();
  }

  void _paint(List<DrawnImage<_Drawable>> images) {
    for (final i in images) {
      final q = i.quad;
      _ctx.drawImage(
        i.image.handle.source,
        q.sx,
        q.sy,
        q.sw,
        q.sh,
        q.dx,
        q.dy,
        q.dw,
        q.dh,
      );
    }
  }

  // Something to draw from: a bitmap as it is, pixels in a canvas.
  _Drawable? _realizeImage(DecodedGraphic graphic) {
    switch (graphic) {
      case BitmapGraphic(:final bitmap):
        return _Drawable(bitmap, graphic.dispose);
      case RgbaImage(:final rgba, :final width, :final height):
        final source = web.HTMLCanvasElement()
          ..width = width
          ..height = height;
        final ctx = source.getContext('2d')! as web.CanvasRenderingContext2D;
        final clamped = rgba.buffer.asUint8ClampedList(
          rgba.offsetInBytes,
          rgba.lengthInBytes,
        );
        ctx.putImageData(web.ImageData(clamped.toJS, width, height.toJS), 0, 0);
        graphic.dispose();
        return _Drawable(source, () {
          source
            ..width = 0
            ..height = 0;
        });
      default:
        graphic.dispose();
        return null;
    }
  }

  // ---------------------------------------------------------------- rows --

  // Paints row [y]: its backgrounds (but not the runs of [skipDefault] if it
  // is given) where [background], its text and decorations where [text].
  void _row(
    ScreenView view,
    int y,
    FrameState state, {
    bool background = true,
    bool text = true,
    int skipDefault = -1,
  }) {
    final font = _font!;
    final m = font.metrics;
    final cw = m.cellWidth;
    final ch = m.cellHeight;
    final py = (y * ch).toDouble();
    final colors = view.colors;
    final words = view.row(y);
    final ctx = _ctx
      ..save()
      ..beginPath()
      ..rect(0, py, (cw * _columns).toDouble(), ch.toDouble())
      ..clip();
    // the backgrounds: a run of one color is one rectangle
    var x = 0;
    while (background && x < _columns) {
      final bg = colors.bg(words[x] >>> 32);
      final x0 = x;
      while (x < _columns && colors.bg(words[x] >>> 32) == bg) {
        x++;
      }
      if (bg == skipDefault) {
        continue;
      }
      _fill(bg);
      ctx.fillRect(
        (x0 * cw).toDouble(),
        py,
        ((x - x0) * cw).toDouble(),
        ch.toDouble(),
      );
    }
    if (!text) {
      ctx.restore();
      _fontSet = -1;
      _fillColor = -1;
      return;
    }
    x = 0;
    // the text
    final baseline = py + font.baseline;
    final half = font.letterSpacing / 2;
    var blinks = false;
    x = 0;
    while (x < _columns) {
      final word = words[x];
      final g = word & kGlyphHalf;
      final id = word >>> 32;
      final attrs = colors.attrs(id);
      if ((attrs & Attr.blink) != 0) {
        blinks = true;
      }
      final cp = g & kGlyphMask;
      if ((g & kCont) != 0 || cp == 0 || cp == 0x20 || !_shown(attrs, state)) {
        x++;
        continue;
      }
      final wide = (g & kWide) != 0;
      final fg = _fg(colors, id, attrs);
      final variant = _variant(attrs);
      if (wide || cp <= 0x20 || cp >= 0x7F) {
        _drawGlyph(view, cp, wide, x, py, baseline, half, fg, variant);
        x++;
        continue;
      }
      // a run of ASCII of one color and font; a blank or a hidden cell
      // inside it is a space
      final x0 = x;
      var n = 0;
      var end = 0; // the length without the spaces at its end
      var last = x;
      while (x < _columns) {
        final w2 = words[x];
        final g2 = w2 & kGlyphHalf;
        final cp2 = g2 & kGlyphMask;
        if ((g2 & (kWide | kCont)) != 0 || cp2 >= 0x7F) {
          break;
        }
        final id2 = w2 >>> 32;
        final a2 = colors.attrs(id2);
        if ((a2 & Attr.blink) != 0) {
          blinks = true;
        }
        if (cp2 == 0 || cp2 == 0x20 || !_shown(a2, state)) {
          _codes[n++] = 0x20;
          x++;
          continue;
        }
        if (id2 != id &&
            (_fg(colors, id2, a2) != fg || _variant(a2) != variant)) {
          break;
        }
        _codes[n++] = cp2;
        end = n;
        x++;
        last = x;
      }
      x = last;
      _setFont(variant);
      _fill(fg);
      ctx.fillText(
        String.fromCharCodes(_codes, 0, end),
        x0 * cw + half,
        baseline,
      );
    }
    // the decoration: underline, strike and overline
    x = 0;
    while (x < _columns) {
      final id = words[x] >>> 32;
      final attrs = colors.attrs(id);
      final key = _decorationKey(attrs);
      if (key != 0) {
        _fill(_ul(colors, id, attrs));
        _drawShape(_shape(2 << 40 | key, 0), x * cw, py);
      }
      x++;
    }
    _blinkRows[y] = blinks ? 1 : 0;
    ctx.restore();
    // a restored context keeps its font and fill: what was set before
    // the restore is what it holds again
    _fontSet = -1;
    _fillColor = -1;
  }

  /// Draws what is not a run of ASCII: a shape, or a glyph on its own.
  void _drawGlyph(
    ScreenView view,
    int cp,
    bool wide,
    int x,
    double py,
    double baseline,
    double half,
    int fg,
    int variant,
  ) {
    final cw = _font!.metrics.cellWidth;
    _fill(fg);
    if (!wide && GlyphShapes.covers(cp)) {
      _drawShape(_shape(1 << 40 | cp, cp), x * cw, py);
      return;
    }
    _setFont(variant);
    _ctx.fillText(
      view.emulator.glyphs.stringOf(cp),
      x * cw + half,
      baseline,
    );
  }

  // -------------------------------------------------------------- cursor --

  void _cursor(ScreenView view, FrameState state) {
    if (!view.cursorVisible) {
      return;
    }
    final shape = view.cursorShape;
    final blinking =
        shape == CursorShape.blinkingBlock ||
        shape == CursorShape.blinkingUnderline ||
        shape == CursorShape.blinkingBar;
    if (state.focused && blinking && !state.cursorBlinkOn) {
      return;
    }
    final font = _font!;
    final m = font.metrics;
    final cw = m.cellWidth;
    final ch = m.cellHeight;
    final x = view.cursorX;
    final y = view.cursorY;
    if (x < 0 || x >= _columns || y < 0 || y >= _rows) {
      return;
    }
    final word = view.row(y)[x];
    final wide = (word & kWide) != 0;
    final px = x * cw;
    final py = y * ch;
    final w = wide ? 2 * cw : cw;
    final thin = m.dpr.round() < 1 ? 1 : m.dpr.round();
    final color = view.cursorColor;
    final ctx = _ctx;
    _fill(color);
    if (!state.focused) {
      ctx
        ..fillRect(px.toDouble(), py.toDouble(), w.toDouble(), thin.toDouble())
        ..fillRect(
          px.toDouble(),
          (py + ch - thin).toDouble(),
          w.toDouble(),
          thin.toDouble(),
        )
        ..fillRect(px.toDouble(), py.toDouble(), thin.toDouble(), ch.toDouble())
        ..fillRect(
          (px + w - thin).toDouble(),
          py.toDouble(),
          thin.toDouble(),
          ch.toDouble(),
        );
      return;
    }
    switch (shape) {
      case CursorShape.underline || CursorShape.blinkingUnderline:
        ctx.fillRect(
          px.toDouble(),
          (py + ch - thin).toDouble(),
          w.toDouble(),
          thin.toDouble(),
        );
      case CursorShape.bar || CursorShape.blinkingBar:
        ctx.fillRect(
          px.toDouble(),
          py.toDouble(),
          thin.toDouble(),
          ch.toDouble(),
        );
      case CursorShape.terminalDefault ||
          CursorShape.blinkingBlock ||
          CursorShape.block:
        ctx.fillRect(px.toDouble(), py.toDouble(), w.toDouble(), ch.toDouble());
        // the glyph under it, in the cell's background
        final cp = word & kGlyphMask;
        final id = word >>> 32;
        final attrs = view.colors.attrs(id);
        if (cp != 0 && cp != 0x20 && (attrs & Attr.hidden) == 0) {
          _fill(view.colors.bg(id));
          final baseline = py + font.baseline;
          final half = font.letterSpacing / 2;
          ctx
            ..save()
            ..beginPath()
            ..rect(px.toDouble(), py.toDouble(), w.toDouble(), ch.toDouble())
            ..clip();
          _drawGlyph(
            view,
            cp,
            wide,
            x,
            py.toDouble(),
            baseline,
            half,
            view.colors.bg(id),
            _variant(attrs),
          );
          ctx.restore();
          _fontSet = -1;
          _fillColor = -1;
        }
    }
  }

  // ------------------------------------------------------------- helpers --

  int _fg(StyleColors colors, int id, int attrs) {
    final fg = colors.fg(id);
    if ((attrs & Attr.dim) != 0) {
      return blend(fg, colors.bg(id));
    }
    return fg;
  }

  int _ul(StyleColors colors, int id, int attrs) {
    final ul = colors.underline(id);
    if ((attrs & Attr.dim) != 0) {
      return blend(ul, colors.bg(id));
    }
    return ul;
  }

  static bool _shown(int attrs, FrameState state) =>
      (attrs & Attr.hidden) == 0 &&
      ((attrs & Attr.blink) == 0 || state.textBlinkOn);

  static int _variant(int attrs) =>
      ((attrs & Attr.bold) != 0 ? 1 : 0) | ((attrs & Attr.italic) != 0 ? 2 : 0);

  static int _decorationKey(int attrs) {
    var key = (attrs & Attr.underlineMask) >> 3;
    if ((attrs & Attr.strike) != 0) {
      key |= GlyphShapes.strikeBit;
    }
    if ((attrs & Attr.overline) != 0) {
      key |= GlyphShapes.overlineBit;
    }
    return key;
  }

  void _setFont(int variant) {
    if (_fontSet != variant) {
      _fontSet = variant;
      _ctx.font = _fonts[variant].toDart;
    }
  }

  void _fill(int rgb) {
    final color = rgb & 0xFFFFFF;
    if (_fillColor == color) {
      return;
    }
    _fillColor = color;
    var css = _fillCache[color];
    if (css == null) {
      if (_fillCache.length > 4096) {
        _fillCache.clear();
      }
      css = '#${color.toRadixString(16).padLeft(6, '0')}'.toJS;
      _fillCache[color] = css;
    }
    _ctx.fillStyle = css;
  }

  GlyphShape _shape(int key, int cp) {
    var shape = _shapes[key];
    if (shape == null) {
      final m = _font!.metrics;
      final thin = m.dpr.round() < 1 ? 1 : m.dpr.round();
      shape = cp != 0
          ? GlyphShapes.of(cp, m.cellWidth, m.cellHeight, thin)!
          : GlyphShapes.decoration(
              key & 0xFFFFFF,
              m.cellWidth,
              m.cellHeight,
              thin,
            );
      _shapes[key] = shape;
    }
    return shape;
  }

  void _drawShape(GlyphShape shape, int x, double y) {
    final ctx = _ctx;
    var alpha = 255;
    for (var i = 0; i < shape.rectCount; i++) {
      final r = shape.rects;
      final a = r[i * 5 + 4];
      if (a != alpha) {
        alpha = a;
        ctx.globalAlpha = a / 255;
      }
      ctx.fillRect(
        (x + r[i * 5]).toDouble(),
        y + r[i * 5 + 1],
        r[i * 5 + 2].toDouble(),
        r[i * 5 + 3].toDouble(),
      );
    }
    if (alpha != 255) {
      ctx.globalAlpha = 1;
    }
    for (final p in shape.polygons) {
      ctx
        ..beginPath()
        ..moveTo(x + p[0], y + p[1]);
      for (var i = 2; i < p.length; i += 2) {
        ctx.lineTo(x + p[i], y + p[i + 1]);
      }
      ctx
        ..closePath()
        ..fill();
    }
  }

  @override
  void dispose() {
    _font = null;
    _images.dispose();
  }
}

/// What an image is drawn from, and how it is let go.
final class _Drawable {
  _Drawable(this.source, this.free);

  final JSObject source;
  final void Function() free;
}
