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
  final _canvas = web.HTMLCanvasElement();
  late final _ctx = _canvas.getContext('2d')! as web.CanvasRenderingContext2D;
  var _set = '';
  final _fontCss = <String>[];

  /// The font drawn with; setting it drops the glyph fonts made from it.
  ResolvedFont get font => _font;

  set font(ResolvedFont font) {
    _font = font;
    _fontCss.clear();
    _set = '';
  }

  void _size(int width, int height) {
    if (_canvas.width != width || _canvas.height != height) {
      _canvas
        ..width = width
        ..height = height;
      _set = ''; // a resized canvas forgets its state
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
    _ctx.clearRect(0, 0, width.toDouble(), height.toDouble());
    if (_set != css) {
      _set = css;
      _ctx
        ..font = css
        ..textBaseline = 'alphabetic'
        ..fillStyle = '#fff'.toJS;
    }
    _ctx.fillText(text, _font.letterSpacing / 2, _font.baseline);
    upload(x, y, width, height, _canvas);
  }

  @override
  void shape(int x, int y, int width, int height, GlyphShape shape) {
    _size(width, height);
    _ctx.clearRect(0, 0, width.toDouble(), height.toDouble());
    _set = '';
    _ctx
      ..fillStyle = '#fff'.toJS
      ..globalAlpha = 1;
    var alpha = 255;
    for (var i = 0; i < shape.rectCount; i++) {
      final r = shape.rects;
      final a = r[i * 5 + 4];
      if (a != alpha) {
        alpha = a;
        _ctx.globalAlpha = a / 255;
      }
      _ctx.fillRect(
        r[i * 5].toDouble(),
        r[i * 5 + 1].toDouble(),
        r[i * 5 + 2].toDouble(),
        r[i * 5 + 3].toDouble(),
      );
    }
    _ctx.globalAlpha = 1;
    for (final p in shape.polygons) {
      _ctx
        ..beginPath()
        ..moveTo(p[0], p[1]);
      for (var i = 2; i < p.length; i += 2) {
        _ctx.lineTo(p[i], p[i + 1]);
      }
      _ctx
        ..closePath()
        ..fill();
    }
    upload(x, y, width, height, _canvas);
  }
}
