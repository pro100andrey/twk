// A text of extended autolink candidates that fail (`www.a_` over and over,
// with no space to cut at) streamed in pieces costs what each piece adds.
// Counted in the parser's own counters, no clock.
import 'package:test/test.dart';
import 'package:twk_rich/src/markdown/inlines.dart'
    show domainScanned, parsedUnits;
import 'package:twk_rich/twk_rich.dart';

/// The most of the counters of the pieces of [text], and their mean per
/// piece, streamed [piece] units at a time and read after each.
({double parsed, double scanned, List<MdBlock> blocks}) cost(
  String text,
  int piece,
) {
  final stream = MarkdownStream();
  final parsed = parsedUnits;
  final scanned = domainScanned;
  var pieces = 0;
  for (var i = 0; i < text.length; i += piece) {
    stream
      ..add(
        text.substring(i, i + piece > text.length ? text.length : i + piece),
      )
      ..blocks;
    pieces++;
  }
  return (
    parsed: (parsedUnits - parsed) / pieces,
    scanned: (domainScanned - scanned) / pieces,
    blocks: stream.blocks,
  );
}

void main() {
  group('an unterminated extended autolink candidate', () {
    for (final unit in ['www.a_', 'http://a_.b_', 'www.a_b.c_d.']) {
      test('"$unit" repeated costs each piece what it adds', () {
        final small = cost('${unit * 10000}\n', 1024);
        final large = cost('${unit * 40000}\n', 1024);
        printOnFailure(
          '${small.parsed}/${large.parsed} parsed, '
          '${small.scanned}/${large.scanned} scanned',
        );
        expect(large.parsed, lessThan(small.parsed * 1.25 + 1));
        expect(large.scanned, lessThan(small.scanned * 1.25 + 1));
      });
    }

    test('the stream reads as the whole text at every split', () {
      for (final text in [
        'www.a_' * 60,
        'x ${'www.a_' * 60}',
        '${'www.a_' * 40}www.b.c rest',
        '${'www.a_' * 40}@x.com rest',
        '${'www.a_' * 40}@b.co',
        'a@b.co ${'www.a_' * 40}z@b.co',
        '${'www.a_' * 40}www.b.c',
        '${'www.a_' * 30}\nnext www.a.c\n',
        'http://${'a' * 300}.com ${'www.a_' * 30}',
        '${'www.a_' * 50}*em* and _x_ www.q.r/path.',
        '${'www.a_' * 50}*em*${'www.a_' * 50} [l](u)',
        '${'www.a_' * 50}&amp; <b> `c` www.q.r)',
      ]) {
        final whole = parseMarkdown(text);
        for (var split = 1; split < text.length; split++) {
          final stream = MarkdownStream()
            ..add(text.substring(0, split))
            ..blocks
            ..add(text.substring(split));
          expect(stream.blocks, whole, reason: '${text.length} at $split');
        }
        final every = [for (var i = 0; i < text.length; i += 37) i];
        final stream = MarkdownStream();
        for (var i = 0; i < every.length; i++) {
          stream
            ..add(
              text.substring(
                every[i],
                i + 1 < every.length ? every[i + 1] : text.length,
              ),
            )
            ..blocks;
        }
        expect(stream.blocks, whole, reason: '${text.length} by 37');
      }
    });

    test('a domain of over 253 units is not linked, one of 253 is', () {
      final inside =
          parseMarkdown('www.${'a' * 244}.com').single as MdParagraph;
      expect(inside.children.single, isA<MdLink>());
      final over = parseMarkdown('www.${'a' * 250}.com').single as MdParagraph;
      expect(over.children.single, isA<MdText>());
    });

    test('an address is made of at most 64 units before its @', () {
      final p = parseMarkdown('${'a' * 70}@b.co').single as MdParagraph;
      expect(p.children, hasLength(2));
      expect(
        (p.children.last as MdLink).destination,
        'mailto:${'a' * 64}@b.co',
      );
    });

    test('text with no candidate and no space is parsed whole at each '
        'piece, as it was', () {
      final text = 'a' * 4000;
      final stream = MarkdownStream();
      final before = parsedUnits;
      var expected = 0;
      for (var i = 0; i < text.length; i += 100) {
        stream
          ..add(text.substring(i, i + 100))
          ..blocks;
        expected += i + 100;
      }
      expect(parsedUnits - before, expected);
    });

    test('prose of words costs the same with and without the change in '
        'its way: no scan, a cut at every space', () {
      final text = 'word ' * 4000;
      final scanned = domainScanned;
      final r = cost(text, 100);
      expect(domainScanned - scanned, 0);
      expect(r.parsed, lessThan(100 * 3));
    });
  });
}
