// What a text item says of where its panes go: columns of widths of their
// own, the room left empty to the right, a rule under the last row, a gutter
// on every row, panes aligned within their room, and whether a selection
// that starts in a pane stays in it.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

DocPane cell(
  String text, {
  int id = 0,
  int gutter = 0,
  TextAlign align = TextAlign.left,
  bool everyRow = false,
}) => DocPane(
  id: id,
  content: SpanDocContent([(text, const Pen())]),
  rawText: text,
  gutterWidth: gutter,
  gutterSpans: gutter == 0 ? const [] : [('|'.padLeft(gutter), const Pen())],
  gutterEveryRow: everyRow,
  align: align,
);

Widget view(List<DocItem> items, {RichDocumentController? controller}) =>
    RichViewport(document: ListDocument(items), controller: controller);

void main() {
  test('paneSpan: equal shares without paneWidths, their own with', () {
    final equal = TextDocItem(
      key: 0,
      panes: [cell('a'), cell('b', id: 1)],
      indentLeft: 1,
      indentRight: 2,
    );
    expect(equal.paneSpan(13, 0), (1, 5));
    expect(equal.paneSpan(13, 1), (6, 5));
    final own = TextDocItem(
      key: 0,
      panes: [cell('a'), cell('b', id: 1)],
      paneWidths: const [3, 4],
      indentLeft: 1,
    );
    expect(own.paneSpan(20, 0), (1, 3));
    expect(own.paneSpan(20, 1), (4, 4));
    expect(own.paneSpan(6, 1), (4, 2), reason: 'cut by the room');
    // the two halves of a span, which a drag asks for with no record made
    for (final (item, width) in [(equal, 13), (own, 20), (own, 6)]) {
      for (var k = 0; k < 2; k++) {
        expect(item.paneColumn(width, k), item.paneSpan(width, k).$1);
        expect(item.paneWidth(width, k), item.paneSpan(width, k).$2);
      }
    }
  });

  testTwk('panes of widths of their own, a gutter on each row of a wrapped '
      'pane, a rule under the rows, a room left at the right', (t) async {
    await t.pumpWidget(
      view([
        TextDocItem(
          key: 0,
          panes: [
            cell('ab', align: TextAlign.right),
            cell('cd ef', id: 1, gutter: 2, everyRow: true),
          ],
          paneWidths: const [4, 5],
          wrap: TextWrap.word,
          footer: const [('-----', Pen())],
          lockPanes: false,
        ),
        TextDocItem(
          key: 1,
          panes: [cell('abcdefghi')],
          wrap: TextWrap.grapheme,
          indentRight: 3,
          indentLeft: 1,
        ),
      ]),
      size: (12, 6),
    );
    expect(t.lines.take(5), [
      '  ab |cd',
      '     |ef',
      '-----',
      ' abcdefgh',
      ' i',
    ]);
  });

  testTwk('a selection crosses the panes of an item that does not lock them, '
      'and copies them with the separator between', (t) async {
    final copies = <String>[];
    await t.pumpWidget(
      SelectionArea(
        onCopy: copies.add,
        child: view([
          for (var i = 0; i < 2; i++)
            TextDocItem(
              key: i,
              panes: [cell('ab$i'), cell('cd$i', id: 1)],
              paneWidths: const [4, 4],
              lockPanes: false,
            ),
        ]),
      ),
      size: (12, 3),
    );
    await t.mouse(MouseKind.down, 1, 0);
    await t.mouse(MouseKind.drag, 5, 1);
    await t.mouse(MouseKind.up, 5, 1);
    expect(copies, ['b0\tcd0\nab1\tcd']);
  });

  testTwk('panes that lock a selection copy the one it started in', (t) async {
    final copies = <String>[];
    await t.pumpWidget(
      SelectionArea(
        onCopy: copies.add,
        child: view([
          for (var i = 0; i < 2; i++)
            TextDocItem(
              key: i,
              panes: [cell('ab$i'), cell('cd$i', id: 1)],
              paneWidths: const [4, 4],
            ),
        ]),
      ),
      size: (12, 3),
    );
    await t.mouse(MouseKind.down, 5, 0);
    await t.mouse(MouseKind.drag, 6, 1);
    await t.mouse(MouseKind.up, 6, 1);
    expect(copies, ['d0\ncd1']);
  });
}
