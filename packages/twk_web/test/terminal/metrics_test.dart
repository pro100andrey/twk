import 'package:test/test.dart';
import 'package:twk_web/src/terminal/model/metrics.dart';

void main() {
  test(
    "the cell is the font's advance and line height in whole device pixels",
    () {
      final m = Metrics(advance: 7.2, lineHeight: 17.4);
      expect((m.cellWidth, m.cellHeight), (7, 17));
      final m2 = Metrics(advance: 7.2, lineHeight: 17.4, dpr: 2);
      expect((m2.cellWidth, m2.cellHeight), (14, 35));
      expect(m2.cssCellWidth, 7);
      expect(m2.cssCellHeight, 17.5);
    },
  );

  test('a cell is at least a pixel', () {
    final m = Metrics(advance: 0.2, lineHeight: 0.1);
    expect((m.cellWidth, m.cellHeight), (1, 1));
  });

  test('the grid that fits an area, and the canvas that grid needs', () {
    final m = Metrics(advance: 8, lineHeight: 16, dpr: 1.5);
    // 12 x 24 device pixels a cell
    expect(m.columnsFor(800), 100);
    expect(m.rowsFor(600), 37);
    expect(m.pixelWidth(100), 1200);
    expect(m.pixelHeight(37), 888);
    expect(m.columnsFor(1), 1);
  });

  test('refuses sizes that are not positive', () {
    expect(() => Metrics(advance: 0, lineHeight: 1), throwsArgumentError);
    expect(
      () => Metrics(advance: 1, lineHeight: 1, dpr: 0),
      throwsArgumentError,
    );
    expect(
      () => Metrics(advance: double.nan, lineHeight: 1),
      throwsArgumentError,
    );
  });

  test('metrics and fonts compare by value', () {
    expect(
      Metrics(advance: 8, lineHeight: 16),
      Metrics(advance: 8.2, lineHeight: 16.1),
    );
    expect(
      const TerminalFont(family: 'm', size: 12),
      const TerminalFont(family: 'm', size: 12),
    );
    expect(
      const TerminalFont(family: 'm', size: 12),
      isNot(const TerminalFont(family: 'm', size: 13)),
    );
  });
}
