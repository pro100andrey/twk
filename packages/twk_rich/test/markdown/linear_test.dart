// Passes that were quadratic in the length of the text, held to being linear
// by sizes the quadratic code could not finish within the test timeout (tens
// of seconds to minutes): no clock is read.
import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';

void main() {
  group('ATX heading closing sequence', () {
    test('is stripped as the spec has it', () {
      for (final (source, text) in [
        ('# foo #', 'foo'),
        ('# foo ##   ', 'foo'),
        ('# foo\t#\t', 'foo'),
        ('#   foo  \t #', 'foo'),
        ('# foo#', 'foo#'),
        ('# foo #x', 'foo #x'),
        ('# foo ### b', 'foo ### b'),
        ('# a # #', 'a #'),
      ]) {
        final heading = parseMarkdown(source).single as MdHeading;
        expect(heading.children, [MdText(text)], reason: source);
      }
      for (final source in ['## ##', '# #', '#\t#  ', '# ']) {
        final heading = parseMarkdown(source).single as MdHeading;
        expect(heading.children, isEmpty, reason: source);
      }
    });

    test('a long run of blanks before text costs one scan', () {
      final blocks = parseMarkdown('# a${' ' * 400000}x');
      expect((blocks.single as MdHeading).children, [
        MdText('a${' ' * 400000}x'),
      ]);
      final tabs = parseMarkdown('# a${'\t' * 400000}x');
      expect((tabs.single as MdHeading).children, [
        MdText('a${'\t' * 400000}x'),
      ]);
    });
  });

  group('brackets', () {
    test('a link deactivates the brackets before it once', () {
      const n = 300000;
      final blocks = parseMarkdown('${'[' * n}${'[a](b)' * (n ~/ 3)}');
      final paragraph = blocks.single as MdParagraph;
      expect(paragraph.children.whereType<MdLink>(), hasLength(n ~/ 3));
    });

    test('a shortcut reference after an emphasis delimiter is linear', () {
      final blocks = parseMarkdown('*[a]' * 300000);
      expect(blocks, hasLength(1));
    });
  });

  group('fenced code', () {
    test('streamed a line at a time reads back whole', () {
      final stream = MarkdownStream()..add('```\n');
      final expected = StringBuffer();
      for (var i = 0; i < 3000; i++) {
        final line = 'line $i\n';
        stream.add(line);
        expected.write(line);
        if (i % 500 == 0) {
          expect((stream.blocks.single as MdCodeBlock).code, '$expected');
        }
      }
      expect((stream.blocks.single as MdCodeBlock).code, '$expected');
    });
  });
}
