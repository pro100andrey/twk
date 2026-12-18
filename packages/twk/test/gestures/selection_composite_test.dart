// A SelectableComposite in a SelectionArea: a surface with widgets inside
// it (a list of Texts) that selects for itself, its children left out of
// the walk, and that reports the positions it scrolls by, so that a drag
// past its edge scrolls them and what the wheel scrolls under the mouse
// is followed, with no scrollSelectionBy of its own.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_test/twk_test.dart';

import 'text_surface.dart';

final List<String> lines = [for (var i = 0; i < 20; i++) 'line $i'];

/// Its own text is the lines in capitals, one row each, as the list inside
/// shows them in the offset of [controller]: a drag in it selects that text,
/// never the `Text`s of the list.
final class Composite extends SingleChildRenderObjectWidget {
  const Composite({
    required this.controller,
    required Widget super.child,
    this.scrolls = true,
    super.key,
  });

  final ScrollController controller;
  final bool scrolls;

  @override
  SingleChildRenderObjectElement createElement() => OneChildElement(this);

  @override
  RenderComposite createRenderObject(BuildContext context) =>
      RenderComposite(controller, scrolls);

  @override
  void updateRenderObject(BuildContext context, RenderComposite renderObject) {
    renderObject.scrolls = scrolls;
  }
}

final class RenderComposite extends RenderTextSurface
    with RenderObjectWithChildMixin, SelectableComposite {
  RenderComposite(this.controller, this.scrolls);

  final ScrollController controller;
  bool scrolls;
  final String text = [for (final l in lines) l.toUpperCase()].join('\n');

  @override
  String get selectableText => text;

  @override
  (int, int) selectableRangeAt(int x, int y) {
    final row = (y + (controller.hasClients ? controller.offset : 0)).clamp(
      0,
      lines.length - 1,
    );
    var start = 0;
    for (var i = 0; i < row; i++) {
      start += lines[i].length + 1;
    }
    final end = start + lines[row].length;
    if (x < 0) {
      return (start, start);
    }
    if (x >= lines[row].length) {
      return (end, end);
    }
    return (start + x, start + x + 1);
  }

  @override
  void visitSelectionScrollPositions(void Function(ScrollPosition) visit) {
    if (scrolls && controller.hasClients) {
      visit(controller.position);
    }
  }

  @override
  void performLayout(BoxConstraints c) {
    final child = this.child!..layout(c, parentUsesSize: true);
    child.parentData
      ..dx = 0
      ..dy = 0;
    width = child.width;
    height = child.height;
  }

  @override
  void paint(PaintContext ctx) => paintChild(ctx, child!);
}

Widget list(ScrollController controller) => SingleChildScrollView(
  controller: controller,
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [for (final l in lines) Text(l)],
  ),
);

Widget app(
  ScrollController controller,
  List<String> copies, {
  bool excluded = false,
  bool scrolls = true,
  SelectionAreaController? selection,
}) => Theme.terminal(
  child: SelectionArea(
    controller: selection,
    onCopy: copies.add,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 3,
          child: Composite(
            controller: controller,
            scrolls: scrolls,
            child: excluded
                ? ExcludeSelection(child: list(controller))
                : list(controller),
          ),
        ),
      ],
    ),
  ),
);

void main() {
  group('a SelectableComposite', () {
    testTwk('selects for itself: the Texts inside it do not take the drag', (
      t,
    ) async {
      final copies = <String>[];
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await t.pumpWidget(app(controller, copies), size: (10, 6));
      await t.mouse(MouseKind.down, 0, 0);
      await t.mouse(MouseKind.drag, 3, 1);
      await t.mouse(MouseKind.up, 3, 1);
      await t.pump();
      expect(copies, ['LINE 0\nLINE']);
    });

    testTwk('a drag past its edge scrolls the position it reports, a row '
        'each 50 ms, and stops at the release', (t) async {
      final copies = <String>[];
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await t.pumpWidget(
        app(controller, copies, excluded: true),
        size: (10, 6),
      );
      await t.mouse(MouseKind.down, 0, 0);
      await t.mouse(MouseKind.drag, 3, 4);
      await t.pump();
      final first = controller.offset;
      expect(first, greaterThan(0));
      await t.pump(const Duration(milliseconds: 50));
      expect(controller.offset, greaterThan(first));
      await t.mouse(MouseKind.up, 3, 4);
      final stopped = controller.offset;
      await t.pump(const Duration(milliseconds: 200));
      expect(controller.offset, stopped);
    });

    testTwk('what the wheel scrolls under a mouse that stays is selected '
        'on to', (t) async {
      final copies = <String>[];
      final controller = ScrollController();
      final selection = SelectionAreaController();
      addTearDown(controller.dispose);
      addTearDown(selection.dispose);
      await t.pumpWidget(
        app(controller, copies, excluded: true, selection: selection),
        size: (10, 6),
      );
      await t.mouse(MouseKind.down, 0, 0);
      await t.mouse(MouseKind.drag, 3, 1);
      await t.pump();
      expect(selection.text, 'LINE 0\nLINE');
      controller.jumpTo(2);
      // no release, no time: the position told the area
      await t.pump();
      await t.pump();
      expect(selection.text, 'LINE 0\nLINE 1\nLINE 2\nLINE');
      await t.mouse(MouseKind.up, 3, 1);
    });

    testTwk('a position it reports only after the drag began is scrolled by '
        'too', (t) async {
      final copies = <String>[];
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await t.pumpWidget(
        app(controller, copies, excluded: true, scrolls: false),
        size: (10, 6),
      );
      await t.mouse(MouseKind.down, 0, 0);
      await t.mouse(MouseKind.drag, 3, 1);
      await t.pump();
      // the list's position is there now, as one built late is
      await t.pumpWidget(
        app(controller, copies, excluded: true),
        size: (10, 6),
      );
      await t.mouse(MouseKind.drag, 3, 4);
      await t.pump();
      expect(controller.offset, greaterThan(0));
      await t.mouse(MouseKind.up, 3, 4);
    });

    testTwk('one that reports no position scrolls by the Scrollable around '
        'it', (t) async {
      final copies = <String>[];
      final outer = ScrollController();
      final inner = ScrollController();
      addTearDown(outer.dispose);
      addTearDown(inner.dispose);
      await t.pumpWidget(
        Theme.terminal(
          child: SelectionArea(
            onCopy: copies.add,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 3,
                  child: SingleChildScrollView(
                    controller: outer,
                    child: SizedBox(
                      height: 30,
                      child: Composite(
                        controller: inner,
                        scrolls: false,
                        child: const ExcludeSelection(child: Text('x')),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        size: (10, 6),
      );
      await t.mouse(MouseKind.down, 0, 0);
      await t.mouse(MouseKind.drag, 3, 4);
      await t.pump();
      expect(outer.offset, greaterThan(0));
      await t.mouse(MouseKind.up, 3, 4);
    });
  });
}
