import 'package:test/test.dart';
import 'package:twk_web/src/terminal/input/pointer_input.dart';

void main() {
  ScrollbarGeometry at(int offset, {int scrollback = 300, int rows = 100}) =>
      ScrollbarGeometry(
        trackHeight: 400,
        rows: rows,
        scrollback: scrollback,
        offset: offset,
      );

  test('nothing to scroll, no bar', () {
    expect(at(0, scrollback: 0).visible, isFalse);
    expect(at(0, scrollback: 0).thumbTop, 0);
  });

  test('the thumb is the share shown, at the bottom on the live screen', () {
    final g = at(0);
    expect(g.thumbHeight, 100);
    expect(g.thumbTop, 300);
    expect(at(300).thumbTop, 0);
    expect(at(150).thumbTop, 150);
  });

  test('a very long scrollback keeps the thumb grabbable', () {
    final g = at(0, scrollback: 100000);
    expect(g.thumbHeight, 24);
    expect(g.thumbTop, 376);
  });

  test('a thumb position is the offset, both ways', () {
    for (final o in [0, 1, 77, 150, 299, 300]) {
      expect(at(o).offsetFor(at(o).thumbTop), o);
    }
    expect(at(0).offsetFor(-50), 300);
    expect(at(0).offsetFor(900), 0);
  });
}
