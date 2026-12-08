// The presenter's blank-count table follows the style ids a frame uses: a
// table a peak grew shrinks back after a run of frames that need little.
import 'package:test/test.dart';
import 'package:twk_core/src/canvas.dart';
import 'package:twk_core/src/presenter.dart';
import 'package:twk_core/src/style.dart';
import 'package:twk_core/src/surface.dart';

void main() {
  late StyleTable styles;
  late GlyphTable glyphs;
  late Presenter presenter;

  // a frame of blanks, each of its first [n] cells in a style of its own
  Surface frame(int n) {
    final surface = Surface(n, 1);
    final canvas = Canvas(surface, styles, glyphs);
    for (var i = 0; i < n; i++) {
      canvas.fill(
        i,
        0,
        1,
        1,
        styles.pen(Pen(bg: Color.rgb(i & 255, (i >> 8) & 255, 1))),
      );
    }
    return surface;
  }

  setUp(() {
    styles = StyleTable();
    glyphs = GlyphTable();
    presenter = Presenter(300, 1, styles, glyphs);
  });

  test('the table grows with the style ids and shrinks after a quiet run', () {
    presenter
      ..invalidate()
      ..present(frame(300));
    final grown = presenter.blankCountsLength;
    expect(grown, greaterThan(256));
    final quiet = Surface(300, 1);
    for (var i = 0; i < 200; i++) {
      presenter
        ..invalidate()
        ..present(quiet);
    }
    expect(presenter.blankCountsLength, lessThan(grown));
    expect(presenter.blankCountsLength, 64);
  });

  test('steady frames leave the table as it is', () {
    presenter
      ..invalidate()
      ..present(frame(300));
    final grown = presenter.blankCountsLength;
    for (var i = 0; i < 200; i++) {
      presenter
        ..invalidate()
        ..present(frame(300));
    }
    expect(presenter.blankCountsLength, grown);
  });
}
