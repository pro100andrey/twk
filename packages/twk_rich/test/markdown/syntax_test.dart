// MarkdownSyntax: GitHub alerts as a block quote read at conversion, blocks
// and inlines of an app's extensions found by trigger tables, and what the
// parser costs without any of it, in operations counted.
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/src/markdown/inlines.dart' as inlines;
import 'package:twk_rich/src/markdown/streamed.dart' as ops;
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

final MarkdownSyntax github = MarkdownSyntax.github;

List<MdBlock> parse(String text) => parseMarkdown(text, github);

/// A line of a block of `!!!`: opens with `!!!` and goes on while the lines
/// start with `!`.
final class BangBlock extends MdBlockExtension {
  const BangBlock();

  @override
  String get triggers => '!';

  @override
  bool opens(String line, int at) => line.startsWith('!!!', at);

  @override
  bool continues(List<String> lines, String line) => line.startsWith('!');

  @override
  MdBlock build(List<String> lines) =>
      MdCustomBlock('bang', lines.length, raw: lines.join('\n'));
}

/// `@name`, as a custom inline.
final class MentionInline extends MdInlineExtension {
  const MentionInline();

  @override
  String get triggers => '@';

  @override
  ({int end, MdInline inline})? match(String text, int at) {
    var end = at + 1;
    while (end < text.length && RegExp('[a-z]').hasMatch(text[end])) {
      end++;
    }
    return end == at + 1
        ? null
        : (
            end: end,
            inline: MdCustomInline(
              'mention',
              text.substring(at + 1, end),
              raw: text.substring(at, end),
            ),
          );
  }
}

/// Every split of [text] into two pieces, and every prefix a character at a
/// time, parse as the text whole.
void parity(String text, MarkdownSyntax syntax) {
  final whole = parseMarkdown(text, syntax);
  for (var at = 0; at <= text.length; at++) {
    final stream = MarkdownStream(
      text.substring(0, at),
      SettlePolicy.block,
      syntax,
    );
    final before = stream.blocks;
    final settled = stream.settled;
    stream.add(text.substring(at));
    final reason = 'split at $at of ${jsonEncode(text)}';
    expect(stream.blocks, whole, reason: reason);
    for (var k = 0; k < settled; k++) {
      expect(identical(stream.blocks[k], before[k]), isTrue, reason: reason);
    }
  }
  final stream = MarkdownStream('', SettlePolicy.block, syntax);
  for (var k = 0; k < text.length; k++) {
    stream.add(text[k]);
    expect(
      stream.blocks,
      parseMarkdown(text.substring(0, k + 1), syntax),
      reason: 'prefix ${jsonEncode(text.substring(0, k + 1))}',
    );
  }
}

const alertDocument = '''
Before.

> [!NOTE]
> Useful *information*.

> [!TIP]
> - one
> - two
>
> after the list

> [!IMPORTANT]

> [!warning]   
> lazy
continued

> [!CAUTION] with words
> a quote, not an alert

> [!NOTE
> a quote too

> [!NOTES]

> plain [!NOTE]
> quote

- item

  > [!NOTE]
  > in an item

> > [!NOTE]
> > in a quote

After.
''';

/// What the parser did over [text], in the counters of the operations that
/// do not depend on the clock.
List<int> operations(String text, MarkdownSyntax? syntax) {
  final before = _read();
  final stream = MarkdownStream('', SettlePolicy.block, syntax);
  var at = 0;
  while (at < text.length) {
    final end = at + 7 < text.length ? at + 7 : text.length;
    stream
      ..add(text.substring(at, end))
      ..blocks;
    at = end;
  }
  stream
    ..close()
    ..blocks;
  final after = _read();
  return [for (var k = 0; k < after.length; k++) after[k] - before[k]];
}

List<int> _read() => [
  ops.copiedElements,
  ops.comparedElements,
  ops.joinedLines,
  ops.visitedItems,
  ops.joinedUnits,
  inlines.parsedUnits,
];

const plainDocument = '''
# A title

Some *text*, `code` and a [link](https://a.dev), going on for a line or two
so that the paragraph is parsed in pieces.

- one
- two
  - nested

> a quote
> over two lines

```dart
void main() {}
```

| a | b |
|---|---|
| 1 | 2 |

[x]: https://x.dev
''';

void main() {
  group('alerts', () {
    test('a quote whose first line is a marker is an alert of its kind', () {
      for (final (marker, kind) in [
        ('NOTE', MdAlertKind.note),
        ('TIP', MdAlertKind.tip),
        ('IMPORTANT', MdAlertKind.important),
        ('WARNING', MdAlertKind.warning),
        ('CAUTION', MdAlertKind.caution),
      ]) {
        expect(parse('> [!$marker]\n> text'), [
          MdAlert(kind, const [
            MdParagraph([MdText('text')]),
          ]),
        ]);
      }
    });

    test('the document has every case of the marker', () {
      final blocks = parse(alertDocument);
      expect(blocks.whereType<MdAlert>().map((a) => a.kind), [
        MdAlertKind.note,
        MdAlertKind.tip,
        MdAlertKind.important,
        MdAlertKind.warning,
      ]);
      expect(
        blocks[1],
        const MdAlert(MdAlertKind.note, [
          MdParagraph([
            MdText('Useful '),
            MdEmphasis([MdText('information')]),
            MdText('.'),
          ]),
        ]),
      );
      // an alert of the marker alone has no blocks
      expect(blocks[3], const MdAlert(MdAlertKind.important, []));
      // the text after the marker line is lazy too
      expect(
        blocks[4],
        const MdAlert(MdAlertKind.warning, [
          MdParagraph([MdText('lazy'), MdSoftBreak(), MdText('continued')]),
        ]),
      );
      // words after it, a name that is not one, text before it: a quote
      expect(blocks[5], isA<MdBlockQuote>());
      expect(blocks[6], isA<MdBlockQuote>());
      expect(blocks[7], isA<MdBlockQuote>());
      expect(blocks[8], isA<MdBlockQuote>());
      // in a list item and in a quote
      expect(
        ((blocks[9] as MdList).items.single.children.last as MdAlert).kind,
        MdAlertKind.note,
      );
      expect(
        ((blocks[10] as MdBlockQuote).children.single as MdAlert).kind,
        MdAlertKind.note,
      );
    });

    test('without the extension the same text is a block quote, as it was', () {
      expect(parseMarkdown('> [!NOTE]\n> text').single, isA<MdBlockQuote>());
      expect(
        parseMarkdown('> [!NOTE]\n> text', MarkdownSyntax.gfm).single,
        isA<MdBlockQuote>(),
      );
      expect(
        parseMarkdown(alertDocument).whereType<MdAlert>(),
        isEmpty,
      );
    });

    test('while it streams, the line is a quote, an alert, a quote again, '
        'and fixed once it ends', () {
      MdBlock only(MarkdownStream s) => s.blocks.single;
      final stream = MarkdownStream('', SettlePolicy.block, github)
        ..add('> [!NO');
      expect(only(stream), isA<MdBlockQuote>());
      stream.add('TE]');
      expect(only(stream), isA<MdAlert>());
      stream.add(' extra');
      expect(only(stream), isA<MdBlockQuote>());
      // the same line with its end: what it is stays, whatever comes
      final fixed = MarkdownStream('> [!NOTE]\n', SettlePolicy.block, github);
      expect(only(fixed), isA<MdAlert>());
      fixed.add('> [!NOTE] extra\n');
      expect(only(fixed), isA<MdAlert>());
      expect((only(fixed) as MdAlert).children, [
        parseMarkdown('[!NOTE] extra').single,
      ]);
    });

    test('streamed in two pieces split anywhere, or a character at a time, '
        'the document parses as it does whole', () {
      parity(alertDocument, github);
    });

    test('a settled alert is the very block it was', () {
      final stream = MarkdownStream(
        '> [!NOTE]\n> a\n\nnext',
        SettlePolicy.block,
        github,
      );
      final alert = stream.blocks.first;
      expect(alert, isA<MdAlert>());
      stream.add(' more\n\nthird');
      expect(identical(stream.blocks.first, alert), isTrue);
    });
  });

  group('the cost of a syntax', () {
    test('no syntax, or one with no extension in the text, takes the steps '
        'of the syntax-less parse, and looks at nothing of its own', () {
      final plain = operations(plainDocument, null);
      expect(plain.any((n) => n > 0), isTrue);
      final probes = ops.syntaxProbes;
      expect(operations(plainDocument, null), plain);
      expect(ops.syntaxProbes, probes);
      expect(operations(plainDocument, MarkdownSyntax.gfm), plain);
      expect(ops.syntaxProbes, probes);
    });

    test('alerts on: the same operations, and one look for each block quote '
        'read, not one for each character or line', () {
      final plain = operations(plainDocument, null);
      final probes = ops.syntaxProbes;
      expect(operations(plainDocument, github), plain);
      final looks = ops.syntaxProbes - probes;
      // one quote; read each time it is made (a stream makes it once at
      // each piece that has it, open, and once more settled)
      expect(looks, greaterThan(0));
      final longer = operations(plainDocument * 5, null);
      final before = ops.syntaxProbes;
      expect(operations(plainDocument * 5, github), longer);
      expect(ops.syntaxProbes - before, lessThanOrEqualTo(looks * 5 + 5));
    });

    test('the trigger tables are 128 bytes with a 0 for each character no '
        'extension has, and none where no extension is', () {
      expect(github.blockTriggers, isNull);
      expect(github.inlineTriggers, isNull);
      final syntax = MarkdownSyntax(
        blockExtensions: const [BangBlock()],
        inlineExtensions: const [MentionInline()],
      );
      expect(syntax.blockTriggers, hasLength(128));
      expect(syntax.inlineTriggers, hasLength(128));
      for (var c = 0; c < 128; c++) {
        expect(syntax.blockTriggers![c], c == 0x21 ? 1 : 0);
        expect(syntax.inlineTriggers![c], c == 0x40 ? 1 : 0);
      }
    });

    test('an extension with no trigger in the text is not asked', () {
      final before = ops.syntaxProbes;
      parseMarkdown(
        plainDocument,
        MarkdownSyntax(
          blockExtensions: const [BangBlock()],
          inlineExtensions: const [MentionInline()],
        ),
      );
      expect(ops.syntaxProbes, before);
    });
  });

  group('extensions', () {
    final syntax = MarkdownSyntax(
      extensions: const {MdExtension.alerts},
      blockExtensions: const [BangBlock()],
      inlineExtensions: const [MentionInline()],
    );
    const text = '''
Paragraph with @ann and an @ alone.

!!! one
!two

> [!NOTE]
> @bob
!!! in a paragraph is its text

!!! last
''';

    test('a block extension opens on its trigger and takes its lines', () {
      final blocks = parseMarkdown(text, syntax);
      expect(blocks[1], const MdCustomBlock('bang', 2, raw: '!!! one\n!two'));
      // the line after a paragraph's is the paragraph's, an extension that
      // does not interrupt one not asked
      expect(blocks.last, const MdCustomBlock('bang', 1, raw: '!!! last'));
    });

    test('an inline extension makes its inline, and leaves a trigger it '
        'does not match as text', () {
      final blocks = parseMarkdown(text, syntax);
      expect(
        blocks.first,
        const MdParagraph([
          MdText('Paragraph with '),
          MdCustomInline('mention', 'ann', raw: '@ann'),
          MdText(' and an @ alone.'),
        ]),
      );
      final alert = blocks[2] as MdAlert;
      expect(alert.children, const [
        MdParagraph([
          MdCustomInline('mention', 'bob', raw: '@bob'),
          MdSoftBreak(),
          MdText('!!! in a paragraph is its text'),
        ]),
      ]);
    });

    test('streamed in pieces split anywhere, the document parses whole', () {
      parity(text, syntax);
    });
  });

  group('rendering', () {
    const theme = MarkdownTheme(
      quote: Style(fg: Color.rgb(0, 0, 2)),
      quoteBar: Style(fg: Color.rgb(0, 0, 3)),
      alertNote: Style(fg: Color.rgb(1, 0, 0)),
      alertTip: Style(fg: Color.rgb(2, 0, 0)),
      alertImportant: Style(fg: Color.rgb(3, 0, 0)),
      alertWarning: Style(fg: Color.rgb(4, 0, 0)),
      alertCaution: Style(fg: Color.rgb(5, 0, 0)),
    );

    List<List<Span>> lines(String markdown, {int width = 20}) => markdownLines(
      TextSegmenter(),
      markdown,
      width,
      theme: theme,
      syntax: github,
    );

    String text(List<Span> line) => line.map((s) => s.text).join();

    test('each kind shows its title above its blocks, behind a bar of its '
        'style', () {
      for (final (marker, title, color) in [
        ('NOTE', 'Note', 1),
        ('TIP', 'Tip', 2),
        ('IMPORTANT', 'Important', 3),
        ('WARNING', 'Warning', 4),
        ('CAUTION', 'Caution', 5),
      ]) {
        final shown = lines('> [!$marker]\n> Some text.');
        expect(shown.map(text), ['│ $title', '│ Some text.'].map((s) => s));
        expect(shown[0].first.style.fg, Color.rgb(color, 0, 0));
        expect(shown[1].first.style.fg, Color.rgb(color, 0, 0));
        // the title is bold, the text under it is not
        expect(shown[0].last.style.attrs & Attr.bold, Attr.bold);
        expect(shown[1].last.style.attrs & Attr.bold, isNot(Attr.bold));
      }
    });

    test('an alert wraps in the width it has and holds its blocks apart', () {
      expect(
        lines('> [!TIP]\n> one two three four\n>\n> five', width: 12).map(text),
        ['│ Tip', '│ one two', '│ three four', '│', '│ five'],
      );
    });

    test('a quote of the same text, without the extension, is as it was', () {
      expect(
        markdownLines(TextSegmenter(), '> [!NOTE]\n> Some text.', 20).map(text),
        ['│ [!NOTE] Some text.'],
      );
    });

    testTwk('the view shows the title and text of an alert of its syntax, '
        'in the rows of the document', (t) async {
      await t.pumpWidget(
        MarkdownView(
          'Before\n\n> [!WARNING]\n> Careful.\n\nAfter',
          theme: theme,
          syntax: github,
        ),
        size: (20, 8),
      );
      expect(t.lines.take(6).map((l) => l.trimRight()), [
        'Before',
        '',
        '│ Warning',
        '│ Careful.',
        '',
        'After',
      ]);
    });

    testTwk('a stream shown by the view, an alert beginning as a quote, '
        'ends as the document whole does', (t) async {
      final stream = MarkdownStream('', SettlePolicy.block, github);
      await t.pumpWidget(
        MarkdownView.stream(stream, theme: theme),
        size: (24, 6),
      );
      stream.add('> [!NO');
      await t.pump();
      expect(t.lines.first.trimRight(), '│ [!NO');
      stream.add('TE]\n> Done.');
      await t.pump();
      expect(t.lines.take(2).map((l) => l.trimRight()), ['│ Note', '│ Done.']);
    });
  });
}
