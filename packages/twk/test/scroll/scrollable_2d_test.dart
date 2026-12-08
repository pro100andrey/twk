// A Scrollable2D: a viewport on a vertical and a horizontal position, the
// keys and the wheel moving each along its axis, a Scrollbar per axis
// showing both.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_test/twk_test.dart';

/// Shows `row r col c` for the two positions.
Widget viewport(BuildContext context, ScrollPosition v, ScrollPosition h) =>
    LayoutBuilder(
      builder: (context, constraints) {
        v.applyExtents(constraints.maxHeight, 30);
        h.applyExtents(constraints.maxWidth, 60);
        return ListenableBuilder(
          listenable: Listenable.merge([v, h]),
          builder: (context, _) => Text('row ${v.pixels} col ${h.pixels}'),
        );
      },
    );

void main() {
  group('Scrollable2D', () {
    testTwk('the keys and the wheel move each axis, the controllers read '
        'both', (t) async {
      final v = ScrollController();
      addTearDown(v.dispose);
      final h = ScrollController();
      addTearDown(h.dispose);
      await t.pumpWidget(
        Scrollable2D(
          autofocus: true,
          verticalController: v,
          horizontalController: h,
          viewportBuilder: viewport,
        ),
        size: (20, 10),
      );
      expect(t.lines[0], startsWith('row 0 col 0'));
      await t.press('down');
      await t.press('right');
      await t.press('right');
      expect((v.offset, h.offset), (1, 2));
      await t.mouse(MouseKind.wheelDown, 2, 2);
      await t.pump(const Duration(milliseconds: 100));
      expect(v.offset, greaterThan(1));
      expect(h.offset, 2);
      await t.mouse(MouseKind.wheelRight, 2, 2);
      await t.pump(const Duration(milliseconds: 100));
      expect(h.offset, greaterThan(2));
      v.jumpTo(5);
      h.jumpTo(7);
      await t.pump();
      expect(t.lines[0], startsWith('row 5 col 7'));
    });

    testTwk('a Scrollbar per axis above it draws both bars', (t) async {
      final v = ScrollController();
      addTearDown(v.dispose);
      final h = ScrollController();
      addTearDown(h.dispose);
      await t.pumpWidget(
        Scrollbar(
          axis: Axis.vertical,
          child: Scrollbar(
            axis: Axis.horizontal,
            child: Scrollable2D(
              verticalController: v,
              horizontalController: h,
              viewportBuilder: viewport,
            ),
          ),
        ),
        size: (20, 10),
      );
      // 9 rows of 30 in column 19, 19 columns of 60 in row 9: 3 cells of
      // thumb, then the track; 6 of thumb, then the track
      String cellAt(int x, int y) =>
          t.cell(x, y).attrs & Attr.reverse != 0 ? 'thumb' : 'track';
      expect(
        [for (var y = 0; y < 9; y++) cellAt(19, y)],
        [
          ...List.filled(3, 'thumb'),
          ...List.filled(6, 'track'),
        ],
      );
      expect(
        [for (var x = 0; x < 19; x++) cellAt(x, 9)],
        [
          ...List.filled(6, 'thumb'),
          ...List.filled(13, 'track'),
        ],
      );
      v.jumpTo(21);
      h.jumpTo(41);
      await t.pump();
      expect(cellAt(19, 8), 'thumb');
      expect(cellAt(0, 0), 'track');
      expect(cellAt(18, 9), 'thumb');
      expect(cellAt(0, 9), 'track');
    });
  });
}
