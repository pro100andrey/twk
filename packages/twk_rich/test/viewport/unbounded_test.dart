// A viewport-mode RichViewport (or MarkdownView) in a parent that sets no
// maximum height, as a SingleChildScrollView does, is told of with a message
// naming `mode: RichScrollMode.inline`; inline in such a parent shows all.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

const _markdown = '# Title\n\nbody text\n\n- one\n- two\n';

void main() {
  testTwk('a MarkdownView in a SingleChildScrollView names the inline mode', (
    t,
  ) async {
    await t.pumpWidget(
      const SingleChildScrollView(child: MarkdownView(_markdown)),
      size: (20, 6),
    );
    final [error] = t.takeErrors();
    expect('${error.error}', contains('RichViewport'));
    expect('${error.error}', contains('MarkdownView'));
    expect('${error.error}', contains('mode: RichScrollMode.inline'));
  });

  testTwk('a RichViewport in a SingleChildScrollView names the inline mode', (
    t,
  ) async {
    await t.pumpWidget(
      SingleChildScrollView(
        child: RichViewport(
          document: ListDocument([
            TextDocItem(
              key: 0,
              panes: [
                DocPane(
                  id: 0,
                  content: const SpanDocContent([('text', Pen())]),
                  rawText: 'text',
                ),
              ],
            ),
          ]),
        ),
      ),
      size: (20, 6),
    );
    final [error] = t.takeErrors();
    expect('${error.error}', contains('mode: RichScrollMode.inline'));
  });

  testTwk('a MarkdownView inline in a SingleChildScrollView shows all of it', (
    t,
  ) async {
    await t.pumpWidget(
      const SingleChildScrollView(
        child: MarkdownView(_markdown, mode: RichScrollMode.inline),
      ),
      size: (20, 12),
    );
    final text = t.lines.join('\n');
    expect(text, contains('Title'));
    expect(text, contains('body text'));
    expect(text, contains('two'));
    expect(t.logs.records.map((r) => r.message), isEmpty);
  });
}
