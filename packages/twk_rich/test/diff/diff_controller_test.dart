// A DiffView in a viewport: a long line wrapped or scrolled along in both
// layouts, the layout switched with the top row kept, and the way from hunk
// to hunk and file to file, by the controller and by the keys.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

/// 100 lines, `line 1` to `line 100`.
final String hundred = [for (var i = 1; i <= 100; i++) 'line $i\n'].join();

/// [hundred] with lines 10, 40 and 70 changed: three hunks of three lines,
/// and unchanged lines before the first, between them and after the last.
final threeHunks = Diff.between(
  hundred,
  hundred
      .replaceFirst('line 10\n', 'line ten\n')
      .replaceFirst('line 40\n', 'line forty\n')
      .replaceFirst('line 70\n', 'line seventy\n'),
  context: 1,
  path: 'a.txt',
);

Widget app(Widget view) => Theme.terminal(child: view);

void main() {
  group('a long line', () {
    const long = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final diff = Diff.between('a\n', '$long\n', path: 'a.txt');

    testTwk('wrapped, unified: its rows are broken, its gutter on the first', (
      t,
    ) async {
      await t.pumpWidget(
        app(DiffView(diff, wrap: TextWrap.grapheme)),
        size: (30, 6),
      );
      expect(t.lines.take(5), [
        'a.txt',
        '1   - a',
        '  1 + abcdefghijklmnopqrstuvwx',
        '      yz0123456789',
        '',
      ]);
    });

    testTwk('wrapped, side by side: the rows of the side with the longer '
        'line are the row, the other side blank', (t) async {
      await t.pumpWidget(
        app(
          DiffView(
            diff,
            layout: DiffLayout.sideBySide,
            wrap: TextWrap.grapheme,
          ),
        ),
        size: (30, 6),
      );
      // 15 columns of the old side, a separator, 14 of the new; the
      // separator goes down all the rows of the line
      expect(t.lines.take(5), [
        'a.txt',
        '1 - a          │1 + abcdefghij',
        '               │    klmnopqrst',
        '               │    uvwxyz0123',
        '               │    456789',
      ]);
    });

    testTwk('cut off and scrolled along, unified: the gutter stays', (t) async {
      final controller = DiffController();
      addTearDown(controller.dispose);
      await t.pumpWidget(
        app(DiffView(diff, controller: controller)),
        size: (30, 4),
      );
      expect(t.lines[2], '  1 + abcdefghijklmnopqrstuvwx');
      controller.scrollBy(columns: 6);
      await t.pump();
      expect(controller.scrollColumn, 6);
      expect(t.lines[2], '  1 + ghijklmnopqrstuvwxyz0123');
      // the line is cut off before its gutter, the file's name stays
      expect(t.lines[1], '1   -');
      expect(t.lines[0], 'a.txt');
    });

    testTwk('cut off and scrolled along, side by side: both sides go '
        'together', (t) async {
      final controller = DiffController();
      addTearDown(controller.dispose);
      final other = Diff.between(
        '0123456789abcdefghijklmnop\n',
        'ABCDEFGHIJKLMNOPQRSTUVWXYZ\n',
      );
      await t.pumpWidget(
        app(
          DiffView(
            other,
            layout: DiffLayout.sideBySide,
            controller: controller,
          ),
        ),
        size: (30, 3),
      );
      expect(t.lines.first, '1 - 0123456789a│1 + ABCDEFGHIJ');
      controller.scrollBy(columns: 5);
      await t.pump();
      expect(t.lines.first, '1 - 56789abcdef│1 + FGHIJKLMNO');
    });

    testTwk('a drag over a wrapped line copies it as one line', (t) async {
      final copies = <String>[];
      await t.pumpWidget(
        app(
          SelectionArea(
            onCopy: copies.add,
            child: DiffView(diff, wrap: TextWrap.grapheme),
          ),
        ),
        size: (30, 6),
      );
      await t.mouse(MouseKind.down, 6, 2);
      await t.mouse(MouseKind.drag, 18, 3);
      await t.mouse(MouseKind.up, 18, 3);
      await t.pump();
      expect(copies.single, long);
    });
  });

  group('hunks and files', () {
    testTwk('the controller goes from hunk to hunk, the lines left out '
        'before it at the top', (t) async {
      final c = DiffController();
      addTearDown(c.dispose);
      await t.pumpWidget(
        app(DiffView(threeHunks, controller: c)),
        size: (40, 6),
      );
      expect(c.hunkCount, 3);
      expect(c.fileCount, 1);
      expect(t.lines.first, 'a.txt');
      expect(c.previousHunk(), isFalse);
      expect(c.nextHunk(), isTrue);
      await t.pump();
      expect(t.lines.first, '      ⋯ 8 unchanged lines');
      expect(t.lines[1], contains(' 9  9   line 9'));
      expect(c.nextHunk(), isTrue);
      await t.pump();
      expect(t.lines.first, '      ⋯ 27 unchanged lines');
      expect(t.lines[1], contains('39 39   line 39'));
      expect(c.nextHunk(), isTrue);
      await t.pump();
      expect(t.lines[1], contains('69 69   line 69'));
      expect(c.nextHunk(), isFalse);
      // from inside a hunk, the previous is its own start
      expect(c.previousHunk(), isTrue);
      await t.pump();
      expect(t.lines[1], contains('39 39   line 39'));
      c.scrollBy(rows: 2);
      await t.pump();
      expect(t.lines.first, contains('40    - line 40'));
      expect(c.previousHunk(), isTrue);
      await t.pump();
      expect(t.lines[1], contains('39 39   line 39'));
      expect(c.previousHunk(), isTrue);
      await t.pump();
      expect(t.lines[1], contains(' 9  9   line 9'));
      expect(c.previousHunk(), isFalse);
    });

    testTwk('a hunk the view cannot put at its top is still reached, and '
        'the next step goes on from it', (t) async {
      final c = DiffController();
      addTearDown(c.dispose);
      // the last hunk is nearer the end than the window is high
      final text = [for (var i = 1; i <= 40; i++) 'line $i\n'].join();
      final diff = Diff.between(
        text,
        text
            .replaceFirst('line 5\n', 'line five\n')
            .replaceFirst('line 38\n', 'line thirty-eight\n'),
        context: 1,
      );
      await t.pumpWidget(app(DiffView(diff, controller: c)), size: (40, 8));
      expect(c.hunkCount, 2);
      expect(t.lines.first, '      ⋯ 3 unchanged lines');
      // the second hunk is near the end: the view stops there, with the
      // hunk in it but not at its top
      expect(c.nextHunk(), isTrue);
      await t.pump();
      expect(t.lines.join('\n'), contains('line thirty-eight'));
      expect(t.lines.first, isNot(contains('unchanged lines')));
      expect(c.nextHunk(), isFalse);
      expect(c.previousHunk(), isTrue);
      await t.pump();
      expect(t.lines.first, '      ⋯ 3 unchanged lines');
    });

    testTwk('the controller goes from file to file, its name at the top', (
      t,
    ) async {
      final c = DiffController();
      addTearDown(c.dispose);
      final first = Diff.between('a\nb\n', 'a\nc\n', path: 'one.txt');
      final second = Diff.between('x\ny\nz\n', 'x\nw\nz\n', path: 'two.txt');
      final third = Diff.between('1\n', '2\n', path: 'three.txt');
      await t.pumpWidget(
        app(
          DiffView(
            Diff([...first.files, ...second.files, ...third.files]),
            controller: c,
          ),
        ),
        size: (30, 4),
      );
      expect(c.fileCount, 3);
      expect(t.lines.first, 'one.txt');
      expect(c.nextFile(), isTrue);
      await t.pump();
      expect(t.lines.first, 'two.txt');
      expect(c.nextFile(), isTrue);
      await t.pump();
      expect(t.lines.join('\n'), contains('three.txt'));
      expect(c.nextFile(), isFalse);
      expect(c.previousFile(), isTrue);
      await t.pump();
      expect(t.lines.first, 'two.txt');
      expect(c.previousFile(), isTrue);
      await t.pump();
      expect(t.lines.first, 'one.txt');
      expect(c.previousFile(), isFalse);
    });

    testTwk('the keys ] [ } { go from hunk to hunk and file to file, with '
        'hints', (t) async {
      await t.pumpWidget(
        app(DiffView(threeHunks, autofocus: true)),
        size: (40, 6),
      );
      await t.press(']');
      await t.pump();
      expect(t.lines.first, '      ⋯ 8 unchanged lines');
      await t.press(']');
      await t.pump();
      expect(t.lines[1], contains('39 39   line 39'));
      await t.press('[');
      await t.pump();
      expect(t.lines[1], contains(' 9  9   line 9'));
      expect(t.takeErrors(), isEmpty);
    });

    testTwk('a diff with one file has no keys for the files in its hints', (
      t,
    ) async {
      await t.pumpWidget(
        app(
          Column(
            children: [
              Expanded(child: DiffView(threeHunks, autofocus: true)),
              const KeyHintsBar(),
            ],
          ),
        ),
        size: (110, 6),
      );
      expect(t.lines.last, contains('next hunk'));
      expect(t.lines.last, isNot(contains('next file')));
    });
  });

  group('the layout', () {
    testTwk('is switched by the controller, the row at the top kept', (
      t,
    ) async {
      final c = DiffController();
      addTearDown(c.dispose);
      final diff = Diff.between(
        hundred,
        hundred
            .replaceFirst('line 10\n', 'line ten\n')
            .replaceFirst('line 50\n', 'line fifty\n'),
        context: 2,
      );
      await t.pumpWidget(app(DiffView(diff, controller: c)), size: (40, 5));
      expect(c.layout, DiffLayout.unified);
      // the added line is the sixth row: 'line 10' removed, 'line ten' added
      c.jumpToItem(4);
      await t.pump();
      expect(t.lines.first, '   10 + line ten');
      c.layout = DiffLayout.sideBySide;
      await t.pump();
      expect(c.layout, DiffLayout.sideBySide);
      expect(t.lines.first, contains('line 10'));
      expect(t.lines.first, contains('line ten'));
      expect(t.lines.first, contains('│'));
      c.layout = DiffLayout.unified;
      await t.pump();
      expect(c.layout, DiffLayout.unified);
      expect(t.lines.first, contains('line 10'));
      expect(t.lines.first, isNot(contains('│')));
    });

    testTwk('is the one the controller was given before the view, until '
        'the view is given another', (t) async {
      final c = DiffController(layout: DiffLayout.sideBySide);
      addTearDown(c.dispose);
      Widget view(DiffLayout layout) => app(
        DiffView(Diff.between('a\n', 'b\n'), controller: c, layout: layout),
      );
      await t.pumpWidget(view(DiffLayout.unified), size: (30, 3));
      expect(c.layout, DiffLayout.sideBySide);
      expect(t.lines.first, contains('│'));
      c.layout = DiffLayout.unified;
      await t.pump();
      expect(t.lines.first, isNot(contains('│')));
      await t.pumpWidget(view(DiffLayout.sideBySide), size: (30, 3));
      expect(c.layout, DiffLayout.sideBySide);
      expect(t.lines.first, contains('│'));
    });
  });

  group('gaps', () {
    testTwk('are expandable in a diff found between texts, not in a parsed '
        'one', (t) async {
      final c = DiffController();
      addTearDown(c.dispose);
      await t.pumpWidget(
        app(DiffView(threeHunks, controller: c)),
        size: (40, 4),
      );
      expect(c.canExpandGap, isTrue);
      await t.pumpWidget(
        app(
          DiffView(
            Diff.parse('--- a/a.txt\n+++ b/a.txt\n@@ -5,1 +5,1 @@\n-a\n+b\n'),
            controller: c,
          ),
        ),
        size: (40, 4),
      );
      expect(c.canExpandGap, isFalse);
    });

    testTwk('expand into lines of context, the top row staying put', (
      t,
    ) async {
      final c = DiffController();
      addTearDown(c.dispose);
      final diff = Diff.between(
        hundred,
        hundred.replaceFirst('line 10\n', 'line ten\n'),
        context: 1,
        path: 'a.txt',
      );
      await t.pumpWidget(app(DiffView(diff, controller: c)), size: (40, 6));
      expect(t.lines[0], 'a.txt');
      expect(t.lines[1], contains('8 unchanged lines'));
      expect(c.expandGap(0), isFalse, reason: 'the row of the name');
      expect(c.expandGap(1), isTrue);
      await t.pump();
      expect(t.lines[0], 'a.txt');
      expect(t.lines[1], endsWith('line 1'));
      expect(t.lines[2], endsWith('line 2'));
      expect(c.expandGap(1), isFalse, reason: 'it is lines now');
      // the lines after the last hunk are a row of their own: the name,
      // lines 1 to 11 (12 rows with the change) and then it
      expect(c.expandGap(13), isTrue);
      await t.pump();
      c.jumpToItem(101);
      await t.pump();
      expect(t.lines.last, endsWith('line 100'));
    });

    testTwk('are not expanded in a parsed diff', (t) async {
      final c = DiffController();
      addTearDown(c.dispose);
      await t.pumpWidget(
        app(
          DiffView(
            Diff.parse('--- a/a.txt\n+++ b/a.txt\n@@ -5,1 +5,1 @@\n-a\n+b\n'),
            controller: c,
          ),
        ),
        size: (40, 4),
      );
      expect(c.expandGap(1), isFalse);
    });
  });
}
