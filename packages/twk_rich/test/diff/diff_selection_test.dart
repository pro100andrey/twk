// A DiffView below a SelectionArea: its lines selected with the mouse and
// copied as they read (the code as shown, numbers and signs left out), the
// selected part drawn, side by side too.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

const source = '''
diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -1,4 +1,4 @@
 void main() {
-  print('hello');
+  print('hi');
   return;
 }
@@ -10,4 +10,3 @@ void other() {
 a();
-b(1);
-c(2);
+b(3);
 d();
''';

final int selected = const Color.indexed(237).value;

Widget app({
  required DiffLayout layout,
  required void Function(String) onCopy,
  Diff? diff,
  SelectionAreaController? controller,
}) => Theme.terminal(
  child: SelectionArea(
    onCopy: onCopy,
    controller: controller,
    child: DiffView(
      diff ?? Diff.parse(source),
      layout: layout,
    ),
  ),
);

/// The columns of row [y] from [from] to [to] with the selection's
/// background, as `x`, and without, as `.`.
String marked(TwkTester t, int y, int from, int to) => [
  for (var x = from; x < to; x++)
    if (t.vt.cell(x, y).bg == selected) 'x' else '.',
].join();

void main() {
  testTwk('unified: a drag copies the code of the lines, numbers and signs '
      'left out, and draws only the code selected', (t) async {
    final copies = <String>[];
    await t.pumpWidget(
      app(layout: DiffLayout.unified, onCopy: copies.add),
      size: (42, 12),
    );
    // row 1 is ' 1  1   void main() {'; the code starts at column 8
    await t.mouse(MouseKind.down, 13, 1);
    await t.mouse(MouseKind.drag, 12, 3);
    await t.mouse(MouseKind.up, 12, 3);
    await t.pump();
    expect(copies, ["main() {\n  print('hello');\n  pri"]);
    expect(marked(t, 1, 0, 20), '.............xxxxxxx');
    expect(marked(t, 2, 0, 12), '........xxxx');
    expect(marked(t, 3, 0, 14), '........xxxxx.');
  });

  testTwk('unified: a press on the gutter selects nothing of it, the rows '
      'left out and the file are selected as shown, all of the diff is '
      'selected by selectAll', (t) async {
    final copies = <String>[];
    final controller = SelectionAreaController();
    addTearDown(controller.dispose);
    await t.pumpWidget(
      app(
        layout: DiffLayout.unified,
        onCopy: copies.add,
        controller: controller,
      ),
      size: (42, 12),
    );
    controller.selectAll();
    await t.pump();
    expect(
      controller.text,
      [
        'lib/a.dart',
        'void main() {',
        "  print('hello');",
        "  print('hi');",
        '  return;',
        '}',
        '⋯ 5 unchanged lines  void other() {',
        'a();',
        'b(1);',
        'c(2);',
        'b(3);',
        'd();',
      ].join('\n'),
    );
    // the number and the sign are not drawn selected
    expect(marked(t, 1, 0, 9), '........x');
    expect(marked(t, 6, 0, 12), '......xxxxxx');
  });

  testTwk('unified: rows that scroll in by a drag past the bottom are in '
      'the copy', (t) async {
    final copies = <String>[];
    await t.pumpWidget(
      app(layout: DiffLayout.unified, onCopy: copies.add),
      size: (42, 5),
    );
    await t.mouse(MouseKind.down, 8, 1);
    await t.mouse(MouseKind.drag, 20, 4);
    await t.pump(const Duration(milliseconds: 600));
    await t.mouse(MouseKind.up, 20, 4);
    await t.pump();
    final lines = copies.single.split('\n');
    expect(lines.first, 'void main() {');
    expect(lines.length, greaterThan(4));
    expect(lines.take(3), [
      'void main() {',
      "  print('hello');",
      "  print('hi');",
    ]);
  });

  testTwk('a tab is copied as the tab it is', (t) async {
    final copies = <String>[];
    await t.pumpWidget(
      app(
        layout: DiffLayout.unified,
        onCopy: copies.add,
        diff: Diff.between('a\tb\n', 'ab\tc\n'),
      ),
      size: (30, 3),
    );
    await t.mouse(MouseKind.down, 6, 0);
    await t.mouse(MouseKind.drag, 20, 1);
    await t.mouse(MouseKind.up, 20, 1);
    await t.pump();
    expect(copies.single, 'a\tb\nab\tc');
  });

  testTwk('side by side: each side of a row is a text of its own, the '
      'sides of a row joined by a tab, a side without a line none', (t) async {
    final copies = <String>[];
    final controller = SelectionAreaController();
    addTearDown(controller.dispose);
    await t.pumpWidget(
      app(
        layout: DiffLayout.sideBySide,
        onCopy: copies.add,
        controller: controller,
      ),
      size: (49, 11),
    );
    controller.selectAll();
    await t.pump();
    expect(controller.text.split('\n'), [
      'lib/a.dart',
      'void main() {\tvoid main() {',
      "  print('hello');\t  print('hi');",
      '  return;\t  return;',
      '}\t}',
      '⋯ 5 unchanged lines  void other() {',
      'a();\ta();',
      'b(1);\tb(3);',
      'c(2);',
      'd();\td();',
    ]);
    controller.clear();
    await t.pump();
    // from the 'p' of the old print to the 'p' of the new one: the drag
    // stays in the old pane, and goes on to the next row from its end
    await t.mouse(MouseKind.down, 7, 2);
    await t.mouse(MouseKind.drag, 32, 2);
    await t.mouse(MouseKind.up, 32, 2);
    await t.pump();
    expect(copies.single, "print('hello');\n");
    expect(marked(t, 2, 5, 24), '..xxxxxxxxxxxxxxx..');
    expect(marked(t, 2, 25, 38), '.............');
  });

  testTwk('side by side: a drag that starts in the new pane stays in it, '
      'the old side and the rows it has no line in left out', (t) async {
    final copies = <String>[];
    await t.pumpWidget(
      app(layout: DiffLayout.sideBySide, onCopy: copies.add),
      size: (49, 11),
    );
    // from the 'p' of the new print, to the left of the new pane and below
    await t.mouse(MouseKind.down, 32, 2);
    await t.mouse(MouseKind.drag, 3, 9);
    await t.mouse(MouseKind.up, 3, 9);
    await t.pump();
    expect(
      copies.single,
      "print('hi');\n  return;\n}\n⋯ 5 unchanged lines  "
      'void other() {\na();\nb(3);\n',
    );
    expect(marked(t, 3, 0, 24), '........................');
    expect(marked(t, 3, 25, 49), '.....xxxxxxxxx..........');
  });

  /// The diff with a line added between two, side by side, under an app
  /// that keeps what it copies in [copies].
  Future<void> pumpAdded(TwkTester t, List<String> copies) async {
    await t.pumpWidget(
      app(
        layout: DiffLayout.sideBySide,
        onCopy: copies.add,
        diff: Diff.between('a\nb\nd\n', 'a\nb\nc\nd\n'),
      ),
      size: (30, 6),
    );
    // rows: 'a', 'b', the added 'c', 'd'
    expect(t.lines.take(4), [
      '1   a          │1   a',
      '2   b          │2   b',
      '               │3 + c',
      '3   d          │4   d',
    ]);
  }

  /// A drag from [from] to [to] of what is pumped, what it copied.
  Future<String> drag(
    TwkTester t,
    List<String> copies,
    (int, int) from,
    (int, int) to,
  ) async {
    copies.clear();
    await t.mouse(MouseKind.down, from.$1, from.$2);
    await t.mouse(MouseKind.drag, to.$1, to.$2);
    await t.mouse(MouseKind.up, to.$1, to.$2);
    await t.pump();
    return copies.isEmpty ? '<no copy>' : copies.single;
  }

  testTwk('side by side: a row with a line on the new side only is left out '
      'of a copy of the old side, and the next drag in the other side '
      'is locked to that side, in one app instance', (t) async {
    final copies = <String>[];
    await pumpAdded(t, copies);
    expect(await drag(t, copies, (4, 0), (5, 3)), 'a\nb\nd');
    expect(await drag(t, copies, (20, 0), (21, 3)), 'a\nb\nc\nd');
    expect(await drag(t, copies, (4, 0), (5, 3)), 'a\nb\nd');
  });

  testTwk('side by side: a drag that starts in the blank half of a row with '
      'a line on one side only is locked to the side that has the line', (
    t,
  ) async {
    final copies = <String>[];
    await pumpAdded(t, copies);
    // the old side of the added row is blank: the drag is of the new side
    expect(await drag(t, copies, (5, 2), (21, 3)), 'c\nd');
    // from the old side, down to the blank half, and up to the first row
    expect(await drag(t, copies, (4, 0), (5, 2)), 'a\nb\n');
  });

  testTwk('side by side: a drag that starts on the separator is locked to '
      'the side nearest by column, the old one on the line between', (
    t,
  ) async {
    final copies = <String>[];
    await pumpAdded(t, copies);
    // past the end of the old line 'a', so the copy starts after it
    expect(await drag(t, copies, (15, 0), (4, 3)), 'b\nd');
    // on the separator of the row with a new side only: its only side
    expect(await drag(t, copies, (15, 2), (21, 3)), 'c\nd');
  });

  testTwk('side by side: a drag that starts on a file row, which spans both '
      'sides, is locked to neither: the rows after it are copied whole', (
    t,
  ) async {
    final copies = <String>[];
    await t.pumpWidget(
      app(layout: DiffLayout.sideBySide, onCopy: copies.add),
      size: (49, 11),
    );
    expect(
      await drag(t, copies, (2, 0), (30, 3)),
      "b/a.dart\nvoid main() {\tvoid main() {\n  print('hello');\t  print('hi');\n"
      '  return;\t  ',
    );
  });
}
