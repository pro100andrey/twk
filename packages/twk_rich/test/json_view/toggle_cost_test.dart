// What a toggle of a container costs: what it changes. Folding and
// expanding an array of 100k numbers must not give the viewport's height
// index a number for each row (400 KB a toggle), as it did.
import 'package:test/test.dart';
import 'package:twk/twk.dart' show Element;
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

void main() {
  testTwk('expanding 100k rows holds no height array for them', (t) async {
    final c = JsonController();
    addTearDown(c.dispose);
    await t.pumpWidget(
      JsonView(
        value: {
          'items': [for (var i = 0; i < 100000; i++) i],
        },
        controller: c,
      ),
      size: (40, 10),
    );
    RenderRichViewport? viewport;
    void walk(Element e) {
      if (e.renderObject case final RenderRichViewport r) {
        viewport = r;
      }
      e.visitChildren(walk);
    }

    find.byType(RichViewport).evaluate().single.visitChildren(walk);
    final index = viewport!.heightIndex!;
    for (var k = 0; k < 3; k++) {
      c.toggle(r'$.items');
      await t.pump();
      c.toggle(r'$.items');
      await t.pump();
    }
    c.toggle(r'$.items');
    await t.pump();
    expect(index.count, greaterThan(100000));
    // the chunks of the run hold one height each; those of the rows
    // painted, measured, and the two cut at its ends, hold arrays
    expect(index.materializedChunks, lessThan(8));
  });
}
