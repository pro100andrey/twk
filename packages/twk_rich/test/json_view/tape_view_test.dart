// A JsonView on its tape: text as written (numbers, escapes), a document
// of 100000 entries reached by path, folds that keep the rows below by
// key, the keys in order for parsed text, and the paths a controller names
// built from the node.
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

List<String> shown(TwkTester t) => [
  for (final line in t.lines)
    if (line.isNotEmpty) line,
];

void main() {
  group('parsed text', () {
    testTwk('shows numbers and escapes as written, keys decoded', (t) async {
      await t.pumpWidget(
        const JsonView.parse(r'{"a\u0062": [1e3, 0.10, -0, "x\ny", "\u00e9"]}'),
        size: (40, 10),
      );
      expect(shown(t), [
        '▾ {',
        '├─▸ "ab": [ 5 items ]',
        '└── }',
      ]);
    });

    testTwk('expanded, the values are the text of the document', (t) async {
      final c = disposing(JsonController(expandedDepth: 3));
      await t.pumpWidget(
        JsonView.parse(
          r'{"a\u0062": [1e3, 0.10, -0, "x\ny", "\u00e9"]}',
          controller: c,
        ),
        size: (40, 10),
      );
      expect(shown(t), [
        '▾ {',
        '├─▾ "ab": [',
        '│ ├── 1e3,',
        '│ ├── 0.10,',
        '│ ├── -0,',
        r'│ ├── "x\ny",',
        '│ ├── "é"',
        '│ └── ]',
        '└── }',
      ]);
      expect(c.selectedValue, isA<Map<String, Object?>>());
      c.reveal(r'$.ab[3]');
      expect(c.selectedValue, 'x\ny');
    });

    testTwk('sortKeys orders the keys of the text', (t) async {
      await t.pumpWidget(
        const JsonView.parse('{"b": 1, "a": {"d": 1, "c": 2}}', sortKeys: true),
        size: (40, 6),
      );
      expect(shown(t), [
        '▾ {',
        '├─▸ "a": { 2 keys },',
        '├── "b": 1',
        '└── }',
      ]);
    });
  });

  group('a document of 100000 entries', () {
    final text = jsonEncode({
      'items': [for (var i = 0; i < 100000; i++) 'item $i'],
      'objects': [
        for (var i = 0; i < 100000; i++) {'n': i},
      ],
    });

    testTwk('reveal reaches the last entry, and the rows are the window '
        'round it', (t) async {
      final c = disposing(JsonController());
      await t.pumpWidget(JsonView.parse(text, controller: c), size: (40, 6));
      c.reveal(r'$.items[99999]');
      await t.pump();
      await t.pump();
      expect(c.selectedPath, r'$.items[99999]');
      expect(c.selectedValue, 'item 99999');
      expect(shown(t).any((l) => l.contains('"item 99999"')), isTrue);
      expect(c.expandedNodes, {r'$', r'$.items'});
    });

    testTwk('folding an object in the middle keeps the rows below it, '
        'the selection and the paths', (t) async {
      final c = disposing(JsonController());
      await t.pumpWidget(JsonView.parse(text, controller: c), size: (40, 8));
      c
        ..reveal(r'$.objects[50000]')
        ..toggle(r'$.objects[50000]');
      await t.pump();
      await t.pump();
      expect(shown(t).last, '│ ├─▾ {');
      expect(c.selectedPath, r'$.objects[50000]');
      expect(c.isExpanded(r'$.objects[50000]'), isTrue);
      c.toggle(r'$.objects[50000]');
      await t.pump();
      expect(c.isExpanded(r'$.objects[50000]'), isFalse);
      expect(c.selectedPath, r'$.objects[50000]');
      c.collapseAll();
      await t.pump();
      expect(shown(t), ['▸ { 2 keys }']);
      expect(c.selectedPath, r'$');
    });
  });
}
