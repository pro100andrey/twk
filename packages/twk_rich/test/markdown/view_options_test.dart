// What a MarkdownView is made with, as one value (MarkdownRenderOptions):
// widgets kept while it is equal, made again when it is not; and a table
// that does not fit its width, in columns that leave none cut off.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

import 'view_test.dart' as v show blockElements, same, theme, view;

void main() {
  MarkdownView viewWith(Set<String> schemes) => MarkdownView(
    '# T\n\nsee [x](https://x.dev)\n\n| a | b |\n|---|---|\n| 1 | 2 |\n',
    theme: v.theme,
    hyperlinkSchemes: schemes,
  );

  testTwk('a set of schemes made anew, with the same members, in each build '
      'keeps the widgets', (t) async {
    await t.pumpWidget(
      SingleChildScrollView(child: viewWith({'http', 'https'})),
      size: (30, 12),
    );
    final before = v.blockElements();
    await t.pumpWidget(
      SingleChildScrollView(child: viewWith({'https', 'http'})),
    );
    final after = v.blockElements();
    expect(after.length, before.length);
    for (var k = 0; k < before.length; k++) {
      expect(v.same(after[k], before[k]), isTrue, reason: 'block $k');
    }
  });

  testTwk('other schemes make the widgets again, and the link no hyperlink', (
    t,
  ) async {
    await t.pumpWidget(
      SingleChildScrollView(child: viewWith({'https'})),
      size: (30, 12),
    );
    expect(t.cell(4, 2).link, 'https://x.dev');
    await t.pumpWidget(SingleChildScrollView(child: viewWith({'mailto'})));
    expect(t.cell(4, 2).link, isNull);
  });

  testTwk('a syntax scope that goes makes a block of code of the theme given '
      'its own syntax again', (t) async {
    const red = Color.rgb(200, 0, 0);
    const blue = Color.rgb(0, 0, 200);
    final given = v.theme.copyWith(
      syntax: const SyntaxTheme(keyword: Style(fg: red)),
    );
    Widget shown({required bool scoped}) {
      final view = MarkdownView('```dart\nfinal x\n```', theme: given);
      return scoped
          ? SyntaxThemeScope(
              theme: const SyntaxTheme(keyword: Style(fg: blue)),
              child: view,
            )
          : view;
    }

    await t.pumpWidget(shown(scoped: true), size: (20, 4));
    expect(t, styleAt(1, 0, hasFg(blue)));
    await t.pumpWidget(shown(scoped: false));
    expect(t, styleAt(1, 0, hasFg(red)));
    await t.pumpWidget(shown(scoped: true));
    expect(t, styleAt(1, 0, hasFg(blue)));
  });

  group('a table too wide for its room', () {
    const table =
        '| name | description |\n|---|---|\n'
        '| alpha | a description that is long |\n';

    testTwk('the rule ends with the last column, not at the edge', (t) async {
      await t.pumpWidget(v.view(table), size: (40, 6));
      final rule = t.lines[1];
      expect(rule.trimRight(), isNotEmpty);
      expect(rule.trimRight().length, lessThan(40));
    });

    testTwk('columns that cannot all keep their widest character are left '
        'out, with their cells', (t) async {
      await t.pumpWidget(
        v.view('| 日本 | 語語 |\n|---|---|\n| あい | うえ |\n'),
        size: (4, 6),
      );
      final shown = t.lines.join('\n');
      expect(shown, contains('日本'));
      expect(shown, isNot(contains('語語')));
      expect(shown, isNot(contains('うえ')));
    });

    testTwk('with a cell between the columns where three would leave them '
        'less than their widest character', (t) async {
      await t.pumpWidget(
        v.view('| a | b | c |\n|---|---|---|\n| 1234 | 1234 | 1234 |\n'),
        size: (7, 6),
      );
      // 1 + 2 + 2 columns, a cell between two
      expect(t.lines[1].trimRight(), '─┼──┼──');
    });
  });
}
