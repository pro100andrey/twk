// Passes that were quadratic in the length of the text, held to being linear
// by sizes the quadratic code could not finish within the test timeout (tens
// of seconds to minutes): no clock is read.
import 'package:test/test.dart';
import 'package:twk_rich/src/markdown/inlines.dart' show parsedUnits;
import 'package:twk_rich/twk_rich.dart';

/// Runs [body], which the quadratic code took a minute or more over (a pass
/// that no timeout of the test stops: it does not return to the event
/// loop), and fails if it took [seconds]: the linear code takes under one.
/// The one place real time is what is measured, and with a bound that
/// is fifty times what it needs.
void within(int seconds, void Function() body) {
  final watch = Stopwatch()..start();
  body();
  expect(
    watch.elapsed,
    lessThan(Duration(seconds: seconds)),
    reason: 'a pass that is quadratic in the length of its text',
  );
}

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

  group('indented code', () {
    test('long runs of blank lines inside it cost one scan each', () {
      // twenty thousand took eight seconds, and the expression gives up
      // before a hundred thousand: several, so that the square is seen
      const n = 20000;
      const blocks = 8;
      final source = '    a\n${'\n' * n}    b\n\ntext\n\n' * blocks;
      late List<MdBlock> parsed;
      within(20, () => parsed = parseMarkdown(source));
      expect(parsed, hasLength(blocks * 2));
      expect((parsed.first as MdCodeBlock).code, 'a\n${'\n' * n}b\n');
    });

    test('blank lines at its end are one line feed', () {
      for (final (source, code) in [
        ('    a\n\n\n', 'a\n'),
        ('    a\n  \n\n', 'a\n'),
        ('    a\n\n    b\n\n', 'a\n\nb\n'),
        ('    a\n      \n    b\n', 'a\n  \nb\n'),
      ]) {
        expect(
          (parseMarkdown(source).first as MdCodeBlock).code,
          code,
          reason: source,
        );
      }
    });
  });

  group('extended autolinks', () {
    test('a domain that fails is not scanned again from each start', () {
      // the last two labels of each have an underscore: no link, and each
      // `www.` scanned to the end of the text
      for (final unit in ['www.a_', 'www.a_.b', 'www_.a.b ', 'www.a-b_c']) {
        late List<MdBlock> parsed;
        within(20, () => parsed = parseMarkdown(unit * 20000));
        final paragraph = parsed.single as MdParagraph;
        expect(paragraph.children.whereType<MdLink>(), isEmpty, reason: unit);
      }
    });

    test('links are still found where the labels allow them', () {
      expect(
        (parseMarkdown('www.a_ www.b.c www.d_.e_ www.f.g_ www.h.i').single
                as MdParagraph)
            .children
            .whereType<MdLink>()
            .map((link) => link.destination),
        ['http://www.b.c', 'http://www.h.i'],
      );
      for (final source in [
        'www.a_.b.c',
        'www.x_y.c_d.e_f',
        'www.a.b_ www.c.d',
      ]) {
        final links = (parseMarkdown(source).single as MdParagraph).children
            .whereType<MdLink>();
        // as a start of its own, each is read as it would be alone
        final alone = [
          for (final part in source.split(' '))
            ...(parseMarkdown(part).single as MdParagraph).children
                .whereType<MdLink>(),
        ];
        expect(links, alone, reason: source);
      }
    });
  });

  group('code spans', () {
    test(
      'openers of every length of backtick run, none closed, are linear',
      () {
        final text = StringBuffer();
        for (var k = 1; k <= 7000; k++) {
          text
            ..write('`' * k)
            ..write(' ');
        }
        late List<MdBlock> parsed;
        within(20, () => parsed = parseMarkdown('$text'));
        final paragraph = parsed.single as MdParagraph;
        expect(paragraph.children.whereType<MdCode>(), isEmpty);
      },
    );

    test('a span closes by the first run of its length', () {
      for (final (source, codes) in [
        ('`a` ``b`` ```c```', ['a', 'b', 'c']),
        ('`` a ` b `` `c', ['a ` b']),
        ('``a` `b ``c``', ['a` `b ']),
        ('`a``b`c`', ['a``b']),
      ]) {
        final paragraph = parseMarkdown(source).single as MdParagraph;
        expect(
          [
            for (final code in paragraph.children.whereType<MdCode>())
              code.code,
          ],
          codes,
          reason: source,
        );
      }
    });
  });

  group('emphasis around a shortcut reference', () {
    test('openers before it are not walked for each one', () {
      const n = 200000;
      for (final shape in ['*a ', '_a ', '*a_ ']) {
        late List<MdBlock> parsed;
        within(20, () => parsed = parseMarkdown('${shape * n}${'[x_ ] ' * n}'));
        final paragraph = parsed.single as MdParagraph;
        expect(paragraph.children, isNotEmpty);
      }
    });
  });

  group('streamed paragraphs', () {
    /// The code units parsed for [text] added [piece] at a time, read after
    /// each, and the blocks at the end.
    (int, List<MdBlock>) streamed(String text, int piece) {
      final stream = MarkdownStream();
      final before = parsedUnits;
      for (var i = 0; i < text.length; i += piece) {
        stream
          ..add(
            text.substring(
              i,
              i + piece > text.length ? text.length : i + piece,
            ),
          )
          ..blocks;
      }
      return (parsedUnits - before, stream.blocks);
    }

    test('after an unclosed [ each piece parses what it adds', () {
      final text = '[ ${'word ' * 20000}';
      final (parsed, blocks) = streamed(text, 5);
      expect(parsed, lessThan(text.length * 3));
      expect(blocks, parseMarkdown(text));
    });

    test('an unclosed [ that comes later, or again, is resumed too', () {
      for (final head in ['a ', 'a *b* ', '[x](y) ', '[a] ', 'a\n']) {
        final text = '$head[ ${'word ' * 10000}';
        final (parsed, blocks) = streamed(text, 5);
        expect(parsed, lessThan(text.length * 4), reason: head);
        expect(blocks, parseMarkdown(text), reason: head);
      }
    });

    test('the unclosed [ is closed by what comes after the cut', () {
      for (final tail in [
        '](u) x',
        '] x',
        '][r] x',
        '[]',
        '*e* ](u) x',
        '](u "t") *x* [y]',
        '\n](u)',
        ' ![i](j) ]x',
      ]) {
        final text = '[ ${'word ' * 20}$tail';
        for (final piece in [1, 2, 3, 7, 40]) {
          final (_, blocks) = streamed(text, piece);
          expect(blocks, parseMarkdown(text), reason: '$tail by $piece');
        }
      }
    });

    test("a list item's first paragraph and the open one do not share", () {
      for (final head in [
        '- [x] short\n\n  ',
        '- short\n\n  ',
        '1. a\n\n   ',
      ]) {
        final text = '$head${'word ' * 10000}';
        final (parsed, blocks) = streamed(text, 5);
        expect(parsed, lessThan(text.length * 3), reason: head);
        expect(blocks, parseMarkdown(text), reason: head);
      }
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
