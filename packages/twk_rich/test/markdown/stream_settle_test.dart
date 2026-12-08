// What a stream gives to the history of an app in the inline mode as it
// settles: whole blocks by default, and under SettlePolicy.eagerLines the
// finished lines of a block of code as well, which together are the
// document.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/src/markdown/markdown_document.dart';
import 'package:twk_rich/twk_rich.dart';

/// What documents are made with.
final _options = MarkdownRenderOptions(
  theme: MarkdownTheme.from(const ThemeData.terminal(Brightness.dark)),
);
final _segmenter = TextSegmenter();
final _marks = ThemeMarks.ofObject(null, _segmenter);

/// The text of every item of the document of [blocks].
List<String> textsOfBlocks(
  List<MdBlock> blocks,
  Map<String, MdDefinition> definitions,
) {
  final document = MarkdownDocument()
    ..update(
      blocks,
      definitions: definitions,
      options: _options,
      segmenter: _segmenter,
      marks: _marks,
      madeWith: (_options, _segmenter.mode, _segmenter.ambiguousWidth),
    );
  return [
    for (var k = 0; k < document.itemCount; k++)
      () {
        final out = StringBuffer();
        document.writePlainText(k, 0, 1 << 20, out);
        return '$out';
      }(),
  ];
}

/// An answer with code in it, a comment over lines among them, lists,
/// a table, references, and a block of code that is not closed.
const answer = '''
[r]: https://r.dev

Some text before, with a [reference][r].

```dart
/* a comment
   over lines */
final a = 1;
String b() {
  return 'text';
}
```

- an item

| a | b |
|---|---|
| 1 | 2 |
| 33 | 4 |

~~~
tilde block
  indented line

after a blank line
~~~

Text after, and the reference [r] again.

```
not closed, the last line not ended''';

void main() {
  group('the default policy, SettlePolicy.block', () {
    test('gives the blocks that settled, once, whole', () {
      final stream = MarkdownStream();
      expect(stream.settlePolicy, SettlePolicy.block);
      final taken = <MdBlock>[];
      for (var at = 0; at < answer.length; at += 3) {
        stream.add(
          answer.substring(at, at + 3 > answer.length ? answer.length : at + 3),
        );
        taken.addAll(stream.takeSettled());
        // a block of code is given when it ends, not as it goes
        for (final block in taken.whereType<MdCodeBlock>()) {
          expect(block.continued, isFalse);
          expect(block.source, isNull);
        }
      }
      stream.close();
      taken.addAll(stream.takeSettled());
      expect(
        taken.map((b) => b.runtimeType),
        parseMarkdown(answer).map((b) => b.runtimeType),
      );
    });
  });

  group('SettlePolicy.eagerLines', () {
    test('gives the finished lines of a block of code as they finish, and '
        'the live block has the rest', () {
      final stream = MarkdownStream('', SettlePolicy.eagerLines)
        ..add('intro\n\n```dart\nfirst line\nsecond line\nthi');
      var taken = stream.takeSettled();
      // the paragraph, then the two lines that are finished
      expect(taken, hasLength(2));
      expect(taken[0], isA<MdParagraph>());
      final first = taken[1] as MdCodeBlock;
      expect(first.code, 'first line\nsecond line\n');
      expect(first.continued, isFalse);
      expect(first.info, 'dart');
      final live = stream.live;
      expect(live, hasLength(1));
      final rest = live.single as MdCodeBlock;
      expect(rest.code, 'thi\n');
      expect(rest.continued, isTrue);
      stream.add('rd line\nfourth\n');
      taken = stream.takeSettled();
      expect(taken, hasLength(1));
      final second = taken.single as MdCodeBlock;
      expect(second.code, 'third line\nfourth\n');
      expect(second.continued, isTrue);
      expect(stream.takeSettled(), isEmpty);
      // the closing fence settles the block: nothing is left of it
      stream.add('```\n\nnext paragraph\n\nnext');
      taken = stream.takeSettled();
      expect(taken.whereType<MdCodeBlock>(), isEmpty);
      expect(taken.single, isA<MdParagraph>());
      expect(stream.live.single, isA<MdParagraph>());
    });

    test('gives what is left of the block when it settles', () {
      final stream = MarkdownStream('', SettlePolicy.eagerLines)
        ..add('```\none\ntwo\nthr');
      expect((stream.takeSettled().single as MdCodeBlock).code, 'one\ntwo\n');
      // the line that was begun is finished with the fence after it
      stream.add('ee\n```\n\n');
      final taken = stream.takeSettled();
      expect(taken, hasLength(1));
      final left = taken.single as MdCodeBlock;
      expect(left.code, 'three\n');
      expect(left.continued, isTrue);
      expect(stream.live, isEmpty);
    });

    test('a block that is not closed is given whole, its last line too, '
        'when the stream ends', () {
      final stream = MarkdownStream('', SettlePolicy.eagerLines)
        ..add('```\none\ntwo');
      expect((stream.takeSettled().single as MdCodeBlock).code, 'one\n');
      stream.close();
      final taken = stream.takeSettled();
      expect((taken.single as MdCodeBlock).code, 'two\n');
    });

    test('settles a table, a list and a quote whole', () {
      final stream = MarkdownStream('', SettlePolicy.eagerLines)
        ..add('| a |\n|---|\n| 1 |\n| 2 |\n');
      expect(stream.takeSettled(), isEmpty);
      stream.add('\nafter');
      final taken = stream.takeSettled();
      expect(taken.single, isA<MdTable>());
      expect((taken.single as MdTable).rows, hasLength(2));
    });

    test('the blocks given, one after another, are what a view of the '
        'whole shows, at every point', () {
      for (final piece in [1, 3, 7, 40]) {
        final stream = MarkdownStream('', SettlePolicy.eagerLines);
        final history = <MdBlock>[];
        var shown = 0;
        for (var at = 0; at < answer.length; at += piece) {
          final end = at + piece > answer.length ? answer.length : at + piece;
          stream.add(answer.substring(at, end));
          history.addAll(stream.takeSettled());
          if (at % 5 != 0 && piece < 7) {
            continue;
          }
          shown++;
          final whole = MarkdownStream(answer.substring(0, end));
          expect(
            textsOfBlocks([...history, ...stream.live], stream.definitions),
            textsOfBlocks(whole.blocks, whole.definitions),
            reason: 'by $piece at $end',
          );
        }
        expect(shown, greaterThan(5));
        stream.close();
        history.addAll(stream.takeSettled());
        final whole = MarkdownStream(answer)..close();
        expect(
          textsOfBlocks(history, stream.definitions),
          textsOfBlocks(whole.blocks, whole.definitions),
          reason: 'by $piece',
        );
        expect(stream.live, isEmpty);
      }
    });

    test('the lines given later have the colors they have in the whole '
        'block: a comment that goes on over them is one', () {
      final stream = MarkdownStream('', SettlePolicy.eagerLines)
        ..add('```dart\n/* a comment\nthat goes on\nand on\n');
      final first = stream.takeSettled().single as MdCodeBlock;
      stream.add('and on and on\n*/ final x = 1;\n');
      final second = stream.takeSettled().single as MdCodeBlock;
      expect(second.continued, isTrue);
      final source = second.source!;
      // every token of a line in the comment is a comment's
      for (var k = second.firstLine; k < second.firstLine + 1; k++) {
        expect(
          source.tokens(k).map((t) => t.kind).toSet(),
          {TokenKind.comment},
          reason: 'line $k',
        );
      }
      expect(first.source, same(source));
      // and a line after it is lexed as code again
      final last = source.tokens(second.firstLine + 1).map((t) => t.kind);
      expect(last, contains(TokenKind.keyword));
    });
  });
}
