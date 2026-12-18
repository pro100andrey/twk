/// Drawing a glyph for the atlas: on a scratch canvas the size of a slot, then
/// handed to whoever uploads it.
library;

import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../model/resolved_font.dart';
import '../render/frame_builder.dart';
import '../render/shapes.dart';

/// A [GlyphPainter] that rasterises on a 2D canvas and calls [upload] with
/// it, the glyph's pixels at its top left, for each glyph drawn.
final class CanvasGlyphPainter implements GlyphPainter {
  /// A painter for [_font]; [upload] takes what is drawn, as `(x, y, width,
  /// height, canvas)` of the atlas.
  CanvasGlyphPainter(this._font, this.upload);

  /// Takes a glyph drawn at (`x`, `y`) of the atlas, `width` by `height`
  /// pixels at the top left of `source`, which it reads before it returns.
  final void Function(
    int x,
    int y,
    int width,
    int height,
    web.HTMLCanvasElement source,
  )
  upload;

  ResolvedFont _font;
  // one scratch canvas per width (a cell and a wide cell), so that a switch
  // between them does not resize one, which reallocates its backing store
  // and drops its context's state
  final _scratch = <int, _Scratch>{};
  late _Scratch _cur;
  final _fontCss = <String>[];

  /// The font drawn with; setting it drops the glyph fonts made from it.
  ResolvedFont get font => _font;

  set font(ResolvedFont font) {
    _font = font;
    _fontCss.clear();
    for (final s in _scratch.values) {
      s.set = '';
    }
  }

  void _size(int width, int height) {
    final s = _cur = _scratch[width] ??= _Scratch();
    if (s.canvas.width != width || s.canvas.height != height) {
      s.canvas
        ..width = width
        ..height = height;
      s.set = ''; // a resized canvas forgets its state
    }
  }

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
  }) {
    _size(width, height);
    final key = (bold ? 1 : 0) | (italic ? 2 : 0);
    if (_fontCss.isEmpty) {
      for (var i = 0; i < 4; i++) {
        _fontCss.add(_font.css(bold: i & 1 != 0, italic: i & 2 != 0));
      }
    }
    final css = _fontCss[key];
    _cur.ctx.clearRect(0, 0, width.toDouble(), height.toDouble());
    if (_cur.set != css) {
      _cur.set = css;
      _cur.ctx
        ..font = css
        ..textBaseline = 'alphabetic'
        ..fillStyle = '#fff'.toJS;
    }
    _cur.ctx.fillText(text, _font.letterSpacing / 2, _font.baseline);
    upload(x, y, width, height, _cur.canvas);
  }

  @override
  void shape(int x, int y, int width, int height, GlyphShape shape) {
    _size(width, height);
    _cur.ctx.clearRect(0, 0, width.toDouble(), height.toDouble());
    _cur.set = '';
    _cur.ctx
      ..fillStyle = '#fff'.toJS
      ..globalAlpha = 1;
    var alpha = 255;
    for (var i = 0; i < shape.rectCount; i++) {
      final r = shape.rects;
      final a = r[i * 5 + 4];
      if (a != alpha) {
        alpha = a;
        _cur.ctx.globalAlpha = a / 255;
      }
      _cur.ctx.fillRect(
        r[i * 5].toDouble(),
        r[i * 5 + 1].toDouble(),
        r[i * 5 + 2].toDouble(),
        r[i * 5 + 3].toDouble(),
      );
    }
    _cur.ctx.globalAlpha = 1;
    for (final p in shape.polygons) {
      _cur.ctx
        ..beginPath()
        ..moveTo(p[0], p[1]);
      for (var i = 2; i < p.length; i += 2) {
        _cur.ctx.lineTo(p[i], p[i + 1]);
      }
      _cur.ctx
        ..closePath()
        ..fill();
    }
    upload(x, y, width, height, _cur.canvas);
  }
}

final class _Scratch {
  final canvas = web.HTMLCanvasElement();
  late final ctx = canvas.getContext('2d')! as web.CanvasRenderingContext2D;
  var set = '';
}
