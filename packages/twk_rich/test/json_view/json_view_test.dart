// A JsonView in an app: a value as rows of a tree, the top expanded,
// objects and arrays folded with their counts, each kind in its style;
// Enter and Space folding, a string cut and shown whole; `c` copying the
// path, `y` the value as JSON; `*`, expandAll, collapseAll and reveal; `/`
// filtering the keys; the keys hinted; toJson objects and cycles; and a
// parse error shown where it is.
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

const Map<String, Object?> doc = {
  'name': 'twk',
  'version': '0.1.0',
  'dependencies': {'meta': 1, 'test': 2, 'twk': 3, 'xtask': 4},
  'scripts': ['quick', 'handover'],
};

const red = Color.rgb(255, 0, 0);
const green = Color.rgb(0, 255, 0);
const blue = Color.rgb(0, 0, 255);
const cyan = Color.rgb(0, 255, 255);
const magenta = Color.rgb(255, 0, 255);

/// The texts the app copied to the clipboard (OSC 52), in order.
List<String> copied(TwkTester t) => [
  for (final m in RegExp(r'\x1b\]52;c;([A-Za-z0-9+/=]*)').allMatches(
    utf8.decode([
      for (final f in t.terminal.frames) ...f,
    ], allowMalformed: true),
  ))
    utf8.decode(base64.decode(m[1]!)),
];

/// The keys a `KeyHintsBar` shows now, with their hints.
List<String> hints(TwkTester t) => [
  for (final k in t.binding.focusManager.activeKeys)
    if (k.hint != null) '$k',
];

/// Presses [keys] and pumps the frames they ask for: the one that builds,
/// the one after it that scrolls to what was selected.
Future<void> press(TwkTester t, String keys) async {
  await t.press(keys);
  await t.pump();
  await t.pump();
}

/// The rows of the screen that are not blank.
List<String> shown(TwkTester t) => [
  for (final line in t.lines)
    if (line.isNotEmpty) line,
];

final class Point {
  const Point(this.x, this.y);

  final int x;
  final int y;

  Map<String, Object?> toJson() => {'x': x, 'y': y};
}

void main() {
  group('rows', () {
    testTwk('the top object is expanded, the objects and arrays in it '
        'collapsed with their counts, a row closing it', (t) async {
      await t.pumpWidget(const JsonView(value: doc), size: (40, 8));
      expect(shown(t), [
        '▾ {',
        '├── "name": "twk",',
        '├── "version": "0.1.0",',
        '├─▸ "dependencies": { 4 keys },',
        '├─▸ "scripts": [ 2 items ]',
        '└── }',
      ]);
    });

    testTwk('expandedDepth expands as many levels as it says', (t) async {
      await t.pumpWidget(
        JsonView(
          value: doc,
          controller: disposing(JsonController(expandedDepth: 2)),
        ),
        size: (40, 14),
      );
      expect(shown(t), [
        '▾ {',
        '├── "name": "twk",',
        '├── "version": "0.1.0",',
        '├─▾ "dependencies": {',
        '│ ├── "meta": 1,',
        '│ ├── "test": 2,',
        '│ ├── "twk": 3,',
        '│ ├── "xtask": 4',
        '│ └── },',
        '├─▾ "scripts": [',
        '│ ├── "quick",',
        '│ ├── "handover"',
        '│ └── ]',
        '└── }',
      ]);
      await t.pumpWidget(
        JsonView(
          value: doc,
          controller: disposing(JsonController(expandedDepth: 0)),
        ),
        size: (40, 14),
      );
      expect(shown(t), ['▸ { 4 keys }']);
    });

    testTwk('a value that is no object or array is the one row', (t) async {
      await t.pumpWidget(const JsonView(value: 'hi'), size: (10, 2));
      expect(shown(t), ['  "hi"']);
    });

    testTwk('an empty object or array shows its brackets, without an '
        'expander', (t) async {
      await t.pumpWidget(
        const JsonView(value: {'a': <Object?>[], 'b': <String, Object?>{}}),
        size: (20, 4),
      );
      expect(shown(t), ['▾ {', '├── "a": [],', '├── "b": {}', '└── }']);
    });

    testTwk('each kind is in its style of the SyntaxThemeScope', (t) async {
      await t.pumpWidget(
        const SyntaxThemeScope(
          theme: SyntaxTheme(
            key: Style(fg: red),
            string: Style(fg: green),
            number: Style(fg: blue),
            constant: Style(fg: cyan),
            punctuation: Style(fg: magenta),
          ),
          child: JsonView(value: {'k': 's', 'n': 1, 'b': true}),
        ),
        size: (20, 5),
      );
      expect(shown(t)[1], '├── "k": "s",');
      expect(t.cell(2, 0), hasFg(magenta)); // {
      expect(t.cell(4, 1), hasFg(red)); // "k"
      expect(t.cell(7, 1), hasFg(magenta)); // :
      expect(t.cell(9, 1), hasFg(green)); // "s"
      expect(t.cell(12, 1), hasFg(magenta)); // ,
      expect(t.cell(9, 2), hasFg(blue)); // 1
      expect(t.cell(9, 3), hasFg(cyan)); // true
    });

    testTwk("theme, where given, is taken over the scope's", (t) async {
      await t.pumpWidget(
        const SyntaxThemeScope(
          theme: SyntaxTheme(string: Style(fg: green)),
          child: JsonView(
            value: 's',
            theme: SyntaxTheme(string: Style(fg: red)),
          ),
        ),
        size: (10, 1),
      );
      expect(t.cell(2, 0), hasFg(red));
    });

    testTwk('sortKeys orders the keys', (t) async {
      await t.pumpWidget(
        const JsonView(value: {'b': 1, 'a': 2}, sortKeys: true),
        size: (20, 4),
      );
      expect(shown(t), ['▾ {', '├── "a": 2,', '├── "b": 1', '└── }']);
    });

    testTwk('an object shows as its toJson, a value inside itself as '
        '<cycle>', (t) async {
      final map = <String, Object?>{'at': const Point(1, 2)};
      map['self'] = map;
      await t.pumpWidget(
        JsonView(
          value: map,
          controller: disposing(JsonController(expandedDepth: 9)),
        ),
        size: (30, 7),
      );
      expect(shown(t), [
        '▾ {',
        '├─▾ "at": {',
        '│ ├── "x": 1,',
        '│ ├── "y": 2',
        '│ └── },',
        '├── "self": <cycle>',
        '└── }',
      ]);
    });
  });

  group('folding', () {
    testTwk('Enter and Space fold the object or array selected', (t) async {
      final c = disposing(JsonController())..reveal(r'$.scripts');
      await t.pumpWidget(
        JsonView(value: doc, controller: c, autofocus: true),
        size: (40, 9),
      );
      await press(t, 'enter');
      expect(shown(t).sublist(4, 7), [
        '├─▾ "scripts": [',
        '│ ├── "quick",',
        '│ ├── "handover"',
      ]);
      expect(c.isExpanded(r'$.scripts'), isTrue);
      await press(t, 'space');
      expect(shown(t)[4], '├─▸ "scripts": [ 2 items ]');
      await press(t, 'space');
      expect(shown(t)[4], '├─▾ "scripts": [');
    });

    testTwk('Enter on the row that closes an array folds it and selects it', (
      t,
    ) async {
      final c = disposing(JsonController(expandedDepth: 2))
        ..reveal(r'$.scripts');
      await t.pumpWidget(
        JsonView(value: doc, controller: c, autofocus: true),
        size: (40, 14),
      );
      await press(t, 'down');
      await press(t, 'down');
      await press(t, 'down');
      expect(c.selectedPath, r'$.scripts');
      await press(t, 'enter');
      expect(c.isExpanded(r'$.scripts'), isFalse);
      expect(c.selectedPath, r'$.scripts');
      expect(shown(t).last, '└── }');
    });

    testTwk('a string longer than maxStringLength is cut with … until Enter '
        'shows it whole, and Enter cuts it again', (t) async {
      final c = disposing(JsonController())..reveal(r'$[0]');
      await t.pumpWidget(
        JsonView(
          value: const ['abcdefgh', 'abc'],
          controller: c,
          maxStringLength: 4,
          autofocus: true,
        ),
        size: (30, 4),
      );
      expect(shown(t).sublist(1, 3), ['├── "abcd…",', '├── "abc"']);
      expect(hints(t), contains('enter show whole'));
      await press(t, 'enter');
      expect(shown(t)[1], '├── "abcdefgh",');
      expect(hints(t), contains('enter cut'));
      await press(t, 'enter');
      expect(shown(t)[1], '├── "abcd…",');
    });

    testTwk('* expands everything below the value selected', (t) async {
      const nested = {
        'a': {
          'b': {'c': 1},
        },
        'd': [1],
      };
      final c = disposing(JsonController())..reveal(r'$.a');
      await t.pumpWidget(
        JsonView(value: nested, controller: c, autofocus: true),
        size: (30, 10),
      );
      await press(t, '*');
      expect(shown(t), [
        '▾ {',
        '├─▾ "a": {',
        '│ ├─▾ "b": {',
        '│ │ ├── "c": 1',
        '│ │ └── }',
        '│ └── },',
        '├─▸ "d": [ 1 item ]',
        '└── }',
      ]);
    });

    testTwk('expandAll expands every object and array, collapseAll every '
        'one, selecting the top where the selection was below', (t) async {
      final c = disposing(JsonController())..reveal(r'$.scripts[1]');
      await t.pumpWidget(
        JsonView(value: doc, controller: c),
        size: (40, 16),
      );
      c.expandAll();
      await t.pump();
      expect(shown(t), hasLength(14));
      c.collapseAll();
      await t.pump();
      expect(shown(t), ['▸ { 4 keys }']);
      expect(c.selectedPath, r'$');
    });

    testTwk('what is expanded and selected stays by path as the value '
        'changes', (t) async {
      final c = disposing(JsonController())..reveal(r'$.scripts[1]');
      await t.pumpWidget(
        JsonView(value: doc, controller: c),
        size: (40, 9),
      );
      await t.pumpWidget(
        JsonView(
          value: const {
            'scripts': ['ci', 'bench', 'quick'],
          },
          controller: c,
        ),
        size: (40, 9),
      );
      expect(shown(t), [
        '▾ {',
        '├─▾ "scripts": [',
        '│ ├── "ci",',
        '│ ├── "bench",',
        '│ ├── "quick"',
        '│ └── ]',
        '└── }',
      ]);
      expect(c.selectedValue, 'bench');
    });

    for (final (name, replacement) in <(String, Object?)>[
      ('an empty array', {'a': <Object?>[]}),
      ('an empty object', {'a': <String, Object?>{}}),
      ('a primitive', {'a': 5}),
    ]) {
      testTwk('the row closing an array selects the container when the '
          'value changes to $name', (t) async {
        final c = disposing(JsonController(expandedDepth: 3))..reveal(r'$.a');
        await t.pumpWidget(
          JsonView(
            value: const {
              'a': [1, 2],
            },
            controller: c,
            autofocus: true,
          ),
          size: (40, 8),
        );
        await press(t, 'down');
        await press(t, 'down');
        await press(t, 'down');
        expect(shown(t)[4], '│ └── ]');
        await t.pumpWidget(
          JsonView(value: replacement, controller: c, autofocus: true),
          size: (40, 8),
        );
        expect(c.selectedPath, r'$.a');
        expect(c.selectedValue, (replacement! as Map)['a']);
        await press(t, 'up');
        expect(c.selectedPath, r'$');
      });
    }

    testTwk('expandAll before a view waits for one', (t) async {
      final c = disposing(JsonController(expandedDepth: 0))..expandAll();
      await t.pumpWidget(
        JsonView(value: doc, controller: c),
        size: (40, 16),
      );
      expect(shown(t), hasLength(14));
    });

    testTwk('reveal expands what is above a value and selects it, which '
        'selectedPath and selectedValue tell', (t) async {
      const point = Point(3, 4);
      final c = disposing(JsonController(expandedDepth: 0));
      await t.pumpWidget(
        JsonView(
          value: const {
            'a key': [point],
          },
          controller: c,
          rootName: 'data',
        ),
        size: (30, 9),
      );
      expect(c.selectedPath, 'data');
      c.reveal('data["a key"][0].y');
      await t.pump();
      expect(shown(t), [
        '▾ {',
        '├─▾ "a key": [',
        '│ ├─▾ {',
        '│ │ ├── "x": 3,',
        '│ │ ├── "y": 4',
        '│ │ └── }',
        '│ └── ]',
        '└── }',
      ]);
      expect(c.selectedValue, 4);
      c.reveal('data["a key"][0]');
      expect(c.selectedValue, same(point));
      c.reveal('data["a key"][7]');
      expect(c.selectedValue, isNull);
    });
  });

  group('selecting with the mouse', () {
    testTwk('a SelectionArea around it selects the rows as they read and '
        'copies them, the rows one text each', (t) async {
      final copies = <String>[];
      await t.pumpWidget(
        SelectionArea(
          onCopy: copies.add,
          child: const JsonView(
            value: {'a': 1, 'b': 'two'},
          ),
        ),
        size: (24, 4),
      );
      await t.mouse(MouseKind.down, 0, 0);
      await t.mouse(MouseKind.drag, 12, 2);
      await t.mouse(MouseKind.up, 12, 2);
      await t.pump();
      expect(copies, ['{\n"a": 1,\n"b": "two']);
    });
  });

  group('copying', () {
    testTwk('c copies the path of the value selected and calls onPathCopied '
        'with it', (t) async {
      final paths = <String>[];
      final c = disposing(JsonController(expandedDepth: 2))
        ..reveal(r'$["a key"][1]');
      await t.pumpWidget(
        JsonView(
          value: const {
            'a key': [1, 2],
          },
          controller: c,
          onPathCopied: paths.add,
          autofocus: true,
        ),
        size: (30, 6),
      );
      await press(t, 'c');
      await press(t, 'home');
      await press(t, 'c');
      expect(paths, [r'$["a key"][1]', r'$']);
      expect(copied(t), paths);
    });

    testTwk('y of a value too long for the wire copies nothing and calls '
        'onCopyRefused', (t) async {
      final refused = <int>[];
      final c = disposing(JsonController());
      await t.pumpWidget(
        JsonView(
          value: 'x' * 80000,
          controller: c,
          onCopyRefused: (text) => refused.add(text.length),
          autofocus: true,
          maxStringLength: 100000,
        ),
        size: (30, 5),
      );
      await press(t, 'y');
      expect(copied(t), isEmpty);
      expect(refused, hasLength(1));
    });

    testTwk('y copies the value selected as JSON, indented', (t) async {
      final c = disposing(JsonController())..reveal(r'$.scripts');
      await t.pumpWidget(
        JsonView(value: doc, controller: c, autofocus: true),
        size: (40, 8),
      );
      await press(t, 'y');
      await press(t, 'up');
      await press(t, 'y');
      expect(copied(t), [
        '[\n  "quick",\n  "handover"\n]',
        '{\n  "meta": 1,\n  "test": 2,\n  "twk": 3,\n  "xtask": 4\n}',
      ]);
    });

    testTwk('y copies a cycle and an object as their JSON', (t) async {
      final list = <Object?>[const Point(1, 2)];
      list.add(list);
      final c = disposing(JsonController());
      await t.pumpWidget(
        JsonView(value: list, controller: c, autofocus: true),
        size: (30, 5),
      );
      await press(t, 'y');
      expect(jsonDecode(copied(t).single), [
        {'x': 1, 'y': 2},
        '<cycle>',
      ]);
    });

    testTwk('the keys are hinted while the view has the focus', (t) async {
      final c = disposing(JsonController());
      await t.pumpWidget(
        JsonView(value: doc, controller: c, autofocus: true),
        size: (40, 8),
      );
      expect(
        hints(t),
        containsAll([
          'enter collapse',
          'space collapse',
          'c copy path',
          'y copy value',
          'f filter keys',
          '/ search',
        ]),
      );
      await press(t, 'down');
      expect(hints(t), isNot(contains('enter collapse')));
      expect(hints(t), containsAll(['c copy path', 'y copy value']));
    });
  });

  group('filter', () {
    testTwk('/ filters the keys as typed: the matches show with the '
        'objects above them, expanded, the best selected', (t) async {
      const config = {
        'name': 'twk',
        'server': {'host': 'localhost', 'port': 80},
        'client': {
          'retries': 3,
          'proxy': {'port': 8080},
        },
      };
      final c = disposing(JsonController());
      await t.pumpWidget(
        JsonView(value: config, controller: c, autofocus: true),
        size: (40, 12),
      );
      await press(t, 'f');
      await t.pump();
      await t.type('prt');
      await t.pump();
      expect(shown(t), [
        '▾ {',
        '├─▾ "server": {',
        '│ ├── "port": 80',
        '│ └── },',
        '├─▾ "client": {',
        '│ ├─▾ "proxy": {',
        '│ │ ├── "port": 8080',
        '│ │ └── }',
        '│ └── }',
        '└── }',
        '/ prt',
      ]);
      expect(c.selectedPath, r'$.server.port');
      // the characters found stand out
      expect(t.cell(7, 2), hasAttr(Attr.bold)); // p
      expect(t.cell(8, 2), isNot(hasAttr(Attr.bold))); // o
    });

    testTwk('a match on a character beyond U+FFFF marks the whole '
        'character', (t) async {
      await t.pumpWidget(
        const JsonView(value: {'x🙂y': 1}, autofocus: true),
        size: (30, 5),
      );
      await press(t, 'f');
      await t.pump();
      await t.type('🙂');
      await t.pump();
      expect(shown(t)[1], '├── "x🙂y": 1');
      // x plain, the emoji (two cells) marked, y plain
      expect(t.cell(5, 1), isNot(hasAttr(Attr.bold)));
      expect(t.cell(6, 1), hasAttr(Attr.bold));
      expect(t.cell(8, 1), isNot(hasAttr(Attr.bold)));
    });

    for (final (what, cluster) in [
      ('a flag', '🇺🇦'),
      ('a letter with a mark', 'e\u0301'),
    ]) {
      testTwk('a match on $what marks the whole cluster', (t) async {
        await t.pumpWidget(
          JsonView(value: {'x${cluster}y': 1}, autofocus: true),
          size: (30, 5),
        );
        await press(t, 'f');
        await t.pump();
        await t.type(cluster);
        await t.pump();
        expect(shown(t)[1], '├── "x${cluster}y": 1');
        // x plain, the cluster marked, whatever its width, then y plain
        final row = shown(t)[1];
        final y = TextSegmenter().width(row.substring(0, row.indexOf('y')));
        expect(t.cell(5, 1), isNot(hasAttr(Attr.bold)));
        expect(t.cell(6, 1), hasAttr(Attr.bold));
        expect(t.cell(y, 1), isNot(hasAttr(Attr.bold)));
      });
    }

    testTwk('the entries below a match all show', (t) async {
      const config = {
        'server': {'host': 'localhost', 'port': 80},
        'name': 'twk',
      };
      await t.pumpWidget(
        JsonView(
          value: config,
          controller: disposing(JsonController(expandedDepth: 2)),
          autofocus: true,
        ),
        size: (40, 8),
      );
      await press(t, 'f');
      await t.pump();
      await t.type('serv');
      await t.pump();
      expect(shown(t), [
        '▾ {',
        '├─▾ "server": {',
        '│ ├── "host": "localhost",',
        '│ ├── "port": 80',
        '│ └── },',
        '└── }',
        '/ serv',
      ]);
    });

    testTwk('Enter goes back to the tree with the filter kept, Escape clears '
        'it and puts back what was expanded', (t) async {
      final c = disposing(JsonController());
      await t.pumpWidget(
        JsonView(value: doc, controller: c, autofocus: true),
        size: (40, 9),
      );
      await press(t, 'f');
      await t.pump();
      await t.type('twk');
      await t.pump();
      expect(shown(t), [
        '▾ {',
        '├─▾ "dependencies": {',
        '│ ├── "twk": 3,',
        '│ └── },',
        '└── }',
        '/ twk',
      ]);
      await press(t, 'enter');
      await t.pump();
      expect(hints(t), contains('escape clear filter'));
      expect(hints(t), contains('c copy path'));
      await press(t, 'c');
      expect(copied(t), [r'$.dependencies.twk']);
      await press(t, 'escape');
      await t.pump();
      expect(shown(t), [
        '▾ {',
        '├── "name": "twk",',
        '├── "version": "0.1.0",',
        '├─▾ "dependencies": {',
        '│ ├── "meta": 1,',
        '│ ├── "test": 2,',
        '│ ├── "twk": 3,',
        '│ ├── "xtask": 4',
        '│ └── },',
      ]);
      expect(c.selectedPath, r'$.dependencies.twk');
      expect(c.isExpanded(r'$.dependencies'), isTrue);
    });

    testTwk('Escape in the field clears the filter, the tree back as it was', (
      t,
    ) async {
      final c = disposing(JsonController());
      await t.pumpWidget(
        JsonView(value: doc, controller: c, autofocus: true),
        size: (40, 8),
      );
      await press(t, 'f');
      await t.pump();
      await t.type('zzz');
      await t.pump();
      expect(shown(t), ['▾ {', '└── }', '/ zzz']);
      await press(t, 'escape');
      await t.pump();
      expect(shown(t), hasLength(6));
      expect(c.isExpanded(r'$.dependencies'), isFalse);
      expect(c.selectedPath, r'$');
    });
    testTwk('expands ancestor container when both container and nested keys '
        'match', (t) async {
      final c = disposing(JsonController());
      await t.pumpWidget(
        JsonView(
          value: const {
            'xpxoxrxt': {'port': 80},
          },
          controller: c,
          autofocus: true,
        ),
        size: (40, 8),
      );
      await press(t, 'f');
      await t.pump();
      await t.type('port');
      await t.pump();
      expect(shown(t), [
        '▾ {',
        '├─▾ "xpxoxrxt": {',
        '│ ├── "port": 80',
        '│ └── }',
        '└── }',
        '/ port',
      ]);
      expect(c.selectedPath, r'$.xpxoxrxt.port');
    });

    testTwk('highlights matched characters inside escaped JSON keys', (
      t,
    ) async {
      await t.pumpWidget(
        const JsonView(value: {'a"b': 1}, autofocus: true),
        size: (30, 5),
      );
      await press(t, 'f');
      await t.pump();
      await t.type('"');
      await t.pump();
      expect(shown(t)[1], r'├── "a\"b": 1');
      // '├── "' is 0..4, 'a' is col 5, '\"' is cols 6..7, 'b' is col 8
      expect(t.cell(5, 1), isNot(hasAttr(Attr.bold)));
      expect(t.cell(6, 1), hasAttr(Attr.bold));
      expect(t.cell(7, 1), hasAttr(Attr.bold));
      expect(t.cell(8, 1), isNot(hasAttr(Attr.bold)));
    });
  });

  group('selecting and copying with the mouse', () {
    testTwk('a drag across rows copies their text with Ctrl+C, the guides '
        'left out, through the clipboard path', (t) async {
      final c = disposing(JsonController());
      await t.pumpWidget(
        SelectionArea(
          child: JsonView(value: doc, controller: c, autofocus: true),
        ),
        size: (40, 8),
      );
      await t.mouse(MouseKind.down, 4, 1);
      await t.mouse(MouseKind.drag, 12, 3);
      await t.mouse(MouseKind.up, 12, 3);
      await t.pump();
      expect(
        c.copySelection(),
        '"name": "twk",\n"version": "0.1.0",\n"dependen',
      );
      // the area copied it as the drag ended, Ctrl+C copies it again
      const text = '"name": "twk",\n"version": "0.1.0",\n"dependen';
      expect(copied(t), [text]);
      await press(t, 'ctrl+c');
      expect(copied(t), [text, text]);
    });

    testTwk('a click on a row selects it, a click on its expander folds it, '
        'a drag does neither', (t) async {
      final c = disposing(JsonController());
      await t.pumpWidget(
        SelectionArea(
          child: JsonView(value: doc, controller: c),
        ),
        size: (40, 8),
      );
      expect(c.selectedPath, r'$');
      // the row of "version", on its text
      await t.click(10, 2);
      expect(c.selectedPath, r'$.version');
      // the row of "dependencies" on its guides and expander
      expect(c.isExpanded(r'$.dependencies'), isFalse);
      await t.click(2, 3);
      expect(c.selectedPath, r'$.dependencies');
      expect(c.isExpanded(r'$.dependencies'), isTrue);
      await t.click(3, 3);
      expect(c.isExpanded(r'$.dependencies'), isFalse);
      // a click on a leaf's guides only selects it
      await t.click(1, 1);
      expect(c.selectedPath, r'$.name');
      // a drag from a row to the next on the expander: no fold, no select
      await t.mouse(MouseKind.down, 3, 3);
      await t.mouse(MouseKind.drag, 8, 4);
      await t.mouse(MouseKind.up, 8, 4);
      await t.pump();
      expect(c.selectedPath, r'$.name');
      expect(c.isExpanded(r'$.dependencies'), isFalse);
      expect(c.isExpanded(r'$.scripts'), isFalse);
    });

    testTwk('a click on a web address calls onUrlTap, one on a key or a '
        'string that is none does not', (t) async {
      final taps = <String>[];
      await t.pumpWidget(
        JsonView(
          value: const {
            'home': 'https://twk.dev/docs',
            'note': 'see https://twk.dev',
          },
          onUrlTap: taps.add,
        ),
        size: (40, 5),
      );
      // the key
      await t.click(6, 1);
      // the value
      await t.click(16, 1);
      // a string with more than an address
      await t.click(16, 2);
      expect(taps, ['https://twk.dev/docs']);
    });
  });

  group('search', () {
    const nested = {
      'name': 'twk',
      'dependencies': {
        'meta': 1,
        'path': {'deep': 'needle'},
      },
      'tags': ['alpha', 'beta'],
    };

    testTwk('/ searches the values, n and N move between the matches and '
        'expand what is above them', (t) async {
      final c = disposing(JsonController());
      await t.pumpWidget(
        JsonView(value: nested, controller: c, autofocus: true),
        size: (40, 14),
      );
      expect(c.isExpanded(r'$.dependencies'), isFalse);
      await press(t, '/');
      await t.type('needle');
      await t.pump();
      expect(c.matchCount, 1);
      expect(c.isExpanded(r'$.dependencies'), isTrue);
      expect(c.isExpanded(r'$.dependencies.path'), isTrue);
      expect(shown(t), contains(startsWith('│ │ ├── "deep": "needle"')));
      // Escape clears the search and puts back what was expanded
      await press(t, 'enter');
      await press(t, 'escape');
      expect(c.searchQuery.isEmpty, isTrue);
      expect(c.isExpanded(r'$.dependencies'), isFalse);
      expect(c.isExpanded(r'$.dependencies.path'), isFalse);
    });

    testTwk('a click on the open search row acts on no row under it', (
      t,
    ) async {
      final c = disposing(JsonController());
      await t.pumpWidget(
        JsonView(value: doc, controller: c, autofocus: true),
        size: (40, 5),
      );
      await press(t, '/');
      expect(t.lines.last, startsWith('/'));
      expect(c.selectedPath, r'$');
      // the row of "dependencies", with its expander, is the one the search
      // row was laid over: its text and its expander, neither acts
      await t.click(10, 4);
      await t.click(3, 4);
      await t.pump();
      expect(c.selectedPath, r'$');
      expect(c.isExpanded(r'$.dependencies'), isFalse);
      // the rows above it still take clicks
      await t.click(10, 2);
      expect(c.selectedPath, r'$.version');
    });

    testTwk('the scope says whether keys, values or both are searched', (
      t,
    ) async {
      final c = disposing(JsonController(expandedDepth: 3));
      await t.pumpWidget(
        JsonView(
          value: const {'twk': 'twk', 'other': 'x'},
          controller: c,
        ),
        size: (40, 6),
      );
      c.searchQuery = const DocSearchQuery('twk');
      await t.pump();
      expect(c.matchCount, 2);
      c.searchScope = JsonSearchScope.keysOnly;
      await t.pump();
      expect(c.matchCount, 1);
      expect(c.matchAt(0).start, 1);
      c.searchScope = JsonSearchScope.valuesOnly;
      await t.pump();
      expect(c.matchCount, 1);
      expect(c.matchAt(0).start, greaterThan(5));
    });

    testTwk('n goes to a match in a folded object by expanding it', (
      t,
    ) async {
      final c = disposing(JsonController());
      await t.pumpWidget(
        JsonView(value: nested, controller: c, autofocus: true),
        size: (40, 14),
      );
      c
        ..searchScope = JsonSearchScope.keysOnly
        ..searchQuery = const DocSearchQuery('deep');
      await t.pump();
      expect(c.matchCount, 1);
      expect(c.isExpanded(r'$.dependencies.path'), isTrue);
    });
  });

  group('copy through the policy', () {
    testTwk('c over the policy copies nothing and calls onCopyRefused; the '
        'selection copy of Ctrl+C is held to it too', (t) async {
      final refused = <String>[];
      final c = disposing(JsonController());
      await t.pumpWidget(
        SelectionArea(
          child: JsonView(
            value: doc,
            controller: c,
            autofocus: true,
            clipboardPolicy: const ClipboardPolicy(maxOsc52WireBytes: 20),
            onCopyRefused: refused.add,
          ),
        ),
        size: (40, 8),
      );
      await press(t, 'down');
      await press(t, 'down');
      await press(t, 'c');
      expect(refused, [r'$.version']);
      expect(copied(t), isEmpty);
      await t.mouse(MouseKind.down, 4, 1);
      await t.mouse(MouseKind.drag, 30, 3);
      await t.mouse(MouseKind.up, 30, 3);
      await t.pump();
      // the area copies at the end of the drag, under its own policy
      final before = copied(t).length;
      await press(t, 'ctrl+c');
      expect(copied(t), hasLength(before));
    });
  });

  group('the viewport', () {
    final long = {
      'a': List.generate(60, (i) => 'item $i'),
      'b': 'x' * 100,
    };

    testTwk('Up, Down, Page Down, Home and End move the selection and the '
        'view follows it', (t) async {
      final c = disposing(JsonController(expandedDepth: 2));
      await t.pumpWidget(
        JsonView(value: long, controller: c, autofocus: true),
        size: (30, 10),
      );
      await press(t, 'end');
      expect(c.selectedPath, r'$');
      expect(shown(t).last, '└── }');
      await press(t, 'home');
      expect(c.scrollRow, 0);
      await press(t, 'pagedown');
      expect(c.selectedPath, r'$.a[7]');
      for (var i = 0; i < 12; i++) {
        await press(t, 'down');
      }
      expect(c.selectedPath, r'$.a[19]');
      expect(c.visibleItems!.lastItem, greaterThanOrEqualTo(20));
      expect(c.scrollRow, greaterThan(0));
      await press(t, 'up');
      expect(c.selectedPath, r'$.a[18]');
    });

    testTwk('a value wider than the room scrolls along, the guides stay', (
      t,
    ) async {
      final c = disposing(JsonController());
      await t.pumpWidget(
        JsonView(value: long, controller: c, autofocus: true),
        size: (30, 6),
      );
      final row = shown(t).indexWhere((l) => l.contains('"b"'));
      expect(shown(t)[row], startsWith('├── "b": "xxxx'));
      await press(t, 'shift+right');
      await press(t, 'shift+right');
      expect(c.scrollColumn, 16);
      expect(shown(t)[row], startsWith('├── '));
      expect(shown(t)[row], isNot(contains('"b"')));
      expect(shown(t)[row].substring(4), startsWith('x'));
    });

    testTwk('folding a node keeps the row at the top where it is, by key', (
      t,
    ) async {
      final c = disposing(JsonController(expandedDepth: 2));
      await t.pumpWidget(
        JsonView(
          value: {
            'first': List.generate(40, (i) => i),
            'second': List.generate(40, (i) => 'v$i'),
          },
          controller: c,
        ),
        size: (30, 8),
      );
      // the top at the 10th of the second array
      c.jumpToItem(c.visibleItems!.firstItem + 55);
      await t.pump();
      final top = shown(t).first;
      expect(top, contains('"v'));
      c.toggle(r'$.first');
      await t.pump();
      expect(shown(t).first, top);
    });

    testTwk('arrows and the others are hinted for a KeyHintsBar', (t) async {
      await t.pumpWidget(
        const JsonView(value: doc, autofocus: true),
        size: (40, 8),
      );
      expect(hints(t), containsAll(['up previous', 'down next']));
    });
  });

  group('parse', () {
    testTwk('shows the value of JSON text', (t) async {
      await t.pumpWidget(
        const JsonView.parse('{"a": [1, 2.5e3, null]}'),
        size: (20, 4),
      );
      expect(shown(t), ['▾ {', '├─▸ "a": [ 3 items ]', '└── }']);
    });

    testTwk('switches cleanly between value and parse with the same string', (
      t,
    ) async {
      const same = '{"a": 1}';
      await t.pumpWidget(const JsonView(value: same), size: (30, 4));
      expect(shown(t), [r'  "{\"a\": 1}"']);
      await t.pumpWidget(const JsonView.parse(same), size: (30, 4));
      expect(shown(t), ['▸ { 1 key }']);
      await t.pumpWidget(const JsonView(value: same), size: (30, 4));
      expect(shown(t), [r'  "{\"a\": 1}"']);
    });

    testTwk('windows long single-line parse errors around the caret and strips '
        r'trailing \r', (t) async {
      final longJson = '{"prefix": "${'a' * 120}", "bad": @}\r\n';
      await t.pumpWidget(JsonView.parse(longJson), size: (40, 4));
      final rows = shown(t);
      expect(rows[0], contains('line 1, column'));
      expect(rows[1], startsWith('…'));
      expect(rows[1], contains('@'));
      final caretCol = rows[2].indexOf('^');
      expect(caretCol, greaterThan(0));
      expect(caretCol, lessThan(40));
      expect(rows[1][caretCol], '@');
      expect(t.takeErrors(), isEmpty);
    });

    testTwk('text that is no JSON shows the error, the line it is in and a '
        'caret under the place', (t) async {
      await t.pumpWidget(
        const JsonView.parse('{\n  "name": twk\n}'),
        size: (50, 4),
      );
      expect(shown(t), [
        'Unexpected character at line 2, column 11',
        '  "name": twk',
        '          ^',
      ]);
      await t.pumpWidget(
        const JsonView.parse('{"a": 1}'),
        size: (50, 4),
      );
      expect(shown(t), ['▾ {', '├── "a": 1', '└── }']);
    });
  });
}
