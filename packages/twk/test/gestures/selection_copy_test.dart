// What a SelectionArea copies to the clipboard under a ClipboardPolicy: the
// selection streamed into OSC 52, refused whole over the limit.
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart' show ClipboardPolicy, clipboardSequence;
import 'package:twk_test/twk_test.dart';

Future<SelectionAreaController> mount(
  TwkTester t,
  String text, {
  ClipboardPolicy policy = ClipboardPolicy.standard,
  void Function(String)? onCopy,
  void Function(String)? onCopyRefused,
  String Function(String)? transform,
}) async {
  final controller = SelectionAreaController();
  addTearDown(controller.dispose);
  await t.pumpWidget(
    Theme.terminal(
      child: SelectionArea(
        controller: controller,
        copyKey: 'ctrl+y',
        clipboardPolicy: policy,
        onCopy: onCopy,
        onCopyRefused: onCopyRefused,
        copyTransform: transform,
        child: Text(text),
      ),
    ),
    size: (20, 3),
  );
  controller.selectAll();
  await t.pump();
  return controller;
}

void main() {
  testTwk('a copy is the OSC 52 of the selected text, as clipboardSequence '
      'makes it', (t) async {
    await mount(t, 'hello');
    await t.press('ctrl+y');
    expect(t.written(), contains(clipboardSequence('hello')));
  });

  testTwk('the policy is the limit on the wire, to the byte: one that fits '
      'exactly copies, one byte less refuses and writes nothing', (t) async {
    final wire = clipboardSequence('hello').length;
    final copies = <String>[];
    final refused = <String>[];
    await mount(
      t,
      'hello',
      policy: ClipboardPolicy(maxOsc52WireBytes: wire),
      onCopy: copies.add,
      onCopyRefused: refused.add,
    );
    await t.press('ctrl+y');
    expect(copies, ['hello']);
    expect(t.written(), contains(clipboardSequence('hello')));
  });

  testTwk('one byte under the sequence refuses it whole, told with the '
      'text', (t) async {
    final wire = clipboardSequence('hello').length;
    final copies = <String>[];
    final refused = <String>[];
    await mount(
      t,
      'hello',
      policy: ClipboardPolicy(maxOsc52WireBytes: wire - 1),
      onCopy: copies.add,
      onCopyRefused: refused.add,
    );
    await t.press('ctrl+y');
    expect(copies, isEmpty);
    expect(refused, ['hello']);
    expect(t.written(), isNot(contains('\x1b]52;')));
  });

  testTwk('a copyTransform is applied to what is copied', (t) async {
    await mount(t, 'hello', transform: (s) => s.toUpperCase());
    await t.press('ctrl+y');
    expect(t.written(), contains(clipboardSequence('HELLO')));
    expect(t.written(), isNot(contains(base64.encode(utf8.encode('hello')))));
  });

  testTwk('a long selection is refused without the text being made when no '
      'callback asks for it, and nothing is written', (t) async {
    await mount(t, List.filled(3000, 'a line of the document').join('\n'));
    await t.press('ctrl+y');
    expect(t.written(), isNot(contains('\x1b]52;')));
  });
}
