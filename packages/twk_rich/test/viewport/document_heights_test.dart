import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart' show Pen;
import 'package:twk_rich/src/viewport/document_heights.dart';
import 'package:twk_rich/twk_rich.dart';

TextDocItem item(Object key, int rows) => TextDocItem(
  key: key,
  estimatedHeight: rows,
  panes: [
    DocPane(
      id: 0,
      content: const SpanDocContent([('x', Pen())]),
      rawText: 'x',
    ),
  ],
);

void main() {
  test('applies the changes of a document as splices of the index', () {
    final doc = ListDocument([for (var i = 0; i < 10; i++) item(i, 2)]);
    final heights = DocumentHeights(doc, width: 20);
    expect(heights.index.totalRows, 20);
    expect(heights.sync(), HeightSync.same);
    final splices = <(int, int, int)>[];
    doc
      ..insertAll(3, [item('a', 5)])
      ..removeRange(0, 2);
    final result = heights.sync(
      onSplice: (from, o, n) => splices.add((from, o, n)),
    );
    expect(result, HeightSync.edited);
    // one splice for both: the items 0 to 2 of before, the two now there
    expect(splices, [(0, 3, 2)]);
    expect(heights.index.count, 9);
    expect(heights.index.totalRows, 5 + 8 * 2);
    expect(heights.version, doc.version);
  });

  test('a reset or a log that overflowed estimates everything again', () {
    final doc = ListDocument([
      for (var i = 0; i < 4; i++) item(i, 1),
    ], logCapacity: 2);
    final heights = DocumentHeights(doc, width: 20)..index.setMeasured(0, 7);
    expect(heights.index.totalRows, 10);
    for (var i = 0; i < 5; i++) {
      doc.add(item('n$i', 1));
    }
    expect(heights.sync(), HeightSync.reset);
    expect(heights.index.count, 9);
    expect(heights.index.totalRows, 9);
    doc.reset([item('only', 3)]);
    expect(heights.sync(), HeightSync.reset);
    expect(heights.index.totalRows, 3);
  });
}
