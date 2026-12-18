// The bar of a Sparkline or a BarChart under the mouse: the render
// objects' own mapping from a cell, over the columns they paint (wide and
// narrow data, fromRight, groups and gaps, both directions), and the
// hover callback of the widgets, told as the bar under the mouse changes
// and null when it leaves.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_test/twk_test.dart';

/// [sparkline] laid out [width] × 1.
RenderSparkline laid(RenderSparkline sparkline, int width) {
  sparkline.layout(BoxConstraints.tight(width, 1));
  return sparkline;
}

List<int?> indexes(RenderSparkline s, int width) => [
  for (var x = -1; x <= width; x++) s.indexAt(x, 0),
];

void main() {
  group('RenderSparkline.indexAt', () {
    test('is the column of the value, those that fit a window of the data', () {
      final s = laid(
        RenderSparkline(data: [for (var i = 0; i < 10; i++) 1.0 * i]),
        4,
      );
      // the last four values, 6..9, in columns 0..3
      expect(indexes(s, 4), [null, 6, 7, 8, 9, null]);
    });

    test('ends at the right edge while fewer values than fit', () {
      final s = laid(RenderSparkline(data: const [1, 2, 3]), 5);
      expect(indexes(s, 5), [null, null, null, 0, 1, 2, null]);
    });

    test('starts at the left with fromRight false', () {
      final s = laid(
        RenderSparkline(data: const [1, 2, 3], fromRight: false),
        5,
      );
      expect(indexes(s, 5), [null, 0, 1, 2, null, null, null]);
    });

    test('is as wide as the data where they just fit, any row', () {
      final s = RenderSparkline(data: const [1, 2, 3])
        ..layout(const BoxConstraints.tight(3, 4));
      expect([for (var y = 0; y < 4; y++) s.indexAt(1, y)], [1, 1, 1, 1]);
    });

    test('finds nothing without data or width', () {
      expect(laid(RenderSparkline(data: const []), 3).indexAt(1, 0), isNull);
      expect(laid(RenderSparkline(data: const [1]), 0).indexAt(0, 0), isNull);
    });

    test('agrees with the columns paint draws', () {
      // each column's glyph is that of the value at indexAt(column): the
      // values 1..n fill the row in eighths of n
      const glyphs = ' ▁▂▃▄▅▆▇█';
      for (final (n, w, right) in [
        (7, 3, true),
        (3, 7, true),
        (3, 7, false),
        (5, 5, true),
      ]) {
        final data = [for (var i = 0; i < n; i++) 1.0 + i];
        final s = RenderSparkline(data: data, max: 8, fromRight: right);
        final shot = Shot.render(s, w, 1);
        final painted = shot.rows.single.padRight(w);
        for (var x = 0; x < w; x++) {
          final i = s.indexAt(x, 0);
          expect(
            painted[x],
            i == null ? ' ' : glyphs[data[i].round()],
            reason: '$n values on $w columns, fromRight $right, column $x',
          );
        }
      }
    });
  });

  group('RenderBarChart.barAt', () {
    List<({int group, int bar})?> row(
      RenderBarChart c,
      int cells, {
      bool across = false,
    }) => [
      for (var i = -1; i <= cells; i++) c.barAt(across ? 0 : i, across ? i : 0),
    ];

    final groups = [
      const BarGroup([Bar(1), Bar(2)]),
      const BarGroup([Bar(3)]),
      const BarGroup([Bar(4), Bar(5)]),
    ];

    test('is the bar over the columns it fills, none in the gaps', () {
      final c = RenderBarChart(groups: groups, groupGap: 2)
        ..layout(const BoxConstraints.tight(14, 3));
      // 0 | 2 | (gap 2) 5 | (gap 2) 8 | 10
      expect(row(c, 12), [
        null,
        (group: 0, bar: 0),
        null,
        (group: 0, bar: 1),
        null,
        null,
        (group: 1, bar: 0),
        null,
        null,
        (group: 2, bar: 0),
        null,
        (group: 2, bar: 1),
        null,
        null,
      ]);
    });

    test('is a bar barWidth cells wide', () {
      final c = RenderBarChart(
        groups: groups,
        barWidth: 2,
        barGap: 0,
        groupGap: 1,
      )..layout(const BoxConstraints.tight(20, 3));
      expect(
        [for (var x = 0; x < 11; x++) c.barAt(x, 2)],
        [
          (group: 0, bar: 0),
          (group: 0, bar: 0),
          (group: 0, bar: 1),
          (group: 0, bar: 1),
          null,
          (group: 1, bar: 0),
          (group: 1, bar: 0),
          null,
          (group: 2, bar: 0),
          (group: 2, bar: 0),
          (group: 2, bar: 1),
        ],
      );
    });

    test('leaves out the bars the chart is too narrow for', () {
      final c = RenderBarChart(groups: groups, groupGap: 1)
        ..layout(const BoxConstraints.tight(4, 3));
      // the third group would start at 4, past the edge
      expect(row(c, 4), [
        null,
        (group: 0, bar: 0),
        null,
        (group: 0, bar: 1),
        null,
        null,
      ]);
      expect(c.barAt(4, 0), isNull);
    });

    test('is the bar of the row across, whatever the column', () {
      final c = RenderBarChart(
        groups: groups,
        direction: Axis.horizontal,
        barGap: 0,
        groupGap: 1,
      )..layout(const BoxConstraints.tight(10, 8));
      expect(row(c, 7, across: true), [
        null,
        (group: 0, bar: 0),
        (group: 0, bar: 1),
        null,
        (group: 1, bar: 0),
        null,
        (group: 2, bar: 0),
        (group: 2, bar: 1),
        null,
      ]);
      expect(c.barAt(9, 1), (group: 0, bar: 1));
    });

    test('is not found outside the chart or in one without bars', () {
      final c = RenderBarChart(groups: groups)
        ..layout(const BoxConstraints.tight(8, 3));
      expect(c.barAt(0, -1), isNull);
      expect(c.barAt(0, 3), isNull);
      expect(c.barAt(8, 0), isNull);
      final none = RenderBarChart(groups: const [])
        ..layout(const BoxConstraints.tight(8, 3));
      expect(none.barAt(0, 0), isNull);
    });
  });

  group('onHover', () {
    testTwk('a Sparkline tells the index as the mouse moves and null when '
        'it leaves', (t) async {
      final log = <int?>[];
      await t.pumpWidget(
        Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 2, top: 1),
            child: SizedBox(
              width: 5,
              child: Sparkline(data: const [1, 2, 3], onHover: log.add),
            ),
          ),
        ),
        size: (12, 4),
      );
      await t.mouse(MouseKind.move, 3, 1);
      expect(log, isEmpty, reason: 'column 1 is left of the values');
      await t.mouse(MouseKind.move, 5, 1);
      await t.mouse(MouseKind.move, 5, 1);
      await t.mouse(MouseKind.move, 6, 1);
      expect(log, [1, 2]);
      await t.mouse(MouseKind.move, 10, 3);
      expect(log, [1, 2, null]);
      await t.mouse(MouseKind.move, 4, 1);
      expect(log, [1, 2, null, 0]);
      await t.mouse(MouseKind.move, 3, 1);
      expect(log, [1, 2, null, 0, null]);
    });

    testTwk('a BarChart tells the group and the bar', (t) async {
      final log = <({int group, int bar})?>[];
      await t.pumpWidget(
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 8,
            height: 3,
            child: BarChart(
              groups: const [
                BarGroup([Bar(1), Bar(2)]),
                BarGroup([Bar(3)]),
              ],
              onHover: log.add,
            ),
          ),
        ),
        size: (10, 3),
      );
      await t.mouse(MouseKind.move, 0, 2);
      await t.mouse(MouseKind.move, 1, 2);
      await t.mouse(MouseKind.move, 2, 0);
      await t.mouse(MouseKind.move, 3, 1);
      await t.mouse(MouseKind.move, 9, 1);
      expect(log, [
        (group: 0, bar: 0),
        null,
        (group: 0, bar: 1),
        (group: 1, bar: 0),
        null,
      ]);
    });

    testTwk('without onHover the chart is its render object alone', (t) async {
      await t.pumpWidget(const Sparkline(data: [1]), size: (3, 1));
      expect(find.byType(MouseRegion), findsNothing);
    });
  });
}
