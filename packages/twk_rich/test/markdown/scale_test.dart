// A code block of thousands of lines and a table of thousands of rows are
// one item per line and per row: scrolling them paints the window's
// painters, whatever the length.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

void main() {
  testTwk('a code block of 5000 lines scrolls with the painters of a window', (
    t,
  ) async {
    final code = [for (var i = 0; i < 5000; i++) 'final v$i = $i;'].join('\n');
    final pool = PainterPool();
    final controller = MarkdownController();
    addTearDown(controller.dispose);
    await t.pumpWidget(
      MarkdownView(
        '```dart\n$code\n```',
        controller: controller,
        pool: pool,
      ),
      size: (30, 10),
    );
    expect(t.lines.first, ' final v0 = 0;');
    pool.resetPeak();
    for (var k = 0; k < 40; k++) {
      await t.mouse(MouseKind.wheelDown, 3, 3);
      await t.pump();
    }
    controller.jumpToItem(4000);
    await t.pump();
    expect(t.lines.join('\n'), contains('final v4000 = 4000;'));
    expect(pool.peak, lessThan(100));
  });

  testTwk('a table of 10000 rows scrolls with the painters of a window', (
    t,
  ) async {
    final rows = [
      '| n | square |',
      '|--:|--------|',
      for (var i = 0; i < 10000; i++) '| $i | ${i * i} |',
    ].join('\n');
    final pool = PainterPool();
    final controller = MarkdownController();
    addTearDown(controller.dispose);
    await t.pumpWidget(
      MarkdownView(rows, controller: controller, pool: pool),
      size: (30, 10),
    );
    expect(t.lines.first, contains('square'));
    pool.resetPeak();
    for (var k = 0; k < 40; k++) {
      await t.mouse(MouseKind.wheelDown, 3, 3);
      await t.pump();
    }
    controller.jumpToItem(9000);
    await t.pump();
    expect(t.lines.join('\n'), contains('81000000'));
    expect(pool.peak, lessThan(150));
  });
}
