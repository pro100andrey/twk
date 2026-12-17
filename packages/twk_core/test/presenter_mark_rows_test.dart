// Presenter.markRows hands over the cells markCells does, as rows.
import 'package:test/test.dart';
import 'package:twk_core/src/style.dart';

import 'support/harness.dart';

void main() {
  test('markRows marks the glyph words and style ids markCells marks', () {
    final hs = Harness(8, 3);
    final red = hs.styles.pen(const Pen(fg: Color.red, attrs: Attr.bold));
    hs.canvas
      ..text(0, 0, 'héllo', red)
      ..text(1, 2, '中文', red)
      ..text(0, 1, 'x́', hs.styles.pen(const Pen(link: 'https://a')));
    hs.frame();
    // a pending frame too: the rows committed for the next one
    hs.canvas.text(2, 0, 'new', red);

    final glyphA = <int>{};
    final styleA = <int>{};
    hs.presenter.markCells(glyphA.add, (id) => styleA.add(id.value));
    final glyphB = <int>{};
    final styleB = <int>{};
    var rows = 0;
    hs.presenter.markRows((words) {
      rows++;
      glyphB.addAll([for (final w in words) w & 0xFFFFFFFF]);
      styleB.addAll([for (final w in words) w >>> 32]);
    });
    expect(rows, greaterThanOrEqualTo(3));
    expect(glyphB, glyphA);
    expect(styleB, styleA);
    expect(styleB.length, greaterThan(1));
  });
}
