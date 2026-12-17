// What a control puts in the render tree over its face: one render object
// for its mouse (a listener and a hover region in one, `RenderPointer`),
// not a Listener, a MouseRegion and another Listener of their own each,
// with the press, the hover and the hand it had as three.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_test/twk_test.dart';

final GlobalKey _view = GlobalKey();

int _count(String name) =>
    RegExp(
          name,
        )
        .allMatches(
          _view.currentContext!.findRenderObject()!.describe().toStringDeep(),
        )
        .length;

void main() {
  testTwk('a Button has two mouse render objects, the control and its chip', (
    t,
  ) async {
    await t.pumpWidget(
      Row(
        key: _view,
        children: [Button('Save', onPressed: () {})],
      ),
      size: (20, 1),
    );
    expect(_count('RenderPointer'), 2);
    expect(_count('RenderMouseRegion'), 0);
  });

  testTwk('a Checkbox has one, a disabled Button the control only', (t) async {
    await t.pumpWidget(
      Column(
        key: _view,
        children: [
          Checkbox(value: false, onChanged: (_) {}, label: 'ok'),
          const Button('No', onPressed: null),
        ],
      ),
      size: (20, 2),
    );
    expect(_count('RenderMouseRegion'), 0);
    expect(_count('RenderPointer'), 2);
  });

  testTwk('one object hears the press and the hover of a Button', (t) async {
    var pressed = 0;
    await t.pumpWidget(
      Row(
        key: _view,
        children: [Button('Save', onPressed: () => pressed++)],
      ),
      size: (20, 1),
    );
    await t.mouse(MouseKind.move, 2, 0);
    await t.pump();
    await t.click(2, 0);
    expect(pressed, 1);
    await t.mouse(MouseKind.move, 15, 0);
    await t.pump();
    await t.click(15, 0);
    expect(pressed, 1);
  });
}
