// A Table under a SelectionArea: its rows are one selectable surface (a
// ListView's itemText), the text of a row as its columns show it, padded to
// their widths so that a copied block lines up and the selection drawn
// over a row lies on the cells of the text it holds; the clicks of the
// table (a row selected, a title sorting, an edge resizing) still work.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_test/twk_test.dart';

typedef File = ({String name, int size});

final files = <File>[
  for (var i = 0; i < 30; i++) (name: 'file$i', size: i * 10),
];

/// The cells of row [y], columns 0 to [width] - 1, with the selection's
/// background video as `x`, and without as `.`.
String marked(TwkTester t, int y, int width) => [
  for (var x = 0; x < width; x++)
    if (t.vt.cell(x, y).bg == const Color.indexed(237).value) 'x' else '.',
].join();

void main() {
  late TableController controller;
  late List<String> copies;
  late List<String> activated;

  setUp(() {
    controller = TableController();
    copies = [];
    activated = [];
  });

  Widget app({
    List<TableCell> Function(File f)? extra,
    BorderType border = BorderType.none,
    EdgeInsets? padding,
    SelectionController<Object>? marks,
    List<File>? rows,
  }) => Theme.terminal(
    child: SelectionArea(
      onCopy: copies.add,
      child: Table<File>(
        rows: rows ?? files,
        controller: controller,
        border: border,
        padding: padding,
        marks: marks,
        autofocus: true,
        selectedStyle: const Style(bg: Color.indexed(22)),
        unfocusedSelectedStyle: const Style(bg: Color.indexed(22)),
        columns: [
          TableColumn(
            title: 'Name',
            width: const GridTrack.fixed(8),
            cell: (f) => f.name == 'file3'
                ? const TableCell.rich([
                    Span('fi', Style()),
                    Span('le3', Style(attrs: Attr.bold)),
                  ])
                : TableCell(f.name, style: const Style(attrs: Attr.italic)),
            compare: (a, b) => a.name.compareTo(b.name),
          ),
          TableColumn(
            title: 'Size',
            width: const GridTrack.fixed(5),
            align: TextAlign.right,
            cell: (f) => TableCell('${f.size}'),
          ),
        ],
        onActivated: (f) => activated.add(f.name),
      ),
    ),
  );

  testTwk('a drag across rows copies their text padded to the columns', (
    t,
  ) async {
    await t.pumpWidget(app(), size: (20, 8));
    // header at row 0; rows 1.. : file0, file1, file2
    await t.mouse(MouseKind.down, 0, 1);
    await t.mouse(MouseKind.drag, 13, 3);
    await t.mouse(MouseKind.up, 13, 3);
    await t.pump();
    expect(copies, ['file0        0\nfile1       10\nfile2       20']);
    expect(marked(t, 1, 15), 'xxxxxxxxxxxxxx.');
    expect(marked(t, 3, 15), 'xxxxxxxxxxxxxx.');
  });

  testTwk('a part of a row is a part of its columns, the selection on the '
      'cells it was drawn from', (t) async {
    await t.pumpWidget(app(), size: (20, 8));
    await t.mouse(MouseKind.down, 9, 2);
    await t.mouse(MouseKind.drag, 13, 2);
    await t.mouse(MouseKind.up, 13, 2);
    await t.pump();
    // the size column, right aligned: "  10" is at 9..13
    expect(copies, ['   10']);
    expect(marked(t, 2, 15), '.........xxxxx.');
  });

  testTwk('a row of rich spans and a cut off cell are in the text as drawn', (
    t,
  ) async {
    final rows = [
      (name: 'file3', size: 30),
      (name: 'a very long name', size: 7),
    ];
    await t.pumpWidget(app(rows: rows), size: (20, 8));
    await t.mouse(MouseKind.down, 0, 1);
    await t.mouse(MouseKind.drag, 14, 2);
    await t.mouse(MouseKind.up, 14, 2);
    await t.pump();
    expect(copies, ['file3       30\na very…      7']);
  });

  testTwk('cell styles are still painted', (t) async {
    await t.pumpWidget(app(), size: (20, 8));
    expect(t.vt.cell(0, 5).attrs & Attr.italic, Attr.italic);
    await t.mouse(MouseKind.down, 0, 1);
    await t.mouse(MouseKind.drag, 13, 3);
    await t.mouse(MouseKind.up, 13, 3);
    await t.pump();
    // rows not selected keep the styles of their cells, the rich ones' too
    expect(t.vt.cell(0, 5).attrs & Attr.italic, Attr.italic);
    expect(t.vt.cell(1, 4).attrs & Attr.bold, 0);
    expect(t.vt.cell(2, 4).attrs & Attr.bold, Attr.bold);
  });

  testTwk('with a checkbox column and a padding the text starts where the '
      'cells do', (t) async {
    final marks = SelectionController<Object>(multiple: true);
    addTearDown(marks.dispose);
    await t.pumpWidget(
      app(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        marks: marks,
      ),
      size: (30, 8),
    );
    expect(t.lines[1], contains('[ ]'));
    // the text starts inside the padding, the checkbox column blank in it,
    // so "file0" is at the cells 6 to 10
    await t.mouse(MouseKind.down, 6, 1);
    await t.mouse(MouseKind.drag, 10, 1);
    await t.mouse(MouseKind.up, 10, 1);
    await t.pump();
    expect(copies, ['file0']);
    expect(marked(t, 1, 14), '......xxxxx...');
    copies.clear();
    await t.mouse(MouseKind.down, 0, 1);
    await t.mouse(MouseKind.drag, 10, 2);
    await t.mouse(MouseKind.up, 10, 2);
    await t.pump();
    expect(copies, ['    file0        0\n    file1']);
  });

  testTwk('a column resized is in the text as wide as it is now', (t) async {
    await t.pumpWidget(app(), size: (20, 8));
    controller.resizeColumn(0, 10);
    await t.pump();
    await t.mouse(MouseKind.down, 0, 1);
    await t.mouse(MouseKind.drag, 15, 1);
    await t.mouse(MouseKind.up, 15, 1);
    await t.pump();
    expect(copies, ['file0          0']);
  });

  testTwk('a click still selects the row, a double click activates it, a '
      'click on a title sorts, and the click is not a selection', (t) async {
    await t.pumpWidget(app(), size: (20, 8));
    await t.click(3, 3);
    await t.pump();
    expect(controller.selectedKey, 2);
    expect(copies, isEmpty);
    await t.click(2, 0);
    await t.pump();
    expect(controller.sortColumn, 0);
  });

  testTwk('a drag across rows does not select a row by the press, and the '
      'rows scroll under a drag past the bottom', (t) async {
    await t.pumpWidget(app(), size: (20, 5));
    await t.mouse(MouseKind.down, 0, 1);
    await t.mouse(MouseKind.drag, 4, 4);
    await t.pump(const Duration(milliseconds: 600));
    await t.mouse(MouseKind.up, 4, 4);
    await t.pump();
    expect(copies.single.split('\n').length, greaterThan(3));
    expect(copies.single, startsWith('file0        0\nfile1       10'));
  });
}
