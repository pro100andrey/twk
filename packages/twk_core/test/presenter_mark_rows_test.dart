// Presenter.markRows hands over the cells the presenter keeps, as rows.
import 'package:test/test.dart';
import 'package:twk_core/src/cell_words.dart';
import 'package:twk_core/src/style.dart';
import 'package:twk_core/src/surface.dart';

import 'support/harness.dart';

void main() {
  test('markRows hands over the glyph words and style ids it keeps', () {
    final hs = Harness(8, 3);
    final red = hs.styles.pen(const Pen(fg: Color.red, attrs: Attr.bold));
    hs.canvas
      ..text(0, 0, 'héllo', red)
      ..text(1, 2, '中文', red)
      ..text(0, 1, 'x́', hs.styles.pen(const Pen(link: 'https://a')));
    hs.frame();

    final glyphs = <int>{};
    final styles = <int>{};
    var rows = 0;
    hs.presenter.markRows((words) {
      rows++;
      glyphs.addAll([for (final w in words) w & kGlyphMask]);
      styles.addAll([for (final w in words) w >>> 32]);
    });
    expect(rows, greaterThanOrEqualTo(3));
    // what the terminal shows
    for (final c in 'héllo中文'.runes) {
      expect(glyphs, contains(c));
    }
    expect(
      glyphs.where((g) => g >= kFirstInterned),
      hasLength(1),
      reason: 'the cluster, interned',
    );
    expect(styles, contains(0));
    expect(
      styles.any((id) => hs.styles.linkOf(StyleId(id)) == 'https://a'),
      isTrue,
    );
    expect(styles.length, greaterThan(2));
  });
}
