// Mathematics: `$inline$` by the rules of Pandoc and GitHub, `$$` blocks on
// the streaming machinery of fenced code, and a watermark on the `$` that
// fail, in operations counted.
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk_rich/src/markdown/inlines.dart' as inlines;
import 'package:twk_rich/src/markdown/streamed.dart' as ops;
import 'package:twk_rich/src/markdown/streamed.dart' show SharedList;
import 'package:twk_rich/twk_rich.dart';

final math = MarkdownSyntax(
  extensions: const {MdExtension.math},
);

/// The latex of each formula among the inlines of the paragraph [text].
List<String> formulas(String text, [MarkdownSyntax? syntax]) {
  final blocks = parseMarkdown(text, syntax ?? math);
  final paragraph = blocks.first as MdParagraph;
  return [
    for (final inline in paragraph.children)
      if (inline is MdMathInline) inline.latex,
  ];
}

/// Every split of [text] in two and every prefix a character at a time
/// parse as the text whole.
void parity(String text, MarkdownSyntax syntax) {
  final whole = parseMarkdown(text, syntax);
  for (var at = 0; at <= text.length; at++) {
    final stream =
        MarkdownStream(
            text.substring(0, at),
            SettlePolicy.block,
            syntax,
          )
          ..blocks
          ..add(text.substring(at));
    expect(stream.blocks, whole, reason: 'split at $at of ${jsonEncode(text)}');
  }
  final stream = MarkdownStream('', SettlePolicy.block, syntax);
  for (var k = 0; k < text.length; k++) {
    stream.add(text[k]);
    final prefix = text.substring(0, k + 1);
    expect(
      stream.blocks,
      parseMarkdown(prefix, syntax),
      reason: 'prefix ${jsonEncode(prefix)}',
    );
  }
}

void main() {
  group('inline math', () {
    // text, the formulas it has: the rules of Pandoc and GitHub
    const table = <(String, List<String>)>[
      (r'$x$', ['x']),
      (r'a $x+y$ b', ['x+y']),
      (r'$ x$', <String>[]), // a space after the opener
      (r'$x $', <String>[]), // a space before the closer
      (r'$5 and $10', <String>[]), // `$5 ... $10` is no formula
      (r'it costs $5, or $10 today', <String>[]),
      (r'$x$5', <String>[]), // a digit after the closer
      (r'$x$ 5', ['x']),
      (r'$x$.', ['x']),
      (r'($x$)', ['x']),
      (r'$$x$$', ['x']), // double dollars, inline
      (r'$$ x$$', <String>[]),
      (r'$$x $$', <String>[]),
      (r'$$x$$7', <String>[]),
      (r'$$$x$$$', <String>[]), // three are text
      (r'$', <String>[]),
      (r'a $$', <String>[]),
      (r'\$x$', <String>[]), // an escaped opener
      (r'$x\$', <String>[]), // an escaped closer
      (r'$a*b*c$ and *d*', ['a*b*c']), // what is inside is literal
      ('\$a\nb\$', ['a\nb']), // over a line end
      (r'$a$ and $b$', ['a', 'b']),
      (r'$a $b$', [r'a $b']),
      (r'$x$ $y', ['x']),
      (r'`$x$`', <String>[]), // inside a code span
    ];

    for (final (text, expected) in table) {
      test('${jsonEncode(text)} has ${jsonEncode(expected)}', () {
        expect(formulas(text), expected);
      });
    }

    test('without the extension a dollar is text', () {
      for (final syntax in [null, MarkdownSyntax.github]) {
        expect(
          (parseMarkdown(r'a $x$ b', syntax).first as MdParagraph).children,
          const [MdText(r'a $x$ b')],
        );
      }
    });

    test('a formula is text in the stream until its closer comes', () {
      final stream = MarkdownStream(r'a $x+y', SettlePolicy.block, math);
      expect((stream.blocks.single as MdParagraph).children, const [
        MdText(r'a $x+y'),
      ]);
      stream.add(r'$');
      expect((stream.blocks.single as MdParagraph).children, const [
        MdText('a '),
        MdMathInline('x+y'),
      ]);
    });

    test('streamed at any split, a paragraph is as it parses whole', () {
      parity(r'Cost $5 or $10, then $x^2$ and $$y$$, last $z', math);
      parity('a \$b\nc\$ *d* \$e', math);
    });

    test('a long paragraph of dollars costs steps linear in its length', () {
      int steps(String text) {
        final before = ops.mathSteps;
        parseMarkdown(text, math);
        return ops.mathSteps - before;
      }

      for (final unit in [r'$a ', r'$5 ', r'$a$b ', r'$$a ']) {
        final small = steps(unit * 2000);
        final large = steps(unit * 4000);
        expect(small, greaterThan(0), reason: unit);
        expect(large, lessThanOrEqualTo(small * 2 + 16), reason: unit);
      }
    });

    test('an unmatched dollar streamed in pieces: a piece costs what it '
        'adds, the same on average at four times the length', () {
      for (final head in [r'A paragraph $with an opener and ', r'Then $$a ']) {
        double mean(int words) {
          final text = head + 'plain *words* [here](u) ' * words;
          final stream = MarkdownStream('', SettlePolicy.block, math);
          var total = 0;
          var pieces = 0;
          for (var at = 0; at < text.length; at += 7) {
            final end = at + 7 < text.length ? at + 7 : text.length;
            final steps = ops.mathSteps;
            final parsed = inlines.parsedUnits;
            final joined = ops.joinedUnits;
            stream
              ..add(text.substring(at, end))
              ..blocks;
            total +=
                ops.mathSteps -
                steps +
                inlines.parsedUnits -
                parsed +
                ops.joinedUnits -
                joined;
            pieces++;
          }
          return total / pieces;
        }

        final small = mean(150);
        final large = mean(600);
        printOnFailure('$head: mean $small and $large');
        expect(large, lessThan(small * 1.25 + 1), reason: head);
      }
    });

    test('a closer that comes late, after text of every kind, makes the '
        'formula the whole has, at every split', () {
      parity(r'a $x *b* [c](d) e f g `h` ' * 3 + r'$ and *more* $y$ end', math);
      parity(r'a $$x *b* $ [c](d) e f g $$ h $ i $', math);
      parity('a \$b\nc *d* \$e\nf', math);
    });

    test('and pieces of any size, over a text built of the tokens that '
        'matter, parse as the text whole', () {
      const tokens = [
        r'$', r'$$', r'$$$', 'a ', 'b', ' ', '5', r'\', '*', '_', '[', '](u)',
        '\n', '`', '**', '~~', '<', '&amp;', 'é', //
      ];
      var seed = 7;
      int next(int n) {
        seed = (seed * 1103515245 + 12345) & 0x7fffffff;
        return (seed >> 8) % n;
      }

      for (var round = 0; round < 120; round++) {
        final count = 6 + next(120);
        final text = [
          for (var k = 0; k < count; k++) tokens[next(tokens.length)],
        ].join();
        final fed = MarkdownStream('', SettlePolicy.block, math);
        var from = 0;
        while (from < text.length) {
          final step = 1 + next(6);
          final to = from + step > text.length ? text.length : from + step;
          fed.add(text.substring(from, to));
          from = to;
          expect(
            fed.blocks,
            parseMarkdown(text.substring(0, to), math),
            reason: 'prefix ${jsonEncode(text.substring(0, to))}',
          );
        }
      }
    });

    test('and costs nothing where math is off', () {
      int parsed(MarkdownSyntax? syntax) {
        final before = inlines.parsedUnits;
        parseMarkdown(r'$a ' * 500, syntax);
        return inlines.parsedUnits - before;
      }

      final steps = ops.mathSteps;
      final plain = parsed(null);
      expect(parsed(MarkdownSyntax.github), plain);
      expect(ops.mathSteps, steps);
    });
  });

  group('block math', () {
    List<String> linesOf(String text, [int index = 0]) =>
        (parseMarkdown(text, math)[index] as MdMathBlock).lines;

    test('opens on two dollars alone on its line and closes on another', () {
      expect(linesOf('\$\$\nx = 1\ny = 2\n\$\$\n'), ['x = 1', 'y = 2']);
      expect(linesOf('\$\$  \n\\frac{a}{b}\n\$\$   \n'), [r'\frac{a}{b}']);
      expect(linesOf('   \$\$\nx\n\$\$'), ['x']);
    });

    test('with text after the dollars it is inline math', () {
      final blocks = parseMarkdown('\$\$x\$\$\n', math);
      expect((blocks.single as MdParagraph).children, const [
        MdMathInline('x'),
      ]);
      // a `$$` line after a paragraph opens a block, as a fence does
      expect(
        parseMarkdown('\$\$ x\n\$\$\n', math).map((b) => b.runtimeType),
        [MdParagraph, MdMathBlock],
      );
    });

    test('blank lines are inside, and an unclosed one runs to the end', () {
      expect(linesOf('\$\$\na\n\nb'), ['a', '', 'b']);
      expect(linesOf('\$\$\n'), isEmpty);
    });

    test('inside a quote and a list item, ended with them', () {
      final quote = parseMarkdown('> \$\$\n> x\n\nafter', math);
      expect(
        ((quote.first as MdBlockQuote).children.single as MdMathBlock).lines,
        ['x'],
      );
      expect(quote.last, isA<MdParagraph>());
      final list = parseMarkdown('- \$\$\n  x\n  \$\$\n- b', math);
      final item = (list.single as MdList).items.first;
      expect((item.children.single as MdMathBlock).lines, ['x']);
    });

    test('without the extension the lines are a paragraph', () {
      expect(
        parseMarkdown('\$\$\nx\n\$\$\n', MarkdownSyntax.github).single,
        isA<MdParagraph>(),
      );
    });

    test('streamed at any split, it is the block it is whole', () {
      parity('before\n\n\$\$\nx = 1\n\nx_2\n\$\$\n\nafter \$y\$\n', math);
      parity('> \$\$\n> a\n> \$\$\n\n- \$\$\n  b', math);
      parity('\$\$\nunclosed\n', math);
    });

    test('a long block streamed a line at a time shares its lines', () {
      final stream = MarkdownStream('\$\$\n', SettlePolicy.block, math);
      Object? backing;
      for (var k = 0; k < 1000; k++) {
        stream
          ..add('x = 1\n')
          ..blocks;
        final lines = (stream.blocks.last as MdMathBlock).lines;
        expect(lines, isA<SharedList<String>>());
        backing ??= (lines as SharedList<String>).backing;
        expect((lines as SharedList<String>).backing, same(backing));
        expect(lines.extra.length, lessThanOrEqualTo(1));
      }
      final block = stream.blocks.last as MdMathBlock;
      expect(block.lines, hasLength(1000));
    });
  });
}
