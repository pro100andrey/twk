// A window of a long unwrapped line: TextPainter.columnWindow finds the
// code units that show in some columns without reading the rest of the
// line, and a painter given that window (its tabOriginCol the window's
// column) splits and measures only it and paints what the whole line would
// in those columns.
import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';

const pen = Pen(fg: Color.rgb(1, 2, 3));
final segmenter = TextSegmenter();

const unit = 'ab\tc世界d́e\t😀 x\u{1F1E9}\u{1F1EA}y é\tz ';

String lineOf(int units) {
  final b = StringBuffer();
  while (b.length < units) {
    b.write(unit);
  }
  return b.toString();
}

TextPainter painterOf(String text, int tabWidth, {int origin = 0}) =>
    TextPainter(
      [(text, pen)],
      wrap: TextWrap.none,
      tabWidth: tabWidth,
      tabOriginCol: origin,
    )..layout(
      const BoxConstraints(maxWidth: 1 << 20, maxHeight: 1),
      segmenter: segmenter,
    );

// one table of each for every paint: the ids of clusters are the tables'
final styles = StyleTable();
final glyphs = GlyphTable();

List<int> painted(TextPainter p, int x, int w) {
  final surface = Surface(w, 1);
  p.paint(Canvas(surface, styles, glyphs), x, 0);
  return [...surface.cells, ...surface.styles];
}

void main() {
  test('a window paints what the whole line paints in its columns', () {
    final line = lineOf(3000);
    for (final tabs in [1, 4, 8]) {
      final whole = painterOf(line, tabs);
      for (final startCol in [0, 1, 2, 5, 6, 7, 9, 10, 11, 13, 100, 1001]) {
        for (final w in [0, 1, 7, 30]) {
          final win = TextPainter.columnWindow(
            line,
            startCol,
            w,
            tabWidth: tabs,
          );
          final why = 'tabs $tabs, columns $startCol + $w: $win';
          expect(win.col, lessThanOrEqualTo(startCol), reason: why);
          expect(
            win.col + win.cols,
            greaterThanOrEqualTo(startCol + w),
            reason: why,
          );
          final part = painterOf(
            line.substring(win.start, win.end),
            tabs,
            origin: win.col,
          );
          expect(part.width, win.cols, reason: why);
          expect(
            painted(part, win.col - startCol, w),
            painted(whole, -startCol, w),
            reason: why,
          );
        }
      }
    }
  });

  test('scrolling on from the last window finds the same one', () {
    final line = lineOf(5000);
    var from = TextPainter.columnWindow(line, 0, 40, tabWidth: 4);
    for (var col = 3; col < 700; col += 37) {
      final fresh = TextPainter.columnWindow(line, col, 40, tabWidth: 4);
      final next = TextPainter.columnWindow(
        line,
        col,
        40,
        tabWidth: 4,
        fromOffset: from.start,
        fromCol: from.col,
      );
      expect(next, fresh, reason: 'column $col');
      from = next;
    }
  });

  test('a window of a 10 MB line splits only its own clusters', () {
    final line = lineOf(10 * 1024 * 1024);
    // a window deep in the line, found from where the last one was
    final near = TextPainter.columnWindow(line, 8000000, 200, tabWidth: 4);
    final win = TextPainter.columnWindow(
      line,
      8000500,
      200,
      tabWidth: 4,
      fromOffset: near.start,
      fromCol: near.col,
    );
    expect(win.end - win.start, lessThan(400));
    final p = painterOf(line.substring(win.start, win.end), 4, origin: win.col);
    expect(p.debugClustersSplit, lessThan(400));
    expect(p.width, win.cols);
  });
}
