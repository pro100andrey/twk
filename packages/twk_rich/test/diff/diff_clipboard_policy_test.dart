// DiffView's own Ctrl+C reads the ClipboardPolicy the view is given: a copy
// over the default's bound (74 KB on the wire) is refused, and one under a
// policy that lets it through is written.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

const _roomy = ClipboardPolicy(maxOsc52WireBytes: 1 << 30);

// some 160 KB on each side: over the default, its base64 more so
String _text({required bool after}) => [
  for (var i = 0; i < 4000; i++)
    if (i.isEven && after) 'changed $i ${'y' * 30}' else 'line $i ${'x' * 30}',
].join('\n');

void main() {
  for (final roomy in [false, true]) {
    final verdict = roomy ? 'written under a roomy policy' : 'refused';
    final policy = roomy ? _roomy : ClipboardPolicy.standard;

    testTwk('DiffView: Ctrl+C of a large selection is $verdict', (t) async {
      final area = SelectionAreaController();
      final c = DiffController(selectionArea: area);
      addTearDown(area.dispose);
      addTearDown(c.dispose);
      await t.pumpWidget(
        Theme.terminal(
          child: SelectionArea(
            controller: area,
            child: DiffView.document(
              DiffDocument.between(
                SourceDocument.fromString(_text(after: false)),
                SourceDocument.fromString(_text(after: true)),
              ),
              autofocus: true,
              controller: c,
              clipboardPolicy: policy,
            ),
          ),
        ),
        size: (40, 6),
      );
      c.selectAll();
      await t.pump();
      final from = t.terminal.frames.length;
      await t.press('ctrl+c');
      await t.pump();
      expect(t.written(since: from).contains('\x1b]52;'), roomy);
    });
  }
}
