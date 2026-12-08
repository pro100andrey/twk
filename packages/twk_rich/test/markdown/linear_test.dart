// Passes that were quadratic in the length of the text, held to being linear
// by sizes the quadratic code could not finish within the test timeout (tens
// of seconds to minutes), or by the elements the stream's counters say it
// copied, joined and compared: no clock is read but where `within` says.
import 'package:test/test.dart';
import 'package:twk_rich/src/markdown/inlines.dart'
    show isUnicodePunctuation, isUnicodeWhitespace, parsedUnits;
import 'package:twk_rich/src/markdown/streamed.dart'
    show
        comparedElements,
        copiedElements,
        joinedLines,
        joinedUnits,
        visitedItems;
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

    /// The code units joined for [text] added [piece] at a time, read after
    /// each, the most for one piece, and the blocks at the end.
    (int, int, List<MdBlock>) joinedFor(String text, int piece) {
      final stream = MarkdownStream();
      final before = joinedUnits;
      var most = 0;
      for (var i = 0; i < text.length; i += piece) {
        final at = joinedUnits;
        stream
          ..add(
            text.substring(
              i,
              i + piece > text.length ? text.length : i + piece,
            ),
          )
          ..blocks;
        most = most > joinedUnits - at ? most : joinedUnits - at;
      }
      return (joinedUnits - before, most, stream.blocks);
    }

    test('the text of an open paragraph is not joined whole for each '
        'piece', () {
      final line = '${'word ' * 14}*em* and [a](b) end\n';
      for (final (name, text) in [
        ('a paragraph', line * 1500),
        ('a quote', [for (var i = 0; i < 1500; i++) '> $line'].join()),
        (
          'an item',
          '- first\n\n${[for (var i = 0; i < 1500; i++) '  $line'].join()}',
        ),
        ('one that starts with a link', '[a](b) $line${line * 1500}'),
      ]) {
        final (joined, most, blocks) = joinedFor(text, 5);
        printOnFailure('$name: $joined joined, most for a piece $most');
        // each piece joins the words after its cut, a line or two
        expect(joined, lessThan(text.length * 10), reason: name);
        expect(most, lessThan(600), reason: name);
        expect(blocks, parseMarkdown(text), reason: name);
      }
    });

    test('a paragraph the text of which has no cut is parsed whole, and '
        'joined as often', () {
      // an unclosed code span: nothing after it is cut
      final text = '`${'word ' * 14}\n' * 100;
      final (_, _, blocks) = joinedFor(text, 5);
      expect(blocks, parseMarkdown(text));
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

  group('open blocks of a stream cost what a line adds', () {
    /// What reading the blocks twice for each of [lines] added to [stream]
    /// cost, in the stream's counters.
    ({int copied, int compared, int joined, int visited, int parsed}) cost(
      MarkdownStream stream,
      Iterable<String> lines,
    ) {
      final copied = copiedElements;
      final compared = comparedElements;
      final joined = joinedLines;
      final visited = visitedItems;
      final parsed = parsedUnits;
      for (final line in lines) {
        // the line without its end, which a copy of the parser reads, then
        // the end
        stream
          ..add(line.substring(0, line.length - 1))
          ..blocks
          ..add(line.substring(line.length - 1))
          ..blocks;
      }
      return (
        copied: copiedElements - copied,
        compared: comparedElements - compared,
        joined: joinedLines - joined,
        visited: visitedItems - visited,
        parsed: parsedUnits - parsed,
      );
    }

    test('a table of 10000 rows streamed a row at a time', () {
      const n = 10000;
      final stream = MarkdownStream('| a | b |\n|---|:-:|\n');
      final rows = [for (var i = 0; i < n; i++) '| x$i | *y* |\n'];
      final spent = cost(stream, rows);
      expect(spent.copied, 0);
      expect(spent.compared, lessThan(10 * n));
      expect(spent.parsed, lessThan(10 * rows.join().length));
      expect(
        stream.blocks,
        parseMarkdown('| a | b |\n|---|:-:|\n${rows.join()}'),
      );
      final table = stream.blocks.single as MdTable;
      expect(table.rows, hasLength(n));
    });

    test('a row cut short in the middle shows and then is replaced', () {
      final stream = MarkdownStream('| a |\n|---|\n| 1 |\n| 2');
      expect((stream.blocks.single as MdTable).rows, [
        [
          [const MdText('1')],
        ],
        [
          [const MdText('2')],
        ],
      ]);
      stream.add('2 |\n| 3');
      expect((stream.blocks.single as MdTable).rows.map((r) => r.single), [
        [const MdText('1')],
        [const MdText('22')],
        [const MdText('3')],
      ]);
      stream.add('\n\nafter');
      expect(
        stream.blocks,
        parseMarkdown('| a |\n|---|\n| 1 |\n| 22 |\n| 3\n\nafter'),
      );
    });

    test('a fence of 20000 lines streamed a line at a time', () {
      const n = 20000;
      final stream = MarkdownStream('```dart\n');
      final lines = [for (var i = 0; i < n; i++) 'var x$i = 1;\n'];
      final spent = cost(stream, lines);
      expect(spent.copied, 0);
      expect(spent.joined, 0, reason: 'the code is joined when asked for');
      expect(spent.compared, lessThan(10 * n));
      final block = stream.blocks.single as MdCodeBlock;
      expect(block.lineCount, n);
      expect(block.linesFrom(n - 2), [
        'var x${n - 2} = 1;\n',
        'var x${n - 1} = 1;\n',
      ]);
      expect(block.language, 'dart');
      expect(block, parseMarkdown('```dart\n${lines.join()}').single);
      expect(block.code, lines.join());
      expect(stream.blocks.single, same(stream.blocks.single));
    });

    test('indented code and the blank lines at its end', () {
      const n = 20000;
      final stream = MarkdownStream('    a\n');
      final lines = ['\n', '  \n', for (var i = 0; i < n; i++) '\n', '    b\n'];
      final spent = cost(stream, lines);
      expect(spent.copied, 0);
      expect(spent.joined, 0);
      expect(spent.compared, lessThan(10 * n));
      expect(
        stream.blocks.single,
        parseMarkdown('    a\n${lines.join()}').single,
      );
      // each of the prefixes, where the blanks that end it are held back
      const text = '    a\n  \n\n    b\n   \n\n';
      for (var k = 1; k <= text.length; k++) {
        final part = MarkdownStream(text.substring(0, k));
        expect(part.blocks, parseMarkdown(text.substring(0, k)), reason: '$k');
      }
    });

    test('a list of 10000 items streamed an item at a time', () {
      const n = 10000;
      for (final (head, marker) in [('', '- '), ('', '1. '), ('> ', '- ')]) {
        final stream = MarkdownStream();
        final lines = [for (var i = 0; i < n; i++) '$head$marker item $i\n'];
        final spent = cost(stream, lines);
        expect(spent.copied, 0, reason: head + marker);
        expect(spent.visited, lessThan(10 * n), reason: head + marker);
        expect(spent.compared, lessThan(20 * n), reason: head + marker);
        expect(stream.blocks, parseMarkdown(lines.join()));
      }
    });

    test('a block quote of 10000 blocks streamed a line at a time', () {
      const n = 10000;
      final stream = MarkdownStream();
      final lines = [
        for (var i = 0; i < n; i++) ...['> # h$i\n', '>\n'],
      ];
      final spent = cost(stream, lines);
      expect(spent.copied, 0);
      expect(spent.visited, lessThan(10 * lines.length));
      expect(spent.compared, lessThan(20 * lines.length));
      expect(stream.blocks, parseMarkdown(lines.join()));
    });

    test('a list that turns loose, and one whose items hold blocks', () {
      final text = [
        '- a\n- b\n  - c\n  - d\n\n    e\n- f\n',
        '- a\n- b\n\n- c\n',
        '- a\n\n  b\n- c\n',
        '- a\n- b\n  ```\n  x\n\n  ```\n- c\n',
        '1. a\n2. b\n\n   [r]: /u\n3. [x] c\n- d\n',
      ];
      for (final source in text) {
        for (final piece in [1, 3, 5, 100]) {
          final stream = MarkdownStream();
          for (var i = 0; i < source.length; i += piece) {
            stream
              ..add(
                source.substring(
                  i,
                  i + piece > source.length ? source.length : i + piece,
                ),
              )
              ..blocks;
          }
          expect(
            stream.blocks,
            parseMarkdown(source),
            reason: '$source $piece',
          );
          expect(stream.definitions, MarkdownStream(source).definitions);
        }
      }
    });

    test('the headings revision moves with headings only', () {
      final stream = MarkdownStream('intro\n\n');
      final start = stream.headingsRevision;
      for (var i = 0; i < 300; i++) {
        stream.add('some words $i\n');
        expect(stream.headingsRevision, start, reason: 'line $i');
      }
      stream.add('\n# Title');
      final typed = stream.headingsRevision;
      expect(typed, isNot(start));
      stream.add(' more');
      expect(stream.headingsRevision, isNot(typed));
      stream.add('\n\nword\n');
      final after = stream.headingsRevision;
      stream.add('more words\n');
      expect(stream.headingsRevision, after);
      stream.add('===\n');
      expect(stream.headingsRevision, isNot(after));
    });
  });

  group('what the parser does a million times', () {
    test('the language of a code block is its first word', () {
      for (final (info, language) in [
        ('', ''),
        ('dart', 'dart'),
        ('dart title="x"', 'dart'),
        ('dart\ttitle', 'dart'),
        (' a', ''),
        ('a ', 'a'),
        ('a\u00A0b', 'a\u00A0b'),
      ]) {
        expect(
          MdCodeBlock('x', info: info, fenced: true).language,
          language,
          reason: info,
        );
      }
    });

    test('a label is normalized as its definition has it', () {
      String reference(String label) => label
          .trim()
          .replaceAll(RegExp('[ \t\r\n]+'), ' ')
          .toLowerCase()
          .replaceAll('ß', 'ss')
          .toUpperCase();
      final alphabet = <String>[
        ...'aZ0 \t\r\n\u000B\u000C-[]_ß'.split(''),
        '\u00A0',
        'é',
        'İ',
        'ǆ',
        '\u{1F600}',
      ];
      var seed = 7;
      int next() => seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF;
      for (var i = 0; i < 20000; i++) {
        final label = String.fromCharCodes([
          for (var k = next() % 9; k > 0; k--)
            alphabet[next() % alphabet.length].runes.first,
        ]);
        expect(normalizeLabel(label), reference(label), reason: '"$label"');
      }
      for (var c = 0; c < 0x3000; c++) {
        final label = ' a${String.fromCharCode(c)}b ';
        expect(normalizeLabel(label), reference(label), reason: '$c');
      }
    });

    test('a label that is normalized already is not made again', () {
      for (final label in ['FOO', 'FOO BAR', 'A-1_[B]', '']) {
        expect(identical(normalizeLabel(label), label), isTrue, reason: label);
      }
    });

    test('white space and punctuation are told as the Unicode classes do', () {
      final whitespace = RegExp(r'[\p{Zs}\t\n\f\r]', unicode: true);
      final punctuation = RegExp(r'[\p{P}\p{S}]', unicode: true);
      for (var c = 0; c <= 0x10FFFF; c++) {
        if (c >= 0xD800 && c <= 0xDFFF) {
          continue;
        }
        final text = String.fromCharCode(c);
        if (isUnicodeWhitespace(c) != whitespace.hasMatch(text) ||
            isUnicodePunctuation(c) != punctuation.hasMatch(text)) {
          fail('U+${c.toRadixString(16)} is told as it is not');
        }
      }
    });
  });
}
