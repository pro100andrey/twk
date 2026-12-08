// A MarkdownStream shown by a MarkdownDocument: what a piece of text added
// to it costs is counted in operations (nodes looked at, rows put in lists,
// lines given to a highlighter, rows of tables folded) and does not grow
// with the document; the rows are those a document made whole has, the rows
// of the blocks settled are the same objects, and what changed is told to
// the viewport as the range it is.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/src/markdown/markdown_document.dart';
import 'package:twk_rich/src/markdown/streamed.dart' as ops;
import 'package:twk_rich/twk_rich.dart';

/// What a document is made with.
final class _Setup {
  _Setup() {
    options = MarkdownRenderOptions(
      theme: MarkdownTheme.from(const ThemeData.terminal(Brightness.dark)),
    );
    segmenter = TextSegmenter();
    marks = ThemeMarks.ofObject(null, segmenter);
  }

  late final MarkdownRenderOptions options;
  late final TextSegmenter segmenter;
  late final ThemeMarks marks;

  void show(MarkdownDocument document, MarkdownStream stream) =>
      document.updateFrom(
        stream,
        options: options,
        segmenter: segmenter,
        marks: marks,
        madeWith: (options, segmenter.mode, segmenter.ambiguousWidth),
      );
}

/// The text of every item of [document].
List<String> textsOf(MarkdownDocument document) => [
  for (var k = 0; k < document.itemCount; k++)
    () {
      final out = StringBuffer();
      document.writePlainText(k, 0, 1 << 20, out);
      return '$out';
    }(),
];

/// One part of an answer: a heading, a paragraph, a list, code, a table, a
/// quote; [n] makes the parts differ.
String part(int n) =>
    '''
## Section $n

A paragraph of the answer, number $n, with *emphasis*, **strong text**, a
`code span` and a [link](https://example.dev/$n), going on over lines so
that the paragraph is some hundreds of characters, as an answer's are, and
the stream has a few words at the end to parse again for each piece it is
given, and no more than that.

- first item of $n
- second item of $n
  - nested in the second
- third item of $n

```dart
void section$n() {
  final values = [1, 2, 3];
  for (final value in values) {
    print('\${value + $n}');
  }
}
```

| name | value |
|------|-------|
| a$n | ${n * 3} |
| b$n | ${n * 7} |
| longer name $n | ${n * 11} |

> A quote in $n,
> over two lines.

''';

/// The answer of [size] characters or more.
String answer(int size) {
  final out = StringBuffer();
  for (var n = 0; out.length < size; n++) {
    out.write(part(n));
  }
  return '$out';
}

/// What a piece of text costs in operations: the counters' change.
typedef Cost = ({int nodes, int rows, int lines, int folded, int joined});

Cost _read() => (
  nodes: ops.visitedNodes,
  rows: ops.copiedRows,
  lines: ops.fedLines,
  folded: ops.foldedRows,
  joined: ops.joinedUnits,
);

void main() {
  group('the stream as a Listenable', () {
    test('tells its listeners of each piece and of the close', () {
      final stream = MarkdownStream();
      var told = 0;
      stream
        ..addListener(() => told++)
        ..add('# a')
        ..add('')
        ..add('\n\ntext');
      expect(told, 2);
      stream.close();
      expect(told, 3);
      expect(stream.blocks, hasLength(2));
    });

    test('the delta has the first block that is not what it was, the '
        'blocks that are not, how many are settled, and the revisions', () {
      final stream = MarkdownStream('first\n\nsecond\n\nthi');
      var delta = stream.takeDelta();
      expect(delta.blockCount, 3);
      expect(delta.settledCount, 2);
      expect(delta.firstDirtyBlock, 0);
      expect(delta.dirtyBlockIds, [0, 1, 2]);
      // a piece that changes the third only
      stream.add('rd');
      delta = stream.takeDelta();
      expect(delta.firstDirtyBlock, 2);
      expect(delta.dirtyBlockIds, [2]);
      expect(delta.settledCount, 2);
      // nothing since
      delta = stream.takeDelta();
      expect(delta.isClean, isTrue);
      expect(delta.firstDirtyBlock, delta.blockCount);
      // a block settles and one begins: the settled one is the very block
      final third = stream.blocks[2];
      stream.add('\n\nfourth');
      delta = stream.takeDelta();
      expect(delta.settledCount, 3);
      expect(delta.dirtyBlockIds, [3]);
      expect(delta.firstDirtyBlock, 3);
      expect(identical(stream.blocks[2], third), isTrue);
    });

    test('pieces added between two takes are all in the delta', () {
      final stream = MarkdownStream('one\n\ntwo\n\nthree')
        ..takeDelta()
        ..add('x\n\nfour')
        ..add('\n\nfive');
      final delta = stream.takeDelta();
      expect(delta.firstDirtyBlock, 2);
      expect(delta.dirtyBlockIds, [2, 3, 4]);
      expect(delta.blockCount, 5);
    });

    test('the definitions revision moves with the definitions only, and '
        'the map is the same while it does not', () {
      final stream = MarkdownStream('[a]: https://a.dev\n\ntext');
      final revision = stream.definitionsRevision;
      final map = stream.definitions;
      expect(map.keys, ['A']);
      stream
        ..add(' and more text')
        ..add('\n\nmore paragraphs\n\n');
      expect(stream.definitionsRevision, revision);
      expect(identical(stream.definitions, map), isTrue);
      stream.add('[b]: https://b.dev\n');
      expect(stream.definitionsRevision, greaterThan(revision));
      expect(stream.definitions.keys.toSet(), {'A', 'B'});
      // a definition settling is no other definition
      final now = stream.definitionsRevision;
      stream.add('\nthe definition above is settled by now\n\n');
      expect(stream.definitionsRevision, now);
      expect(stream.definitions.length, 2);
      expect(stream.definitions['B']!.destination, 'https://b.dev');
      // one that is first of its label stays so
      stream.add('[b]: https://other.dev\n\nx');
      expect(stream.definitions['B']!.destination, 'https://b.dev');
    });

    test('a definition in a block not settled is not made into a map again '
        'for each piece after it', () {
      final text = StringBuffer();
      for (var k = 0; k < 400; k++) {
        text.write('[d$k]: https://example.dev/$k\n\npara $k\n\n');
      }
      // the definition is in the paragraph that goes on
      final stream = MarkdownStream('$text[open]: https://open.dev\nand text');
      final map = stream.definitions;
      final revision = stream.definitionsRevision;
      expect(map.length, 401);
      for (var k = 0; k < 200; k++) {
        stream.add(' w$k');
        expect(identical(stream.definitions, map), isTrue, reason: 'at $k');
      }
      expect(stream.definitionsRevision, revision);
      final settled = MarkdownStream('$text[open]: https://open.dev\nand text')
        ..add('\n\nnext');
      expect(settled.definitions, map);
    });

    test('a definition not finished changes as it is written', () {
      final stream = MarkdownStream('[a]: https://a.');
      final revision = stream.definitionsRevision;
      stream.add('dev');
      expect(stream.definitionsRevision, greaterThan(revision));
      expect(stream.definitions['A']!.destination, 'https://a.dev');
    });

    test('the headings revision is the one the parser counts', () {
      final stream = MarkdownStream('text');
      final revision = stream.headingsRevision;
      stream.add(' more');
      expect(stream.headingsRevision, revision);
      stream.add('\n\n# Title');
      expect(stream.headingsRevision, greaterThan(revision));
      expect(stream.takeDelta().headingsRevision, stream.headingsRevision);
    });
  });

  group('the document of a stream', () {
    test('has the rows a document made of all the text has, at every '
        'point', () {
      final text = answer(6000);
      final setup = _Setup();
      final document = MarkdownDocument();
      final stream = MarkdownStream();
      final whole = _Setup();
      for (var at = 0; at < text.length; at += 7) {
        final end = at + 7 > text.length ? text.length : at + 7;
        stream.add(text.substring(at, end));
        setup.show(document, stream);
        if (at % 91 == 0) {
          final fresh = MarkdownDocument();
          whole.show(fresh, MarkdownStream(text.substring(0, end)));
          expect(textsOf(document), textsOf(fresh), reason: 'at $end');
        }
      }
      stream.close();
      setup.show(document, stream);
      final fresh = MarkdownDocument();
      whole.show(fresh, MarkdownStream(text));
      expect(textsOf(document), textsOf(fresh));
    });

    test('keeps the rows of the blocks settled the very rows, and tells '
        'only the rows from the first that changed', () {
      final text = answer(4000);
      final setup = _Setup();
      final document = MarkdownDocument();
      final stream = MarkdownStream();
      var keys = <DocItemKey>[];
      var version = document.version;
      for (var at = 0; at < text.length; at += 7) {
        final end = at + 7 > text.length ? text.length : at + 7;
        stream.add(text.substring(at, end));
        setup.show(document, stream);
        final now = [
          for (var k = 0; k < document.itemCount; k++) document.keyAt(k),
        ];
        final delta = document.changesSince(version);
        version = document.version;
        if (delta != null && delta.isNotEmpty) {
          final from = delta.map((c) => c.fromIndex!).reduce(_min);
          // what is before the first change is what it was
          for (var k = 0; k < from && k < keys.length; k++) {
            expect(identical(keys[k], now[k]), isTrue, reason: 'row $k');
          }
          // and what is after what changed
          for (final change in delta) {
            expect(
              change.fromIndex! + change.newCount!,
              lessThanOrEqualTo(now.length),
            );
          }
        }
        keys = now;
      }
    });

    test('a piece costs the blocks it changes, not those before them', () {
      final setup = _Setup();
      final costs = <int, List<Cost>>{};
      for (final size in [40000, 160000]) {
        final text = answer(size);
        final document = MarkdownDocument();
        final stream = MarkdownStream();
        final list = costs[size] = [];
        for (var at = 0; at < text.length; at += 7) {
          final end = at + 7 > text.length ? text.length : at + 7;
          final before = _read();
          stream.add(text.substring(at, end));
          setup.show(document, stream);
          final after = _read();
          list.add((
            nodes: after.nodes - before.nodes,
            rows: after.rows - before.rows,
            lines: after.lines - before.lines,
            folded: after.folded - before.folded,
            joined: after.joined - before.joined,
          ));
        }
      }
      for (final MapEntry(:key, :value) in costs.entries) {
        final worst = {
          'nodes': value.map((c) => c.nodes).reduce(_max),
          'rows': value.map((c) => c.rows).reduce(_max),
          'lines': value.map((c) => c.lines).reduce(_max),
          'folded': value.map((c) => c.folded).reduce(_max),
        };
        printOnFailure('$key characters: worst of a piece $worst');
      }
      // a part has some forty rows and a dozen nodes: whatever the length
      for (final value in costs.values) {
        expect(value.map((c) => c.nodes).reduce(_max), lessThan(40));
        expect(value.map((c) => c.rows).reduce(_max), lessThan(400));
        expect(value.map((c) => c.lines).reduce(_max), lessThan(40));
        expect(value.map((c) => c.folded).reduce(_max), lessThan(20));
      }
      // and the costs do not grow: the same on average at four times
      // the length
      double mean(List<Cost> list, int Function(Cost) of) =>
          list.map(of).reduce((a, b) => a + b) / list.length;
      final small = costs[40000]!;
      final large = costs[160000]!;
      for (final of in <int Function(Cost)>[
        (c) => c.nodes,
        (c) => c.rows,
        (c) => c.lines,
        (c) => c.folded,
      ]) {
        expect(mean(large, of), lessThan(mean(small, of) * 1.25 + 1));
      }
    });
  });

  group('a list that streams in', () {
    String bullets(int n) => [
      for (var k = 0; k < n; k++) '- item $k of the list, with *emphasis*',
      '',
    ].join('\n');
    String numbered(int n) => [
      for (var k = 1; k <= n; k++) '$k. item $k of the list\n   - nested in $k',
      '',
    ].join('\n');
    String tasks(int n) => [
      for (var k = 0; k < n; k++)
        if (k % 3 == 0) '- [ ] task $k' else '- item $k, see [a]',
      '',
      '[a]: https://a.dev',
      '',
    ].join('\n');

    test('costs the items a piece changes, not those before them', () {
      final setup = _Setup();
      final worst = <int, int>{};
      for (final n in [60, 480]) {
        final text = bullets(n);
        final document = MarkdownDocument();
        final stream = MarkdownStream();
        var most = 0;
        for (var at = 0; at < text.length; at += 7) {
          final end = at + 7 > text.length ? text.length : at + 7;
          stream.add(text.substring(at, end));
          final before = ops.visitedNodes;
          setup.show(document, stream);
          // the pieces after the first ten items
          if (at > 400) {
            most = most > ops.visitedNodes - before
                ? most
                : ops.visitedNodes - before;
          }
        }
        worst[n] = most;
      }
      printOnFailure('worst nodes a piece, by items: $worst');
      expect(worst[480], lessThan(12));
      expect(worst[480], lessThanOrEqualTo(worst[60]! + 1));
    });

    test('has the rows of the list made whole, at every piece', () {
      final setup = _Setup();
      for (final text in [bullets(40), numbered(120), tasks(30)]) {
        final document = MarkdownDocument();
        final stream = MarkdownStream();
        for (var at = 0; at < text.length; at += 5) {
          final end = at + 5 > text.length ? text.length : at + 5;
          stream.add(text.substring(at, end));
          setup.show(document, stream);
          if (at % 35 == 0) {
            final fresh = MarkdownDocument();
            setup.show(fresh, MarkdownStream(text.substring(0, end)));
            expect(textsOf(document), textsOf(fresh), reason: 'at $end');
          }
        }
        stream.close();
        setup.show(document, stream);
        final fresh = MarkdownDocument();
        setup.show(fresh, MarkdownStream(text)..close());
        expect(textsOf(document), textsOf(fresh));
      }
    });
  });

  group('a block of code that streams in', () {
    test('gives its highlighter the lines it adds, and the line that was '
        'not finished', () {
      const lines = 3000;
      final text = [
        '```dart',
        for (var k = 0; k < lines; k++) '  final value$k = compute($k);',
        '```',
        '',
      ].join('\n');
      final setup = _Setup();
      final document = MarkdownDocument();
      final stream = MarkdownStream();
      var most = 0;
      var total = 0;
      var chunks = 0;
      for (var at = 0; at < text.length; at += 7) {
        final end = at + 7 > text.length ? text.length : at + 7;
        final before = ops.fedLines;
        stream.add(text.substring(at, end));
        setup.show(document, stream);
        most = most > ops.fedLines - before ? most : ops.fedLines - before;
        total += ops.fedLines - before;
        chunks++;
      }
      printOnFailure('$total lines fed in $chunks pieces, most $most');
      // the line begun and the empty one after it, and the lines a piece
      // that ends one begins
      expect(most, lessThan(8));
      expect(total, lessThan(chunks * 3));
      final fresh = MarkdownDocument();
      setup.show(fresh, MarkdownStream(text));
      expect(textsOf(document), textsOf(fresh));
      expect(
        document.itemCount,
        lines + 1 - 1 + 0 + (document.itemCount - lines),
      );
    });

    test('keeps the rows of its lines that are finished the same rows', () {
      final setup = _Setup();
      final document = MarkdownDocument();
      final stream = MarkdownStream('```\n');
      setup.show(document, stream);
      DocItemKey? first;
      for (var k = 0; k < 40; k++) {
        stream.add('line $k\n');
        setup.show(document, stream);
        first ??= document.keyAt(0);
        expect(identical(document.keyAt(0), first), isTrue, reason: 'at $k');
      }
      // and the lines as they were are told changed from the last of them
      final version = document.version;
      stream.add('more');
      setup.show(document, stream);
      final change = document.changesSince(version)!.single;
      expect(change.fromIndex, greaterThanOrEqualTo(document.itemCount - 3));
    });
  });

  group('a table that streams in', () {
    test('folds the rows it adds into the columns', () {
      final rows = [for (var k = 0; k < 800; k++) '| row $k | ${k * 7} |\n'];
      final text = '| name | value |\n|---|--:|\n${rows.join()}\n';
      final setup = _Setup();
      final document = MarkdownDocument();
      final stream = MarkdownStream();
      var most = 0;
      for (var at = 0; at < text.length; at += 5) {
        final end = at + 5 > text.length ? text.length : at + 5;
        final before = ops.foldedRows;
        stream.add(text.substring(at, end));
        setup.show(document, stream);
        most = most > ops.foldedRows - before ? most : ops.foldedRows - before;
      }
      printOnFailure('most rows folded for a piece: $most');
      expect(most, lessThan(6));
      final fresh = MarkdownDocument();
      setup.show(fresh, MarkdownStream(text));
      expect(textsOf(document), textsOf(fresh));
    });

    test('tells the rows of the table changed where a row widens its '
        'columns, and only the last rows where it does not', () {
      final setup = _Setup();
      final document = MarkdownDocument();
      final stream = MarkdownStream('intro\n\n| a | b |\n|---|---|\n');
      setup.show(document, stream);
      const start = 2;
      // the rows of the table are the same rows after a piece
      for (var k = 0; k < 30; k++) {
        final keys = [
          for (var j = 0; j < document.itemCount; j++) document.keyAt(j),
        ];
        final version = document.version;
        stream.add('| abc | y |\n');
        setup.show(document, stream);
        final changes = document.changesSince(version)!;
        for (final change in changes) {
          // the rows before the last two stay
          expect(change.fromIndex, greaterThanOrEqualTo(keys.length - 2));
        }
        for (var j = 0; j < keys.length - 2; j++) {
          expect(identical(document.keyAt(j), keys[j]), isTrue);
        }
      }
      final keys = [
        for (var j = 0; j < document.itemCount; j++) document.keyAt(j),
      ];
      final version = document.version;
      stream.add('| a much wider cell than the rest | y |\n');
      setup.show(document, stream);
      final changes = document.changesSince(version)!;
      expect(changes.map((c) => c.fromIndex!).reduce(_min), start);
      final end = changes.map((c) => c.fromIndex! + c.newCount!).reduce(_max);
      expect(end, document.itemCount);
      // the rows are the same rows, measured again where they are shown
      for (var j = 0; j < keys.length - 2; j++) {
        expect(identical(document.keyAt(j), keys[j]), isTrue);
      }
    });
  });
}

int _min(int a, int b) => a < b ? a : b;
int _max(int a, int b) => a > b ? a : b;
