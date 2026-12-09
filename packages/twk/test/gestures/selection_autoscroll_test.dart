// A drag in a SelectionArea over a scrollable view: past its edge the view
// scrolls a row each 50 ms of the app's clock, driven by frames and no
// timer of its own; the view scrolled under a mouse that stays (the wheel)
// is followed in the frame that lays it out, by the view's position
// telling it moved.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_test/twk_test.dart';

final List<String> ten = [for (var i = 0; i < 20; i++) 'line $i'];

Widget view(ScrollController controller, {List<String>? copies}) =>
    Theme.terminal(
      child: SelectionArea(
        onCopy: copies?.add,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 3,
              child: SingleChildScrollView(
                controller: controller,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [for (final l in ten) Text(l)],
                ),
              ),
            ),
          ],
        ),
      ),
    );

String marked(TwkTester t, int y, int width) => [
  for (var x = 0; x < width; x++)
    if (t.vt.cell(x, y).bg == const Color.indexed(237).value) 'x' else '.',
].join();

void main() {
  group('the drag of a selection over a scrollable', () {
    testTwk('a drag inside the view starts no timer of its own', (t) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await t.pumpWidget(view(controller), size: (10, 6));
      final before = t.clock.pendingTimers;
      await t.mouse(MouseKind.down, 0, 0);
      await t.mouse(MouseKind.drag, 3, 1);
      await t.pump();
      expect(marked(t, 1, 7), 'xxxx...');
      expect(t.clock.pendingTimers, before);
      await t.mouse(MouseKind.up, 3, 1);
    });

    testTwk('what the wheel scrolls under a mouse that stays is selected in '
        'the frame that lays it out', (t) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await t.pumpWidget(view(controller), size: (10, 6));
      await t.mouse(MouseKind.down, 0, 0);
      await t.mouse(MouseKind.drag, 3, 1);
      await t.pump();
      controller.jumpTo(2);
      // no time passes: the position told the area, which looks again once
      // the frame has laid the view out
      await t.pump();
      await t.pump();
      expect(marked(t, 0, 7), 'xxxxxx.');
      expect(marked(t, 1, 7), 'xxxx...');
      await t.mouse(MouseKind.up, 3, 1);
    });

    testTwk('past the bottom edge it scrolls a row each 50 ms, and stops '
        'at the release', (t) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await t.pumpWidget(view(controller), size: (10, 6));
      await t.mouse(MouseKind.down, 0, 0);
      await t.mouse(MouseKind.drag, 3, 3);
      await t.pump();
      final first = controller.offset;
      expect(first, 1);
      // 17 ms of the pump above, and 30 more
      await t.pump(const Duration(milliseconds: 30));
      expect(controller.offset, first);
      await t.pump(const Duration(milliseconds: 20));
      expect(controller.offset, first + 1);
      await t.pump(const Duration(milliseconds: 100));
      expect(controller.offset, first + 3);
      await t.mouse(MouseKind.up, 3, 3);
      final stopped = controller.offset;
      await t.pump(const Duration(milliseconds: 500));
      expect(controller.offset, stopped);
    });

    testTwk('it stops at the end of the content, and with no timer left '
        'once released', (t) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await t.pumpWidget(view(controller), size: (10, 6));
      final before = t.clock.pendingTimers;
      await t.mouse(MouseKind.down, 0, 0);
      await t.mouse(MouseKind.drag, 3, 3);
      await t.pump(const Duration(seconds: 3));
      expect(controller.offset, 17);
      await t.mouse(MouseKind.up, 3, 3);
      await t.pump();
      expect(t.clock.pendingTimers, before);
    });
  });
}
