// A view's own Ctrl+C reads the ClipboardPolicy the view is given: a copy
// over the default's bound (74 KB on the wire) is refused, and one under a
// policy that lets it through is written.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

const _roomy = ClipboardPolicy(maxOsc52WireBytes: 1 << 30);

// some 160 KB: over the default, its base64 more so
final String _text = [
  for (var i = 0; i < 4000; i++) 'line $i ${'x' * 30}',
].join('\n');

void main() {
  for (final roomy in [false, true]) {
    final verdict = roomy ? 'written under a roomy policy' : 'refused';
    final policy = roomy ? _roomy : ClipboardPolicy.standard;

    Future<void> copies(
      TwkTester t,
      SelectionAreaController area,
      RichDocumentController controller,
      Widget view,
    ) async {
      addTearDown(area.dispose);
      addTearDown(controller.dispose);
      await t.pumpWidget(
        Theme.terminal(
          child: SelectionArea(controller: area, child: view),
        ),
        size: (40, 6),
      );
      controller.selectAll();
      await t.pump();
      final from = t.terminal.frames.length;
      await t.press('ctrl+c');
      await t.pump();
      expect(t.written(since: from).contains('\x1b]52;'), roomy);
    }

    testTwk('CodeView: Ctrl+C of a large selection is $verdict', (t) async {
      final area = SelectionAreaController();
      final c = CodeController(selectionArea: area);
      await copies(
        t,
        area,
        c,
        CodeView(
          _text,
          autofocus: true,
          controller: c,
          clipboardPolicy: policy,
        ),
      );
    });

    testTwk('MarkdownView: Ctrl+C of a large selection is $verdict', (t) async {
      final area = SelectionAreaController();
      final c = MarkdownController(selectionArea: area);
      await copies(
        t,
        area,
        c,
        MarkdownView(
          _text.replaceAll('\n', '\n\n'),
          autofocus: true,
          controller: c,
          clipboardPolicy: policy,
        ),
      );
    });
  }
}
