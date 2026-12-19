// A line drawn in visual order measures its tabs as laid out, in the
// order the text is stored: what layout reports is what paint draws and
// what hit-testing finds. An ellipsis wider than the box is not drawn
// past it.
import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';

/// [p] laid out [w] wide by [seg] in [order] and painted at column 0,
/// each row as text: '.' a blank, '_' the second cell of a wide one.
List<String> drawn(
  TextPainter p,
  int w, {
  TextOrder order = TextOrder.visual,
  TextSegmenter? seg,
  int rows = 1,
  int extra = 4,
}) {
  final s = seg ?? TextSegmenter();
  p.layout(
    BoxConstraints(maxWidth: w, maxHeight: rows),
    segmenter: s,
    order: order,
  );
  final cw = w + extra;
  final c = Canvas(Surface(cw, rows), StyleTable(), GlyphTable(), segmenter: s);
  p.paint(c, 0, 0);
  return [
    for (var y = 0; y < rows; y++)
      [
        for (var x = 0; x < cw; x++)
          switch (c.surface.glyphAt(y * cw + x)) {
            kBlank => '.',
            final g when (g & kCont) != 0 => '_',
            final g when (g & kGlyphMask) > 0xFFFF => '#',
            final g => String.fromCharCode(g & kGlyphMask),
          },
      ].join(),
  ];
}

void main() {
  group('tabs in a line in visual order', () {
    // the paragraph runs right to left: "ab", the tab, then the word
    const text = 'שלום\tab';
    for (final align in [TextAlign.left, TextAlign.right, TextAlign.center]) {
      test('are as wide as laid out, aligned ${align.name}', () {
        final p = TextPainter(
          [(text, const Pen())],
          tabWidth: 4,
          align: align,
          wrap: TextWrap.none,
        );
        final row = drawn(p, 20, extra: 0).single.substring(0, 10);
        expect(p.width, 10);
        expect(row, 'ab....םולש');
      });
    }

    test('are the cells hit-testing finds', () {
      final p = TextPainter(
        [(text, const Pen())],
        tabWidth: 4,
        wrap: TextWrap.none,
      );
      final row = drawn(p, 20).single;
      // the tab is the cells between "ab" and the word
      for (var x = 0; x < 10; x++) {
        final cell = p.cellAt(x, 0)!;
        final cluster = text.substring(cell.start, cell.end);
        expect(cluster, x >= 2 && x < 6 ? '\t' : isNot('\t'), reason: '$x');
        if (x < 2 || x >= 6) {
          expect(row[x], isNot('.'), reason: 'cell $x of $row');
        }
      }
    });

    for (final ov in [
      TextOverflow.ellipsis,
      TextOverflow.ellipsisStart,
      TextOverflow.ellipsisMiddle,
    ]) {
      test('with an ellipsis stay inside the width, ${ov.name}', () {
        final p = TextPainter(
          [('שלום😀\tabcdefgh', const Pen())],
          tabWidth: 4,
          overflow: ov,
          wrap: TextWrap.none,
        );
        final row = drawn(p, 10).single;
        expect(p.width, lessThanOrEqualTo(10));
        expect(row.substring(10), '.' * 4, reason: row);
        expect(row.substring(p.width), '.' * (14 - p.width), reason: row);
      });
    }
  });

  group('an ellipsis wider than the box', () {
    final wide = TextSegmenter(ambiguousWidth: 2);
    for (final ov in [
      TextOverflow.ellipsis,
      TextOverflow.ellipsisStart,
      TextOverflow.ellipsisMiddle,
    ]) {
      test('is not drawn, ${ov.name}', () {
        final p = TextPainter(
          [('abcdef', const Pen())],
          overflow: ov,
          wrap: TextWrap.none,
        );
        final row = drawn(p, 1, order: TextOrder.logical, seg: wide).single;
        expect(row, isNot(contains('…')));
        expect(row, isNot(contains('_')));
      });
    }
  });
}
