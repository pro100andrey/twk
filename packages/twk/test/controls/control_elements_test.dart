// What a control puts in the element tree: a Button is its own node of the
// focus tree, of the semantics and of the arena of the taps, and its chip's
// press and hover are its own, so that it is a few elements, not a Pressable,
// a PressChip and a Semantics between a Button and its text; a TextField's
// two layers of hinted keys are one element each.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_test/twk_test.dart';

final GlobalKey _view = GlobalKey();

/// The widget types of the elements below [context], itself too.
List<String> _types(BuildContext context) {
  final types = <String>[];
  void visit(Element e) {
    types.add(e.widget.runtimeType.toString());
    e.visitChildren(visit);
  }

  visit(context as Element);
  return types;
}

void main() {
  testTwk('a Button is six elements: the control, its layer of keys, the '
      'focus marker, the mouse, the chip and its text', (t) async {
    await t.pumpWidget(
      Row(
        children: [
          Button('Save', key: _view, onPressed: () {}),
        ],
      ),
      size: (20, 1),
    );
    final types = _types(_view.currentContext!);
    expect(types, [
      'Button',
      'KeyBindings',
      '_FocusMarker',
      'PointerTarget',
      '_DecoratedBox',
      'Text',
    ]);
  });

  testTwk('a Checkbox is its own node of the focus tree, of the taps and of '
      'the semantics: its layer of keys, the focus marker, the mouse and '
      'its text below it', (t) async {
    await t.pumpWidget(
      Row(
        children: [
          Checkbox(
            key: _view,
            value: true,
            label: 'Wrap',
            onChanged: (_) {},
          ),
        ],
      ),
      size: (20, 1),
    );
    expect(_types(_view.currentContext!), [
      'Checkbox',
      'KeyBindings',
      '_FocusMarker',
      'PointerTarget',
      'Text',
    ]);
  });

  testTwk('a Switch adds the element of its knob running, and no more', (
    t,
  ) async {
    await t.pumpWidget(
      Row(
        children: [
          Switch(key: _view, value: true, label: 'Wi-Fi', onChanged: (_) {}),
        ],
      ),
      size: (20, 1),
    );
    final types = _types(_view.currentContext!);
    expect(types.take(4), [
      'Switch',
      'KeyBindings',
      '_FocusMarker',
      'PointerTarget',
    ]);
    expect(types, isNot(contains('Semantics')));
    expect(types, isNot(contains('Pressable')));
  });

  testTwk('a tappable ListTile has no Semantics, MouseRegion or Pressable '
      'between it and its row', (t) async {
    await t.pumpWidget(
      Row(
        children: [
          Expanded(
            child: ListTile(
              key: _view,
              title: const Text('notes'),
              onTap: () {},
            ),
          ),
        ],
      ),
      size: (20, 1),
    );
    final types = _types(_view.currentContext!);
    expect(types.take(5), [
      'ListTile',
      '_TappableTile',
      'KeyBindings',
      '_FocusMarker',
      'PointerTarget',
    ]);
    for (final gone in ['Semantics', 'MouseRegion', 'Pressable']) {
      expect(types, isNot(contains(gone)));
    }
  });

  testTwk('a TextField has one element for each of its two layers of '
      'hinted keys, and none of an Actions or a Shortcuts', (t) async {
    await t.pumpWidget(
      Row(
        children: [
          SizedBox(width: 10, child: TextField(key: _view)),
        ],
      ),
      size: (20, 1),
    );
    final types = _types(_view.currentContext!);
    expect(types.where((type) => type == 'HintedKeys'), hasLength(2));
    expect(types, isNot(contains('Actions')));
    expect(types, isNot(contains('Shortcuts')));
    expect(types, isNot(contains('ListenableBuilder')));
  });

  testTwk(
    "a Focus below a control takes its keys through the control's layer",
    (t) async {
      var pressed = 0;
      await t.pumpWidget(
        Pressable(
          bindings: {'x': () => pressed++},
          builder: (context, focused) =>
              const Focus(autofocus: true, child: Text('inner')),
        ),
        size: (20, 1),
      );
      await t.pump();
      await t.press('x');
      expect(pressed, 1);
    },
  );
}
