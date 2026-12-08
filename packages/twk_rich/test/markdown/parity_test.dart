// MarkdownView and markdownLines over the same documents: each shows them
// in the same lines, but for the differences recorded below, which are
// today's and neither renderer is changed for. A difference that goes away
// fails its test, so that the table is shortened as they are closed.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

import 'view_test.dart' show theme, view;

/// The documents compared, by what they hold.
const documents = <String, String>{
  'paragraph':
      'Some *plain* text, with `code` and a [link](https://x.dev) '
      'that wraps over lines.',
  'headings': '# One\n\n## Two\n\ntext',
  'tight list': '- one\n- two\n- three',
  'loose list': '- one\n\n- two\n\n- three',
  'ordered list': '1. one\n2. two\n10. ten',
  'nested list': '- a\n  - b\n    - c\n      - d\n- e',
  'wide marker list': '9. nine\n10. ten\n11. eleven wraps over lines here',
  'quote': '> one two three four five six seven eight nine ten',
  'nested quote': '> a\n>\n> > b\n> >\n> > > c wraps over several lines',
  'quote with list': '> - a\n> - b long enough to wrap around',
  'list with quote': '- a\n\n  > b long enough to wrap around the edge',
  'code block':
      '```dart\nfinal a = 1;\nfinal long = "a long line of code";\n```',
  'table': '| a | b |\n|---|---|\n| one | two |\n| three | four |',
  'wide table':
      '| name | description |\n|:--|--:|\n'
      '| alpha | a long description that cannot fit in the room |\n'
      '| beta | short |',
  'table of three':
      '| a | b | c |\n|---|:-:|--:|\n'
      '| one | two | three |\n| x | y | z |',
  'table in quote': '> | a | b |\n> |---|---|\n> | one | two |',
  'table in list': '- | a | b |\n  |---|---|\n  | one | two |',
  'cjk': '日本語のテキスト、折り返しもする長さです。\n\n- 日本語\n- 二',
  'rule': 'a\n\n---\n\nb',
};

const widths = [40, 20, 12, 8, 5];

/// What the differences of today are, by `'<document> @ <width>'`; the
/// documents and widths not here show the same lines in both.
enum Difference {
  /// The rule under a table's header is as wide as the room in the view,
  /// as wide as the table in the lines; the rows are the same.
  ruleExtent,

  /// The columns of a table narrower than its text are given different
  /// widths: the view's solver gives up the widest column first, the
  /// lines' by another rule (`computeTableColumns` of A2 is to make them
  /// one), and below a few columns the view's cells are cut off, empty.
  tableColumns,

  /// Nested lists and quotes in a room smaller than their markers and
  /// bars: the view lays its rows out wider than the room (an overflow) and
  /// shows the cut-off part of the content, the lines wrap by grapheme.
  narrowNesting,
}

const known = <String, Difference>{
  'nested list @ 8': Difference.narrowNesting,
  'nested list @ 5': Difference.narrowNesting,
  'nested quote @ 5': Difference.narrowNesting,
  'table @ 40': Difference.ruleExtent,
  'table @ 20': Difference.ruleExtent,
  'table @ 8': Difference.tableColumns,
  'wide table @ 12': Difference.tableColumns,
  'wide table @ 8': Difference.tableColumns,
  'table of three @ 40': Difference.ruleExtent,
  'table of three @ 20': Difference.ruleExtent,
  'table of three @ 8': Difference.tableColumns,
  'table of three @ 5': Difference.tableColumns,
  'table in quote @ 40': Difference.ruleExtent,
  'table in quote @ 20': Difference.ruleExtent,
  'table in quote @ 12': Difference.ruleExtent,
  'table in quote @ 8': Difference.tableColumns,
  'table in quote @ 5': Difference.tableColumns,
  'table in list @ 40': Difference.ruleExtent,
  'table in list @ 20': Difference.ruleExtent,
  'table in list @ 12': Difference.ruleExtent,
  'table in list @ 8': Difference.tableColumns,
  'table in list @ 5': Difference.tableColumns,
};

List<String> trimmed(Iterable<String> lines) {
  final out = [for (final l in lines) l.trimRight()];
  while (out.isNotEmpty && out.last.isEmpty) {
    out.removeLast();
  }
  return out;
}

void main() {
  for (final MapEntry(key: name, value: markdown) in documents.entries) {
    for (final width in widths) {
      final id = '$name @ $width';
      final difference = known[id];
      testTwk(
        difference == null ? id : '$id differs: ${difference.name}',
        (t) async {
          await t.pumpWidget(view(markdown), size: (width, 60));
          final shown = trimmed(t.lines);
          final lines = trimmed([
            for (final l in markdownLines(
              TextSegmenter(),
              markdown,
              width,
              theme: theme,
            ))
              l.map((s) => s.text).join(),
          ]);
          switch (difference) {
            case null:
              expect(shown, lines);
            case Difference.ruleExtent:
              expect(shown, isNot(lines));
              // all but the rule under the header is the same
              expect(
                [
                  for (final l in shown)
                    if (!l.contains('─')) l,
                ],
                [
                  for (final l in lines)
                    if (!l.contains('─')) l,
                ],
              );
              expect(shown.length, lines.length);
            case Difference.tableColumns || Difference.narrowNesting:
              expect(shown, isNot(lines));
          }
        },
        failOnOverflow: difference != Difference.narrowNesting,
      );
    }
  }
}
