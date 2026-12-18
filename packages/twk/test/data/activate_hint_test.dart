// Table, TreeView and TreeTable `activateHint`: Enter is told in a
// `KeyHintsBar` as the hint says, only while onActivated is given and a row
// is selected; Enter still calls onActivated once.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_test/twk_test.dart';

Iterable<String?> hints(TwkTester t) =>
    t.binding.focusManager.activeKeys.map((k) => k.hint);

final rows = <String>['a', 'b', 'c'];

void main() {
  group('Table', () {
    Widget table({bool activate = true, String? hint = 'open'}) => App(
      child: Table<String>(
        rows: rows,
        autofocus: true,
        columns: const [TableColumn(title: 'Name', cell: TableCell.new)],
        onActivated: activate ? log.add : null,
        activateHint: hint,
      ),
    );

    testTwk(
      'is told with a row selected and onActivated; Enter calls it once',
      (t) async {
        log.clear();
        await t.pumpWidget(table(), size: (20, 8));
        expect(hints(t), isNot(contains('open')));
        await t.press('down');
        await t.pumpUntilIdle();
        expect(hints(t), contains('open'));
        await t.press('enter');
        await t.pumpUntilIdle();
        expect(log, ['a']);
      },
    );

    testTwk('is not told without onActivated or without a hint', (t) async {
      await t.pumpWidget(table(activate: false), size: (20, 8));
      await t.press('down');
      await t.pumpUntilIdle();
      expect(hints(t), isNot(contains('open')));
      await t.pumpWidget(table(hint: null), size: (20, 8));
      await t.press('down');
      await t.pumpUntilIdle();
      expect(hints(t), isNot(contains('open')));
    });
  });

  group('TreeView', () {
    Widget tree({bool activate = true}) => App(
      child: TreeView<String>(
        roots: rows,
        children: (_) => const [],
        label: (context, entry) => Text(entry.node),
        autofocus: true,
        onActivated: activate ? log.add : null,
        activateHint: 'open',
      ),
    );

    testTwk('is told with a node selected and onActivated; Enter calls it '
        'once', (t) async {
      log.clear();
      await t.pumpWidget(tree(), size: (20, 8));
      expect(hints(t), isNot(contains('open')));
      await t.press('down');
      await t.pumpUntilIdle();
      expect(hints(t), contains('open'));
      await t.press('enter');
      await t.pumpUntilIdle();
      expect(log, ['a']);
    });

    testTwk('is not told without onActivated', (t) async {
      await t.pumpWidget(tree(activate: false), size: (20, 8));
      await t.press('down');
      await t.pumpUntilIdle();
      expect(hints(t), isNot(contains('open')));
    });
  });

  group('TreeTable', () {
    Widget tree({bool activate = true}) => App(
      child: TreeTable<String>(
        roots: rows,
        children: (_) => const [],
        nodeKey: (n) => n,
        columns: const [TableColumn(title: 'Name', cell: TableCell.new)],
        autofocus: true,
        onActivated: activate ? log.add : null,
        activateHint: 'open',
      ),
    );

    testTwk('is told with a row selected and onActivated; Enter calls it '
        'once', (t) async {
      log.clear();
      await t.pumpWidget(tree(), size: (20, 8));
      expect(hints(t), isNot(contains('open')));
      await t.press('down');
      await t.pumpUntilIdle();
      expect(hints(t), contains('open'));
      await t.press('enter');
      await t.pumpUntilIdle();
      expect(log, ['a']);
    });

    testTwk('is not told without onActivated', (t) async {
      await t.pumpWidget(tree(activate: false), size: (20, 8));
      await t.press('down');
      await t.pumpUntilIdle();
      expect(hints(t), isNot(contains('open')));
    });
  });
}

final log = <String>[];
