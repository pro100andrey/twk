// A rasteriser of generated glyphs' rectangles, for the tests that hold a
// renderer's pixels to them.
import 'dart:typed_data';

import 'package:twk_web/src/terminal/render/shapes.dart';

/// The coverage of [shape] in a [w] by [h] cell: 0 to 255 a pixel (the
/// highest alpha of the rectangles over it); polygons are not rasterised.
Uint8List raster(GlyphShape shape, int w, int h) {
  final px = Uint8List(w * h);
  for (var i = 0; i < shape.rectCount; i++) {
    final x = shape.rects[i * 5];
    final y = shape.rects[i * 5 + 1];
    final rw = shape.rects[i * 5 + 2];
    final rh = shape.rects[i * 5 + 3];
    final a = shape.rects[i * 5 + 4];
    for (var yy = y; yy < y + rh; yy++) {
      for (var xx = x; xx < x + rw; xx++) {
        if (a > px[yy * w + xx]) {
          px[yy * w + xx] = a;
        }
      }
    }
  }
  return px;
}
