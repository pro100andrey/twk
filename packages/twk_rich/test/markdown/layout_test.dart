// The layout both MarkdownView and markdownLines share: the options and
// their value equality, the inlines as spans, links and the definitions
// they used, the width of a cell, and the columns of a table.
import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/src/markdown/inline_spans.dart';
import 'package:twk_rich/src/markdown/layout.dart';
import 'package:twk_rich/twk_rich.dart';

void main() {
  group('SchemeSet and MarkdownRenderOptions', () {
    test(
      'sets of the same schemes are equal, whatever their order or origin',
      () {
        expect(
          SchemeSet.of({'http', 'https'}),
          SchemeSet.of(['https', 'http']),
        );
        expect(
          SchemeSet.of({'http', 'https'}).hashCode,
          SchemeSet.of(['https', 'http']).hashCode,
        );
        expect(SchemeSet.of({'http'}), isNot(SchemeSet.of({'https'})));
        expect(SchemeSet.of({'http'}), isNot(SchemeSet.of({'http', 'ftp'})));
        expect(SchemeSet.of({'http', 'https', 'mailto'}), SchemeSet.web);
      },
    );

    test('a set is a copy: the one given may change after', () {
      final given = {'http'};
      final set = SchemeSet.of(given);
      given.add('file');
      expect(set.contains('file'), isFalse);
      expect(set, SchemeSet.of({'http'}));
    });

    test('options are equal by what they hold, a non-const set too', () {
      final theme = MarkdownTheme.from(
        const ThemeData.terminal(Brightness.dark),
      );
      MarkdownRenderOptions made({
        Set<String> schemes = const {'http'},
        int tabWidth = 4,
      }) => MarkdownRenderOptions(
        theme: theme,
        tabWidth: tabWidth,
        schemes: SchemeSet.of(schemes),
      );
      // a Set made anew in each build is the same options
      expect(made(schemes: {'http'}), made(schemes: {'http'}));
      expect(
        made(schemes: {'http'}).hashCode,
        made(schemes: {'http'}).hashCode,
      );
      expect(made(), isNot(made(tabWidth: 2)));
      expect(made(), isNot(made(schemes: {'https'})));
      expect(
        made(),
        isNot(
          MarkdownRenderOptions(
            theme: theme,
            schemes: SchemeSet.of({'http'}),
            syntaxTheme: const SyntaxTheme(),
          ),
        ),
      );
    });
  });

  group('resolveInlineRuns', () {
    const theme = MarkdownTheme(
      emphasis: Style(attrs: Attr.italic),
      link: Style(attrs: Attr.underline),
    );
    InlineRuns runs(
      String text,
      Map<String, MdDefinition> definitions, {
      bool hyperlinks = true,
    }) => resolveInlineRuns(
      (parseMarkdown(text).single as MdParagraph).children,
      definitions,
      theme,
      hyperlinks: hyperlinks,
    );

    test('no link, no reference: the spans alone, nothing used', () {
      final r = runs('a *b* c', const {});
      expect(r.spans.map((s) => s.text), ['a ', 'b', ' c']);
      expect(r.links, isEmpty);
      expect(r.used, isNull);
    });

    test('a link: its span a hyperlink, its place in the text', () {
      final r = runs('go [here](https://x.dev "t") now', const {});
      expect(r.spans.map((s) => s.text).join(), 'go here now');
      expect(r.links, [
        (start: 3, end: 7, destination: 'https://x.dev', title: 't'),
      ]);
      expect(r.spans[1].style.link, 'https://x.dev');
      expect(r.used, isNull);
    });

    test('a scheme not in the set is a link but no hyperlink', () {
      final r = runs('[x](file:///etc)', const {});
      expect(r.links, hasLength(1));
      expect(r.spans.single.style.link, isNull);
    });

    test('references: the definition each label was resolved by, null for '
        'one that has none', () {
      final stream = MarkdownStream(
        '[x][a] and [y][missing]\n\n[a]: https://a.dev',
      );
      final defs = stream.definitions;
      final r = resolveInlineRuns(
        (stream.blocks.first as MdParagraph).children,
        defs,
        const MarkdownTheme(),
      );
      expect(r.spans.map((s) => s.text).join(), 'x and [y][missing]');
      expect(r.links.single.destination, 'https://a.dev');
      expect(r.used, {'A': defs['A'], 'MISSING': null});
    });

    test('hyperlinks off: links are listed, none a hyperlink', () {
      final r = runs('[x](https://x.dev)', const {}, hyperlinks: false);
      expect(r.links, hasLength(1));
      expect(r.spans.single.style.link, isNull);
    });
  });

  group('measureCell', () {
    final seg = TextSegmenter();
    ({int wants, int least}) m(List<String> texts) =>
        measureCell(seg, [for (final t in texts) Span(t)]);

    test('ascii: the text is the width, a cell the least', () {
      expect(m(['abc', 'de']), (wants: 5, least: 1));
      expect(m([]), (wants: 0, least: 1));
    });

    test('a line break makes lines, the widest counts, across spans', () {
      expect(m(['ab\ncde', 'f\n', 'g']), (wants: 4, least: 1));
    });

    test('wide characters: columns, and the widest of them the least', () {
      expect(m(['日本語']), (wants: 6, least: 2));
      expect(m(['a😀b']), (wants: 4, least: 2));
    });
  });

  group('computeTableColumns', () {
    TableColumns solve(
      List<int> wants,
      List<int> least,
      int? available, {
      int gap = 3,
    }) => computeTableColumns(
      wants: wants,
      least: least,
      available: available,
      gap: gap,
    );

    test('unbounded, or room enough: as wide as they want', () {
      expect(solve([5, 7], [1, 1], null), const TableColumns([5, 7], 3));
      expect(solve([5, 7], [1, 1], 15), const TableColumns([5, 7], 3));
      expect(solve([], [], 10), const TableColumns([], 3));
    });

    test('the widest are given up first, to one width', () {
      expect(solve([5, 40], [1, 1], 30), const TableColumns([5, 22], 3));
      expect(
        solve([20, 20, 4], [1, 1, 1], 30),
        const TableColumns([10, 10, 4], 3),
      );
    });

    test('a cell over goes to the last of the widest', () {
      // 9 cells for two columns of 6: 4 and 5
      expect(solve([6, 6], [1, 1], 9 + 3), const TableColumns([4, 5], 3));
    });

    test('no column below its widest grapheme', () {
      expect(solve([20, 20], [1, 12], 22), const TableColumns([7, 12], 3));
    });

    test('the gap shrinks to a cell where the least do not fit with three', () {
      expect(solve([3, 3, 3], [1, 1, 1], 8), const TableColumns([2, 2, 2], 1));
    });

    test('the last columns are left out where the least do not fit', () {
      expect(
        solve([6, 6, 6], [4, 4, 4], 8),
        const TableColumns([6], 1),
      );
      expect(solve([6, 6, 6], [4, 4, 4], 9), const TableColumns([4, 4], 1));
      // never the first
      expect(solve([6, 6], [4, 4], 2), const TableColumns([4], 1));
    });

    test('against the brute-force optimum of small tables: the most room '
        'used, no column outside its bounds, the widths the most even', () {
      final random = math.Random(7);
      for (var round = 0; round < 400; round++) {
        final count = 1 + random.nextInt(4);
        final least = [for (var j = 0; j < count; j++) 1 + random.nextInt(3)];
        final wants = [
          for (var j = 0; j < count; j++) least[j] + random.nextInt(6),
        ];
        final floors = least.fold(0, (a, b) => a + b);
        final all = wants.fold(0, (a, b) => a + b);
        final available = floors + random.nextInt(all - floors + 3);
        final got = solve(wants, least, available, gap: 0).widths;
        expect(got, hasLength(count), reason: '$wants $least $available');
        for (var j = 0; j < count; j++) {
          expect(got[j], inInclusiveRange(least[j], wants[j]));
        }
        final used = got.fold(0, (a, b) => a + b);
        // every vector within the bounds that fits, the best by the most
        // room used, then the least sum of squares (the most even)
        var bestUsed = -1;
        var bestSquares = 0;
        void search(int j, List<int> w) {
          if (j == count) {
            final sum = w.fold(0, (a, b) => a + b);
            if (sum > available) {
              return;
            }
            final squares = w.fold(0, (a, b) => a + b * b);
            if (sum > bestUsed || (sum == bestUsed && squares < bestSquares)) {
              bestUsed = sum;
              bestSquares = squares;
            }
            return;
          }
          for (var x = least[j]; x <= wants[j]; x++) {
            search(j + 1, [...w, x]);
          }
        }

        search(0, []);
        final reason = '$wants $least $available -> $got';
        expect(used, bestUsed, reason: reason);
        expect(got.fold(0, (a, b) => a + b * b), bestSquares, reason: reason);
      }
    });

    test('a table of thousands of columns is solved at once', () {
      final wants = [for (var j = 0; j < 20000; j++) 5 + j % 40];
      final least = List.filled(20000, 1);
      final got = solve(wants, least, 90000);
      expect(got.widths, hasLength(20000));
      expect(got.total, lessThanOrEqualTo(90000));
    });
  });

  group('listMarkers', () {
    test('the column of an ordered list is its widest marker, measured by '
        'the segmenter given', () {
      const list = MdList([
        MdListItem([]),
        MdListItem([], checked: true),
        MdListItem([]),
      ], start: 9);
      final (:markers, :column) = listMarkers(
        list,
        0,
        Glyphs.unicode,
        null,
        TextSegmenter(),
      );
      expect(markers[1], startsWith('10'));
      expect(column, [markers[1]]);
    });
  });
}
