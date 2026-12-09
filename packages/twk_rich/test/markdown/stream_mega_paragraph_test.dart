// An open paragraph of one long line, streamed in small pieces: what a
// piece costs does not grow with the paragraph. The text that came is not
// copied whole for a piece (not for the tail line, the inlines the parser
// keeps before its window, nor those it returns), only held in a few nodes
// that are made one now and then; and what the nodes read as is what the
// whole text parses to, as the rows of a document show.
import 'dart:convert' show jsonEncode;

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/src/markdown/inlines.dart' as inlines;
import 'package:twk_rich/src/markdown/streamed.dart' as ops;
import 'package:twk_rich/twk_rich.dart';

/// The code units a piece of the stream copied, joined and parsed, on
/// average over the pieces from [from] to the end of [text] fed [piece]
/// units at a time.
double costOfLate(String text, {required int piece, required int from}) {
  final stream = MarkdownStream();
  var cost = 0;
  var counted = 0;
  for (var at = 0; at < text.length; at += piece) {
    final copied = ops.copiedUnits;
    final joined = ops.joinedUnits;
    final parsed = inlines.parsedUnits;
    stream
      ..add(text.substring(at, at + piece))
      ..blocks;
    if (at >= from) {
      cost +=
          ops.copiedUnits -
          copied +
          ops.joinedUnits -
          joined +
          inlines.parsedUnits -
          parsed;
      counted++;
    }
  }
  return cost / counted;
}

/// A styled sentence, [n] making it differ.
String sentence(int n) =>
    'word$n and *emphasis $n* with **strong** and `code $n` in a '
    '[link](https://example.dev/$n), an &amp; entity, some text ';

/// A paragraph of one line of [size] units or more.
String longLine(int size) {
  final out = StringBuffer();
  for (var n = 0; out.length < size; n++) {
    out.write(sentence(n));
  }
  return '$out'.substring(0, size);
}

/// The rows [blocks] are drawn as at [width] columns: the text of each run
/// and its style.
List<List<(String, Style)>> rowsOf(List<MdBlock> blocks, int width) => [
  for (final row in markdownBlocksToLines(
    TextSegmenter(),
    blocks,
    width,
    options: MarkdownRenderOptions(
      theme: MarkdownTheme.from(const ThemeData.terminal(Brightness.dark)),
    ),
  ))
    [for (final span in row) (span.text, span.style)],
];

void main() {
  group('an open one-line paragraph', () {
    test('costs a piece what the piece adds, not the paragraph', () {
      const piece = 16;
      final short = costOfLate(longLine(40000), piece: piece, from: 36000);
      final long = costOfLate(longLine(160000), piece: piece, from: 156000);
      // before: three copies of the text, 40000 and 160000 units a piece
      expect(short, lessThan(2000));
      expect(long, lessThan(2000));
      expect(long, lessThan(short * 1.5 + 100));
    });

    test('is what the text parses to whole, at any piece boundary', () {
      final text = longLine(6000);
      final whole = parseMarkdown(text);
      for (final piece in [1, 3, 7, 16, 41]) {
        final stream = MarkdownStream();
        for (var at = 0; at < text.length; at += piece) {
          final end = at + piece < text.length ? at + piece : text.length;
          stream.add(text.substring(at, end));
          if (at % 20 == 0) {
            final prefix = text.substring(0, end);
            expect(stream.blocks, parseMarkdown(prefix), reason: '$piece@$at');
          }
        }
        expect(stream.blocks, whole);
        expect(stream.blocks.single.hashCode, whole.single.hashCode);
      }
    });

    test('is drawn as the whole text is, wrapped as one text, at every '
        'width', () {
      final text = longLine(4000);
      for (final width in [23, 37, 80]) {
        final whole = rowsOf(parseMarkdown(text), width);
        // the words of the rows are the words of the text: none is split
        // where the text of the stream is
        final words = [
          for (final row in whole)
            for (final (run, _) in row) run,
        ].join();
        expect(words.replaceAll(' ', '').length, greaterThan(1500));
        final stream = MarkdownStream();
        for (var at = 0; at < text.length; at += 11) {
          final end = at + 11 < text.length ? at + 11 : text.length;
          stream.add(text.substring(at, end));
          if (at % 330 == 0) {
            expect(
              rowsOf(stream.blocks, width),
              rowsOf(parseMarkdown(text.substring(0, end)), width),
              reason: 'width $width at $end',
            );
          }
        }
        expect(rowsOf(stream.blocks, width), whole);
      }
    });

    group('read from where it stops changing', () {
      // text that goes on a long line, ending in what makes the text after
      // it differ: a bracket, a formula, a code span, an entity, an
      // autolink, a closer that comes late
      final filler = 'filler ' * 30;
      final tails = [
        ' and [an unclosed bracket, then text $filler',
        r' costs $5 and $7, and $x^2$ is a formula ' + filler,
        ' pays \$5 $filler and then x\$ done',
        ' a \$\$ formula $filler \$\$ closed late and \$ alone',
        ' a `code span $filler` closed late',
        ' an &am${filler}p; entity and &#35; too',
        ' see https://example.com/${'a/' * 40} and www.example.org/x too',
        ' a [link $filler](https://example.dev) closed late',
        ' *emphasis $filler* and **strong $filler**',
        ' a ref [ref] and [text][ref] $filler[ref]: after',
        ' a hard  \nbreak and a soft\nbreak $filler\n\nnext',
      ];
      // what the line starts after: every block a paragraph may be in
      final starts = [
        '',
        '> ',
        '- ',
        '1. ',
        '# ',
        '    ',
        'Term\n: ',
        '[a]: https://a.dev\n\n',
        '| a | b |\n|---|---|\n| ',
        '- [ ] ',
        '[ref]: https://r.dev\n\n',
      ];
      final lead = 'long lead text ' * 12;

      for (final syntax in [null, MarkdownSyntax.extended]) {
        test('is what the whole text reads as, '
            '${syntax == null ? 'in CommonMark' : 'with the extensions'}', () {
          var seed = 7;
          int next(int n) {
            seed = (seed * 1103515245 + 12345) & 0x7fffffff;
            return (seed >> 8) % n;
          }

          for (final start in starts) {
            for (final tail in tails) {
              final text = '$start$lead$tail';
              final stream = MarkdownStream('', SettlePolicy.block, syntax);
              var at = 0;
              while (at < text.length) {
                final end = at + 1 + next(37);
                final to = end < text.length ? end : text.length;
                stream.add(text.substring(at, to));
                at = to;
                final whole = MarkdownStream(
                  text.substring(0, to),
                  SettlePolicy.block,
                  syntax,
                );
                expect(
                  stream.blocks,
                  whole.blocks,
                  reason: '${jsonEncode(start)} ${jsonEncode(tail)} at $to',
                );
              }
            }
          }
        });
      }
    });
  });
}
