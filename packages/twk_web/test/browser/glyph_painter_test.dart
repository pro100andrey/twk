// The glyph painter's scratch canvases in Chrome.
@TestOn('browser')
library;

import 'package:test/test.dart';
import 'package:twk_web/src/terminal/model/metrics.dart';
import 'package:twk_web/src/terminal/web/font_probe.dart';
import 'package:twk_web/src/terminal/web/glyph_painter.dart';
import 'package:web/web.dart' as web;

void main() {
  test('a switch between one cell and two does not resize a canvas', () {
    final sources = <web.HTMLCanvasElement>[];
    final sizes = <(int, int)>[];
    final painter = CanvasGlyphPainter(
      resolveFont(const TerminalFont(family: 'monospace', size: 14), 1),
      (x, y, width, height, source) {
        sources.add(source);
        sizes.add((source.width, source.height));
      },
    );
    void glyph(int width) => painter.text(
      0,
      0,
      width,
      16,
      'a',
      bold: false,
      italic: false,
      color: false,
    );
    for (final w in [8, 16, 8, 16, 8]) {
      glyph(w);
    }
    expect(sizes, [(8, 16), (16, 16), (8, 16), (16, 16), (8, 16)]);
    expect(identical(sources[0], sources[2]), isTrue);
    expect(identical(sources[1], sources[3]), isTrue);
    expect(identical(sources[0], sources[1]), isFalse);
  });
}
