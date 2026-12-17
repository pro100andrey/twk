// TextPainter's native tab stops: a tab is one code unit of the text that
// takes the columns up to the next multiple of tabWidth, counted from
// tabOriginCol, in measuring, wrapping, ellipsis, hit testing, selection
// overlays and paint.
import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';

const plain = Pen(fg: Color.rgb(1, 2, 3), bg: Color.rgb(10, 20, 30));
const mark = Pen(bg: Color.rgb(255, 255, 0));
final segmenter = TextSegmenter();

Canvas canvasOf(int w, int h) =>
    Canvas(Surface(w, h), StyleTable(), GlyphTable());

Color bgAt(Canvas c, int x, int y) =>
    c.styles.bgOf(StyleId(c.surface.styleAt(y * c.surface.width + x)));

/// Row [y] of [c] as text, a blank as a dot.
String rowOf(Canvas c, int y) {
  final w = c.surface.width;
  final b = StringBuffer();
  for (var x = 0; x < w; x++) {
    final g = c.surface.glyphAt(y * w + x) & kGlyphMask;
    b.writeCharCode(g == kBlank ? 0x2E : g);
  }
  return b.toString();
}

TextPainter painterOf(
  String text, {
  int tabWidth = 4,
  int origin = 0,
  int width = 20,
  int height = 6,
  TextWrap wrap = TextWrap.none,
  TextOverflow overflow = TextOverflow.clip,
  int? maxLines,
  TextOrder order = TextOrder.logical,
}) =>
    TextPainter(
      [(text, plain)],
      wrap: wrap,
      overflow: overflow,
      maxLines: maxLines,
      tabWidth: tabWidth,
      tabOriginCol: origin,
    )..layout(
      BoxConstraints(maxWidth: width, maxHeight: height),
      segmenter: segmenter,
      order: order,
    );

String paint(TextPainter p, {int w = 20, int h = 6, int row = 0}) {
  final c = canvasOf(w, h);
  p.paint(c, 0, 0);
  return rowOf(c, row);
}

void main() {
  group('measuring and paint', () {
    test('a tab goes to the next multiple of tabWidth', () {
      expect(paint(painterOf('a\tb')), startsWith('a...b'));
      expect(paint(painterOf('ab\tc')), startsWith('ab..c'));
      expect(paint(painterOf('abc\td')), startsWith('abc.d'));
      expect(paint(painterOf('abcd\te')), startsWith('abcd....e'));
      expect(paint(painterOf('\tx')), startsWith('....x'));
      expect(paint(painterOf('\t\tx')), startsWith('........x'));
    });

    test('the width and the intrinsic widths count the tabs', () {
      final p = painterOf('a\tb');
      expect(p.width, 5);
      expect(p.maxIntrinsicWidth(segmenter), 5);
      expect(painterOf('abcd\te').maxIntrinsicWidth(segmenter), 9);
    });

    test('the default is a tab of one column', () {
      final p = painterOf('a\tb', tabWidth: 1);
      expect(p.width, 3);
      expect(paint(p), startsWith('a.b'));
    });

    test('a line break starts the columns again', () {
      final p = painterOf('abc\n\td\nab\tc');
      expect(paint(p, row: 1), startsWith('....d'));
      expect(paint(p, row: 2), startsWith('ab..c'));
      expect(p.width, 5);
    });

    test('tabOriginCol shifts the stops', () {
      // the text starts at column 2: a is at 2, the tab ends at 4
      expect(paint(painterOf('a\tb', origin: 2)), startsWith('a.b'));
      expect(paint(painterOf('\tb', origin: 1)), startsWith('...b'));
      expect(paint(painterOf('\tb', origin: 4)), startsWith('....b'));
    });

    test('a new tabWidth lays it out again', () {
      final p = painterOf('a\tb', tabWidth: 8)..takeInvalidation();
      expect(p.width, 9);
      p.tabWidth = 4;
      expect(p.takeInvalidation(), TextInvalidation.layout);
      p.layout(
        const BoxConstraints(maxWidth: 20, maxHeight: 6),
        segmenter: segmenter,
      );
      expect(p.width, 5);
      expect(paint(p), startsWith('a...b'));
      p.tabOriginCol = 1;
      expect(p.takeInvalidation(), TextInvalidation.layout);
      p.layout(
        const BoxConstraints(maxWidth: 20, maxHeight: 6),
        segmenter: segmenter,
      );
      expect(p.width, 4);
    });

    test('tabs among wide glyphs and several spans', () {
      final p =
          TextPainter(
            [('中', plain), ('\t', mark), ('b\tc', plain)],
            wrap: TextWrap.none,
            tabWidth: 4,
          )..layout(
            const BoxConstraints(maxWidth: 20, maxHeight: 1),
            segmenter: segmenter,
          );
      final c = canvasOf(12, 1);
      p.paint(c, 0, 0);
      // the wide glyph is 2 columns, its tab 2, b at 4, its tab 3
      expect(c.surface.glyphAt(4) & kGlyphMask, 'b'.codeUnitAt(0));
      expect(c.surface.glyphAt(8) & kGlyphMask, 'c'.codeUnitAt(0));
      // the tab's own span styles its columns
      expect(bgAt(c, 2, 0), const Color.rgb(255, 255, 0));
      expect(bgAt(c, 3, 0), const Color.rgb(255, 255, 0));
      expect(bgAt(c, 4, 0), const Color.rgb(10, 20, 30));
    });
  });

  group('wrapping', () {
    test('a tab takes its columns when a line breaks', () {
      // a tab ends at 4; cd would end at 6, over the 5 columns
      final p = painterOf('ab\tcd ef', width: 5, wrap: TextWrap.word);
      expect(p.height, 2);
      // the tab hangs at the end of the row, which draws ab only
      expect(paint(p, w: 5), startsWith('ab'));
      expect(p.lineTextRange(0), (0, 3));
      expect(paint(p, w: 5, row: 1), 'cd.ef');
    });

    test('by character, a tab that does not fit goes to the next row', () {
      final p = painterOf('abc\td', width: 5, wrap: TextWrap.grapheme);
      expect(p.height, 1);
      // the tab at column 3 takes 1; d is at column 4
      expect(paint(p, w: 5), 'abc.d');
      final q = painterOf('abcd\te', width: 5, wrap: TextWrap.grapheme);
      // the tab at column 4 takes 4, over the row: it starts the next
      expect(q.height, 2);
      expect(paint(q, w: 5), startsWith('abcd'));
      expect(paint(q, w: 5, row: 1), startsWith('....e'));
    });

    test('intrinsic height counts them', () {
      final p = painterOf('ab\tcd\tef', width: 6, wrap: TextWrap.grapheme);
      expect(p.intrinsicHeight(6, segmenter: segmenter), 2);
      expect(p.intrinsicHeight(20, segmenter: segmenter), 1);
    });
  });

  group('ellipsis', () {
    test('at the end counts the tab in the room', () {
      final p = painterOf(
        'ab\tcdefgh',
        width: 7,
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
      );
      expect(p.width, 7);
      expect(paint(p, w: 7), 'ab..cd…');
    });

    test('a tab in the middle of the room is cut whole or not at all', () {
      final p = painterOf(
        'ab\tcdefgh',
        width: 4,
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
      );
      // room 3: ab fills 2, the tab would end at 4
      expect(paint(p, w: 4), 'ab….');
    });

    test('at the start the tail follows the ellipsis', () {
      final p = painterOf(
        'abcdefg\th',
        width: 6,
        overflow: TextOverflow.ellipsisStart,
        maxLines: 1,
      );
      // after the mark (column 1) the tail fg\th: g at 2, the tab at 3 is 1
      expect(paint(p, w: 6), '…fg.h.');
    });

    test('in the middle keeps the width', () {
      final p = painterOf(
        'ab\tcdefghijk\tlm',
        width: 9,
        overflow: TextOverflow.ellipsisMiddle,
        maxLines: 1,
      );
      expect(p.width, lessThanOrEqualTo(9));
      final row = paint(p, w: 9);
      expect(row, contains('…'));
      // the head takes the tab and cd the tail left room for
      expect(row, 'ab..cd\u2026lm');
      expect(row.substring(0, p.width), endsWith('lm'));
    });
  });

  group('hit testing', () {
    test('a tab is one cell range over all its columns', () {
      final p = painterOf('ab\tc');
      expect(p.textRangeAt(1, 0), (1, 2));
      for (final x in [2, 3]) {
        expect(p.textRangeAt(x, 0), (2, 3), reason: 'column $x');
        expect(p.cellAt(x, 0), (start: 2, end: 3, isEllipsis: false));
      }
      expect(p.textRangeAt(4, 0), (3, 4));
    });

    test('columnsOf spans the tab', () {
      final p = painterOf('ab\tc');
      expect(p.columnsOf(2, 3, 0), (2, 4));
      expect(p.columnsOf(2, 4, 0), (2, 5));
      expect(p.columnsOf(3, 4, 0), (4, 5));
    });

    test('on a wrapped row the columns count from the row', () {
      final p = painterOf('abcdef\tgh', width: 6, wrap: TextWrap.grapheme);
      // row 1: the tab at column 0 takes 4, g at 4
      expect(p.textRangeAt(0, 1), (6, 7));
      expect(p.textRangeAt(3, 1), (6, 7));
      expect(p.textRangeAt(4, 1), (7, 8));
    });

    test('with tabOriginCol', () {
      final p = painterOf('a\tb', origin: 2);
      // the tab takes 1 column: a at 0, tab at 1, b at 2
      expect(p.textRangeAt(1, 0), (1, 2));
      expect(p.textRangeAt(2, 0), (2, 3));
    });
  });

  group('overlays', () {
    test('a selection over a tab paints all its columns', () {
      final p = painterOf('ab\tcd');
      final c = canvasOf(10, 1);
      p
        ..overlays = [const TextStyleOverlay(2, 3, mark)]
        ..paint(c, 0, 0);
      const base = Color.rgb(10, 20, 30);
      expect(bgAt(c, 1, 0), base);
      expect(bgAt(c, 2, 0), const Color.rgb(255, 255, 0));
      expect(bgAt(c, 3, 0), const Color.rgb(255, 255, 0));
      expect(bgAt(c, 4, 0), base);
    });
  });

  group('visual order', () {
    test('a tab in a row of right to left text', () {
      final p = painterOf('ab\tc אב', order: TextOrder.visual);
      expect(p.width, 8);
      final row = paint(p);
      expect(row.substring(0, 5), 'ab..c');
      expect(p.textRangeAt(2, 0), (2, 3));
      expect(p.textRangeAt(3, 0), (2, 3));
    });
  });

  group('consistency', () {
    const texts = [
      'ab\tcd\tef gh\tij kl mn\to',
      '\ta\t\tb c\td e\n\tfg\thi',
      '中\tb\t文字\tc',
      'ab\tc \u05D0\u05D1\tx y',
    ];
    for (final align in TextAlign.values) {
      for (final wrap in TextWrap.values) {
        for (final overflow in TextOverflow.values) {
          test('paint agrees with textRangeAt: $align $wrap $overflow', () {
            for (final text in texts) {
              for (final origin in [0, 3]) {
                final p =
                    TextPainter(
                      [(text, plain)],
                      wrap: wrap,
                      align: align,
                      overflow: overflow,
                      maxLines: 2,
                      tabWidth: 4,
                      tabOriginCol: origin,
                    )..layout(
                      const BoxConstraints(maxWidth: 11, maxHeight: 4),
                      segmenter: segmenter,
                      order: TextOrder.visual,
                    );
                final c = canvasOf(11, 4);
                p.paint(c, 0, 0);
                for (var y = 0; y < p.height; y++) {
                  for (var x = 0; x < 11; x++) {
                    final g = c.surface.glyphAt(y * 11 + x) & kGlyphMask;
                    final (a, b) = p.textRangeAt(x, y);
                    if (g == kBlank || g == 0 || g > 0x2FF || a >= b) {
                      continue;
                    }
                    expect(
                      text.substring(a, b).contains(String.fromCharCode(g)),
                      isTrue,
                      reason: '$text origin $origin at $x,$y: ${rowOf(c, y)}',
                    );
                  }
                }
              }
            }
          });
        }
      }
    }

    test('an edit of spans with tabs agrees with a fresh painter', () {
      final p = painterOf('ab\tcd\tef\ngh\ti', wrap: TextWrap.word);
      paint(p);
      p
        ..spans = [('ab\tcd\t', plain), ('XY\tef\ngh\ti', mark)]
        ..layout(
          const BoxConstraints(maxWidth: 20, maxHeight: 6),
          segmenter: segmenter,
        );
      expect(p.debugDiffFromFresh(segmenter), isNull);
      final fresh = painterOf('ab\tcd\tXY\tef\ngh\ti', wrap: TextWrap.word);
      expect(paint(p), paint(fresh));
      expect(paint(p, row: 1), paint(fresh, row: 1));
      expect(p.width, fresh.width);
    });
  });
}
