// Footnotes and definition lists: `[^label]` and `[^label]: body` numbered
// by an iterative worklist, `Term` and `: definition` by a tight trigger
// only; both streamed as they parse whole, and costing nothing where the
// syntax does not have them.
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/src/markdown/blocks.dart' show maxNesting;
import 'package:twk_rich/src/markdown/inlines.dart' as inlines;
import 'package:twk_rich/src/markdown/streamed.dart' as ops;
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

final MarkdownSyntax extended = MarkdownSyntax.extended;

List<MdBlock> parse(String text) => parseMarkdown(text, extended);

MdFootnoteSection sectionOf(List<MdBlock> blocks) =>
    blocks.last as MdFootnoteSection;

/// The text of the paragraph [block].
String textOf(MdBlock block) => (block as MdParagraph).children
    .map((i) => i is MdText ? i.text : i.toString())
    .join();

/// Every split of [text] in two, and every prefix a character at a time,
/// parse as the text whole: once closed, and before, as the whole without
/// its footnotes.
void parity(String text, MarkdownSyntax syntax) {
  final whole = parseMarkdown(text, syntax);
  final open = whole.isNotEmpty && whole.last is MdFootnoteSection
      ? whole.sublist(0, whole.length - 1)
      : whole;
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
    expect(stream.blocks, open, reason: reason);
    final now = stream.blocks;
    for (var k = 0; k < settled; k++) {
      expect(identical(now[k], before[k]), isTrue, reason: reason);
    }
    stream.close();
    expect(stream.blocks, whole, reason: 'closed, $reason');
    for (var k = 0; k < settled; k++) {
      expect(identical(stream.blocks[k], before[k]), isTrue, reason: reason);
    }
  }
  final stream = MarkdownStream('', SettlePolicy.block, syntax);
  for (var k = 0; k < text.length; k++) {
    stream.add(text[k]);
    final prefix = text.substring(0, k + 1);
    final whole = MarkdownStream(prefix, SettlePolicy.block, syntax);
    expect(
      stream.blocks,
      whole.blocks,
      reason: 'prefix ${jsonEncode(prefix)}',
    );
    expect(
      stream.footnotes.keys.toSet(),
      whole.footnotes.keys.toSet(),
      reason: 'footnotes of prefix ${jsonEncode(prefix)}',
    );
  }
}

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

const footnoteDocument = '''
Text with a note[^1] and another[^second], and a missing[^none].

[^second]: The *second* note, which cites[^1].

[^1]: The first note,
    over two lines.

    And a second paragraph.

After the definitions.
''';

const definitionDocument = '''
Intro.

Term *one*
: First definition
: Second definition

: Third, after a blank line

Term two
: A definition over
  two lines

  and a second paragraph

After.
''';

/// A footnote chain [n] long: `[^1]: [^2]`, and the last back to `[^1]`.
String cycle(int n) =>
    '[^1]\n\n${[
      for (var k = 1; k <= n; k++) '[^$k]: [^${k % n + 1}]',
    ].join('\n\n')}\n';

/// Footnotes that each cite the next twice: expanded, 2^[n] references.
String dag(int n) =>
    '[^0]\n\n${[
      for (var k = 0; k < n; k++) '[^$k]: [^${k + 1}] [^${k + 1}]',
    ].join('\n\n')}\n\n[^$n]: end\n';

int steps(String text) {
  final before = ops.footnoteSteps;
  final blocks = parse(text);
  expect(blocks.last, isA<MdFootnoteSection>());
  return ops.footnoteSteps - before;
}

void main() {
  group('footnotes', () {
    test('a reference and its definition: the footnotes are a section after '
        'the blocks, numbered by their first reference', () {
      final blocks = parse(footnoteDocument);
      expect(blocks, hasLength(3));
      expect(blocks[0], isA<MdParagraph>());
      expect(textOf(blocks[1]), 'After the definitions.');
      final section = sectionOf(blocks);
      expect(
        [for (final e in section.entries) (e.label, e.number)],
        [
          ('1', 1),
          ('second', 2),
        ],
      );
      expect(section.entries[0].children, hasLength(2));
      expect(
        section.entries[0].children.first,
        const MdParagraph([
          MdText('The first note,'),
          MdSoftBreak(),
          MdText('over two lines.'),
        ]),
      );
      expect((blocks[0] as MdParagraph).children[1], const MdFootnoteRef('1'));
    });

    test('a reference with no definition stays text of its own, and a '
        'definition nobody refers to is not shown', () {
      final blocks = parse('A[^x] and B[^y].\n\n[^y]: why\n\n[^z]: unused\n');
      expect(sectionOf(blocks).entries.map((e) => e.label), ['y']);
      expect(
        (blocks.first as MdParagraph).children,
        contains(
          const MdFootnoteRef('x'),
        ),
      );
    });

    test('without the extension the same text is as it was: no reference, '
        'a link definition', () {
      for (final syntax in [null, MarkdownSyntax.github]) {
        final blocks = parseMarkdown('A[^1].\n\n[^1]: note\n', syntax);
        expect(blocks, hasLength(1));
        expect((blocks.single as MdParagraph).children, [
          const MdText('A'),
          const MdReference(
            '^1',
            [MdText('^1')],
            kind: MdReferenceKind.shortcut,
          ),
          const MdText('.'),
        ]);
      }
    });

    test('a definition inside a footnote, a quote or a list is text, not a '
        'footnote nor a link definition', () {
      final blocks = parse(
        'A[^1] [^q] [^l]\n\n'
        '[^1]: body\n    [^q]: inner\n\n'
        '> [^q]: in a quote\n\n'
        '- [^l]: in an item\n',
      );
      final entries = sectionOf(blocks).entries;
      expect(entries.map((e) => e.label), ['1']);
      expect((entries.single.children.single as MdParagraph).children, const [
        MdText('body'),
        MdSoftBreak(),
        MdFootnoteRef('q'),
        MdText(': inner'),
      ]);
      expect(
        textOf((blocks[1] as MdBlockQuote).children.single),
        '${const MdFootnoteRef('q')}: in a quote',
      );
      expect(
        textOf((blocks[2] as MdList).items.single.children.single),
        '${const MdFootnoteRef('l')}: in an item',
      );
    });

    test('a definition does not interrupt a paragraph, and one after it '
        'does not need a blank line', () {
      final blocks = parse(
        'A[^1][^2]\n[^1]: not yet\n\n[^2]: two\n[^1]: one\n',
      );
      expect(textOf(blocks.first), startsWith('A'));
      expect(blocks.first, isA<MdParagraph>());
      final entries = sectionOf(blocks).entries;
      expect(entries.map((e) => e.label), ['1', '2']);
      expect(textOf(entries.first.children.single), 'one');
    });

    test('a footnote holds blocks to maxNesting, itself counted', () {
      final text = 'A[^1]\n\n[^1]: ${'> ' * 40}deep\n';
      var depth = 0;
      var block = sectionOf(parse(text)).entries.single.children.single;
      while (block is MdBlockQuote) {
        depth++;
        block = block.children.single;
      }
      expect(depth, maxNesting - 1);
    });

    test('numbering is by the first reference, those of the blocks before '
        'those inside a footnote', () {
      final blocks = parse(
        '[^a]: cites [^c]\n\n[^b]: plain\n\n[^c]: plain\n\n'
        'then [^b] and [^a]\n',
      );
      expect(
        [for (final e in sectionOf(blocks).entries) '${e.number}${e.label}'],
        ['1b', '2a', '3c'],
      );
    });

    test('a cycle of ten thousand footnotes is numbered in time linear in '
        'its size, counted in steps and not seconds', () {
      final small = steps(cycle(1000));
      final large = steps(cycle(10000));
      expect(large, lessThan(small * 11));
      expect(large, lessThan(10000 * 12));
      expect(sectionOf(parse(cycle(10000))).entries, hasLength(10000));
    });

    test('footnotes that cite the next twice, ten thousand deep, are '
        'numbered once each', () {
      final small = steps(dag(1000));
      final large = steps(dag(10000));
      expect(large, lessThan(small * 11));
      expect(large, lessThan(10000 * 20));
      expect(sectionOf(parse(dag(10000))).entries, hasLength(10001));
    });

    test('a footnote that cites itself is shown once', () {
      final entries = sectionOf(parse('[^a]\n\n[^a]: me [^a]\n')).entries;
      expect(entries, hasLength(1));
    });

    test('streamed in two pieces split anywhere, or a character at a time, '
        'the document parses whole', () {
      parity(footnoteDocument, extended);
    });

    test('streamed, the footnotes are out of the blocks: a map that is '
        'the very one it was until a definition changes', () {
      final stream = MarkdownStream('', SettlePolicy.block, extended)
        ..add('Text[^1].\n\n[^1]: one\n\nMore.\n\n');
      final map = stream.footnotes;
      final revision = stream.footnotesRevision;
      expect(map.keys, ['1']);
      expect(stream.blocks, hasLength(2));
      stream.add('Another paragraph, and more.\n\n');
      expect(identical(stream.footnotes, map), isTrue);
      expect(stream.footnotesRevision, revision);
      expect(stream.delta.footnotesRevision, revision);
      stream.add('[^2]: two\n\n');
      expect(stream.footnotes.keys.toSet(), {'1', '2'});
      expect(stream.footnotesRevision, greaterThan(revision));
      // a definition that goes on changes the footnote, not the blocks
      final now = stream.footnotesRevision;
      stream.add('[^3]: three');
      final first = stream.footnotesRevision;
      expect(first, greaterThan(now));
      stream.add(' and more');
      expect(stream.footnotesRevision, greaterThan(first));
    });

    test('close adds a section of the footnotes as a block of its own, the '
        'blocks settled before it staying the very ones', () {
      final stream = MarkdownStream('', SettlePolicy.block, extended)
        ..add('One[^1] and two[^2].\n\nAnother.\n\n[^1]: a\n\n[^2]: b\n\nLast');
      final given = stream.takeSettled();
      // the paragraphs are given at once, with no wait for the footnotes
      expect(given.map(textOf), [
        'One${const MdFootnoteRef('1')} and two${const MdFootnoteRef('2')}.',
        'Another.',
      ]);
      final blocks = [...stream.blocks];
      expect(blocks.any((b) => b is MdFootnoteSection), isFalse);
      stream.close();
      final settled = stream.takeSettled();
      expect(settled.map((b) => b.runtimeType.toString()), [
        'MdParagraph',
        'MdFootnoteSection',
      ]);
      expect(stream.blocks, hasLength(blocks.length + 1));
      for (var k = 0; k < blocks.length; k++) {
        expect(identical(stream.blocks[k], blocks[k]), isTrue);
      }
      expect(stream.blocks.last, isA<MdFootnoteSection>());
      expect(
        stream.delta.dirtyBlockIds,
        contains(blocks.length),
        reason: 'the section is a new block',
      );
    });

    test('a stream with no footnote refers to none: no section is added', () {
      final stream = MarkdownStream(
        'Text.\n\n[^1]: unused',
        SettlePolicy.block,
        extended,
      )..close();
      expect(stream.blocks.whereType<MdFootnoteSection>(), isEmpty);
    });
  });

  group('definition lists', () {
    test('a term and its definitions, blank lines allowed between the '
        'definitions of a list that is open', () {
      final blocks = parse(definitionDocument);
      expect(blocks.map((b) => b.runtimeType.toString()), [
        'MdParagraph',
        'MdDefinitionList',
        'MdParagraph',
      ]);
      final items = (blocks[1] as MdDefinitionList).items;
      expect(items, hasLength(2), reason: 'the terms are one list');
      final first = items.first;
      expect(first.term, [
        const MdText('Term '),
        const MdEmphasis([MdText('one')]),
      ]);
      expect(first.definitions.map((d) => textOf(d.single)), [
        'First definition',
        'Second definition',
        'Third, after a blank line',
      ]);
      final second = items.last;
      expect(second.term, [const MdText('Term two')]);
      expect(second.definitions.single, hasLength(2));
    });

    test('the trigger is tight: a blank line settles the paragraph, and a '
        'colon after it is text (unlike PHP Markdown Extra and Pandoc)', () {
      final blocks = parse('Term\n\n: Definition\n');
      expect(blocks.map(textOf), ['Term', ': Definition']);
      final stream = MarkdownStream('Term\n\n', SettlePolicy.block, extended);
      expect(stream.takeSettled().map(textOf), ['Term']);
    });

    test('the last line of a paragraph is the term, the lines before it a '
        'paragraph of their own', () {
      final blocks = parse('Some text\nover lines\nTerm\n: Def\n');
      expect(textOf(blocks[0]), 'Some text${const MdSoftBreak()}over lines');
      expect((blocks[1] as MdDefinitionList).items.single.term, [
        const MdText('Term'),
      ]);
    });

    test('an unfinished Term and a colon rolls back with the tail: it is '
        'the paragraph until the colon is followed by a space and text', () {
      for (final tail in [':', ': ', ':x', ':  ']) {
        final stream = MarkdownStream(
          'Term\n$tail',
          SettlePolicy.block,
          extended,
        );
        expect(stream.blocks, hasLength(1), reason: tail);
        expect(stream.blocks.single, isA<MdParagraph>(), reason: tail);
      }
      final stream = MarkdownStream('Term\n: ', SettlePolicy.block, extended);
      final before = stream.blocks;
      stream.add('D');
      expect(stream.blocks.single, isA<MdDefinitionList>());
      expect(before.single, isA<MdParagraph>());
      stream.add('\nnot a colon');
      expect(
        (stream.blocks.single as MdDefinitionList)
            .items
            .single
            .definitions
            .single
            .single,
        isA<MdParagraph>(),
      );
      // the same text whole
      expect(
        parse('Term\n: D\nnot a colon').single,
        stream.blocks.single,
      );
    });

    test('a term after a list, a text between them, or a term of more than '
        'one line, starts a list of its own', () {
      expect(
        parse('A\n: a\n\nB\n: b\n\nC\n: c\n').single,
        isA<MdDefinitionList>().having((l) => l.items, 'items', hasLength(3)),
      );
      expect(
        parse('A\n: a\n\nText\n\nB\n: b\n').map((b) => b.runtimeType),
        [MdDefinitionList, MdParagraph, MdDefinitionList],
      );
      expect(
        parse('A\n: a\n\nText\nB\n: b\n').map((b) => b.runtimeType),
        [MdDefinitionList, MdParagraph, MdDefinitionList],
      );
      // in a quote the terms of a list are those it has
      final quote = parse('> A\n> : a\n>\n> B\n> : b\n').single;
      expect(quote, isA<MdBlockQuote>());
    });

    test('a list that a term may join is settled when it is known that none '
        'does, and the list is the one it is whole', () {
      final stream = MarkdownStream(
        'A\n: a\n\nB\n',
        SettlePolicy.block,
        extended,
      );
      // B may be a term: the list is not given yet
      expect(stream.settled, 0);
      expect(stream.blocks, hasLength(2));
      stream.add(': b\n\nC\n');
      expect(stream.settled, 0);
      expect(stream.blocks, hasLength(2));
      expect((stream.blocks.first as MdDefinitionList).items, hasLength(2));
      // a blank line settles C as a paragraph, and the list with it
      stream.add('\nD\n');
      expect(stream.settled, 2);
      expect(stream.takeSettled(), hasLength(2));
      parity('A\n: a\n\nB\n: b\n\nC\n\nD\n: d\n: e\n\nE\n: f\n', extended);
      parity(definitionDocument, extended);
    });

    test('a glossary streamed in costs what the piece adds, not the terms '
        'it already has: the same on average at four times the length', () {
      String glossary(int n) => [
        for (var k = 0; k < n; k++)
          'Term $k\n: The definition of *term $k*, going on a little.\n',
      ].join('\n');
      double mean(int terms) {
        final text = glossary(terms);
        final stream = MarkdownStream('', SettlePolicy.block, extended);
        var total = 0;
        var pieces = 0;
        for (var at = 0; at < text.length; at += 7) {
          final end = at + 7 < text.length ? at + 7 : text.length;
          final before = _read();
          stream
            ..add(text.substring(at, end))
            ..blocks;
          final after = _read();
          total += [
            for (var k = 0; k < after.length; k++) after[k] - before[k],
          ].fold(0, (a, b) => a + b);
          pieces++;
        }
        expect(
          (stream.blocks.single as MdDefinitionList).items,
          hasLength(terms),
        );
        return total / pieces;
      }

      final small = mean(150);
      final large = mean(600);
      printOnFailure('mean $small and $large');
      expect(large, lessThan(small * 1.25 + 1));
    });

    test('the definitions count in maxNesting, as quotes and items do', () {
      final lines = [
        for (var k = 0; k < 40; k++) '${'  ' * k}: d$k',
      ];
      var depth = 0;
      var block = parse('Term\n${lines.join('\n')}\n').first;
      while (block is MdDefinitionList) {
        depth++;
        block = block.items.single.definitions.single.first;
      }
      expect(depth, lessThanOrEqualTo(maxNesting));
      expect(depth, greaterThan(1));
    });

    test('without the extension the same text is a paragraph', () {
      final blocks = parseMarkdown('Term\n: Def\n', MarkdownSyntax.github);
      expect(blocks.single, isA<MdParagraph>());
    });

    test('streamed in two pieces split anywhere, or a character at a time, '
        'the document parses whole', () {
      parity(definitionDocument, extended);
    });
  });

  group('a footnote that streams in', () {
    /// A footnote of [n] paragraphs, a quote among them, and the text
    /// after it.
    String body(int n) {
      const paragraph =
          '    Paragraph of the footnote, with *emphasis* and a '
          '`code span`, going on a while.\n';
      return 'Text[^1].\n\n[^1]: First paragraph.\n\n'
          '${List.filled(n, paragraph).join('\n')}\nAfter.\n';
    }

    /// What each piece of [text] costs: the elements compared, the items
    /// visited, the units parsed and joined, as the stream is read after
    /// it.
    List<int> costs(String text) {
      final stream = MarkdownStream('', SettlePolicy.block, extended);
      final out = <int>[];
      for (var at = 0; at < text.length; at += 7) {
        final end = at + 7 < text.length ? at + 7 : text.length;
        final before = _read();
        stream
          ..add(text.substring(at, end))
          ..blocks
          ..footnotes;
        final after = _read();
        out.add(
          [
            for (var k = 0; k < after.length; k++) after[k] - before[k],
          ].fold(0, (a, b) => a + b),
        );
      }
      return out;
    }

    double mean(List<int> list) => list.reduce((a, b) => a + b) / list.length;

    test('costs what the piece adds, not the paragraphs it already has: the '
        'same on average at four times the length', () {
      final small = costs(body(150));
      final large = costs(body(600));
      printOnFailure('mean ${mean(small)} and ${mean(large)}');
      expect(mean(large), lessThan(mean(small) * 1.25 + 1));
    });

    test('and is the footnote it is whole, split anywhere', () {
      parity(
        '[^1]: One.\n\n    Two *x*.\n\n    > Three\n    > over lines\n\n'
        '    - four\n    - five\n\nOut.\n\nText[^1].\n',
        extended,
      );
    });
  });

  group('the cost of the extensions', () {
    const plain = '''
# A title

Some *text*, `code` and a [link](https://a.dev), going on for a line or two
so that the paragraph is parsed in pieces[^1] and a [ref] too.

- one
- two

> a quote

[ref]: https://x.dev
''';

    test('off, the operations and probes are those of the syntax-less '
        'parse, whatever the text has', () {
      final before = ops.syntaxProbes;
      final base = operations(footnoteDocument + definitionDocument, null);
      final probes = ops.syntaxProbes;
      expect(probes, before);
      expect(
        operations(footnoteDocument + definitionDocument, MarkdownSyntax.gfm),
        base,
      );
      expect(
        operations(
          footnoteDocument + definitionDocument,
          MarkdownSyntax.github,
        ),
        base,
      );
      expect(ops.syntaxProbes, probes);
    });

    test('on, a document with neither takes the same steps, and looks '
        'at a line only where it starts with the trigger', () {
      // the nodes compared (index 1) are those of a paragraph's runs of
      // text, which a footnote reference cuts: the other counts are the same
      List<int> steps(List<int> counts) => [
        for (var k = 0; k < counts.length; k++)
          if (k != 1) counts[k],
      ];
      final base = operations(plain, null);
      expect(steps(operations(plain, extended)), steps(base));
      final stream = ops.syntaxProbes;
      operations('Plain text.\n\nMore plain text.\n', extended);
      expect(ops.syntaxProbes, stream);
    });
  });

  group('rendering', () {
    List<String> lines(String markdown, {int width = 24}) => [
      for (final line in markdownLines(
        TextSegmenter(),
        markdown,
        width,
        syntax: extended,
      ))
        line.map((s) => s.text).join(),
    ];

    test('a definition list: the term, its definitions in two columns', () {
      expect(
        lines('Term\n: One two three four five six seven\n: Other\n'),
        ['Term', '  One two three four', '  five six seven', '  Other'],
      );
    });

    test('the footnotes: a rule, then each after its number, and the '
        'references show the numbers', () {
      expect(
        lines(
          'A[^1] B[^note]\n\n[^1]: first\n\n[^note]: second one\n',
          width: 14,
        ),
        [
          'A[1] B[2]',
          '',
          '──────────────',
          '',
          '[1] first',
          '[2] second one',
        ],
      );
    });

    test('the number is that of the first reference, not of the '
        'definition, and one reference to a footnote of the document that '
        'is not defined stays the text it is', () {
      expect(
        lines(
          'B[^b] A[^a] C[^c] B[^b]\n\n[^a]: first\n\n[^b]: second\n',
          width: 30,
        ),
        [
          'B[1] A[2] C[^c] B[1]',
          '',
          '──────────────────────────────',
          '',
          '[1] second',
          '[2] first',
        ],
      );
    });

    test('a document that refers to no footnote it defines has no section, '
        'and its references are the text they are', () {
      expect(lines('A[^x] and [^y].\n\n[^z]: unused\n'), [
        'A[^x] and [^y].',
      ]);
    });

    group('references of a document whose footnotes are not there yet', () {
      List<Span> spansOf(bool optimistic) {
        final stream = MarkdownStream(
          'A[^1] and B[^2].',
          SettlePolicy.block,
          extended,
        );
        final theme = MarkdownTheme.from(
          const ThemeData.terminal(Brightness.dark),
        );
        return markdownBlocksToLines(
          TextSegmenter(),
          stream.blocks,
          40,
          options: MarkdownRenderOptions(
            theme: theme,
            optimisticFootnotes: optimistic,
          ),
        ).single;
      }

      test('are the text they are, or with optimisticFootnotes the badge '
          'of a link', () {
        final plain = spansOf(false);
        expect(plain.map((s) => s.text).join(), 'A[^1] and B[^2].');
        expect(plain.length, 1, reason: 'one run of one style');
        final badges = spansOf(true);
        expect(badges.map((s) => s.text).join(), 'A[^1] and B[^2].');
        expect(
          [
            for (final s in badges)
              if (s.text.startsWith('[^')) s.text,
          ],
          ['[^1]', '[^2]'],
        );
        final link = MarkdownTheme.from(
          const ThemeData.terminal(Brightness.dark),
        ).link;
        for (final s in badges.where((s) => s.text.startsWith('[^'))) {
          expect(s.style, link);
        }
      });

      test('and the option is what two options are compared by', () {
        final theme = MarkdownTheme.from(
          const ThemeData.terminal(Brightness.dark),
        );
        expect(
          MarkdownRenderOptions(theme: theme, optimisticFootnotes: true),
          isNot(MarkdownRenderOptions(theme: theme)),
        );
        expect(
          MarkdownRenderOptions(theme: theme, optimisticFootnotes: true),
          MarkdownRenderOptions(theme: theme, optimisticFootnotes: true),
        );
      });
    });

    testTwk('the view shows a definition list and, once the stream is '
        'closed, the footnotes', (t) async {
      final stream = MarkdownStream('', SettlePolicy.block, extended);
      await t.pumpWidget(
        MarkdownView.stream(stream),
        size: (20, 10),
      );
      stream.add('Term\n: Definition\n\nNote[^a].\n\n[^a]: Body\n');
      await t.pump();
      expect(t.lines.take(4).map((l) => l.trimRight()), [
        'Term',
        '  Definition',
        '',
        'Note[^a].',
      ]);
      stream.close();
      await t.pump();
      // the reference is the number the footnote has now
      expect(t.lines.take(8).map((l) => l.trimRight()), [
        'Term',
        '  Definition',
        '',
        'Note[1].',
        '',
        '────────────────────',
        '',
        '[1] Body',
      ]);
    });

    testTwk('a text with footnotes is shown whole, footnotes included', (
      t,
    ) async {
      await t.pumpWidget(
        MarkdownView('Note[^a].\n\n[^a]: Body\n', syntax: extended),
        size: (20, 6),
      );
      expect(t.lines.take(5).map((l) => l.trimRight()), [
        'Note[1].',
        '',
        '────────────────────',
        '',
        '[1] Body',
      ]);
    });
  });
}
