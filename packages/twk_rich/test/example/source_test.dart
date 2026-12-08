// The viewer of example/source.dart: code over an EditableSourceDocument
// that a key edits while it is shown, and JSON as a tree.
import 'package:test/test.dart';
import 'package:twk_test/twk_test.dart';

import '../../example/source.dart' show SourceViewer;

const _dart = 'void main() {\n  print(1);\n}\n';

void main() {
  testTwk('a file of code shows with its numbers, and a key edits it', (
    t,
  ) async {
    await t.pumpWidget(const SourceViewer('main.dart', _dart), size: (50, 8));
    expect(t.lines[0], contains('main.dart'));
    expect(t.lines[1], contains('void main() {'));
    expect(t.lines[1], contains('1'));

    await t.press('a');
    await t.pump();
    expect(t.lines[1], contains('// a line added by the viewer'));
    expect(t.lines[2], contains('void main() {'));

    await t.press('d');
    await t.pump();
    expect(t.lines[1], contains('void main() {'));
    expect(t.lines.join('\n'), isNot(contains('a line added')));
  });

  testTwk('a .json file shows as a tree', (t) async {
    await t.pumpWidget(
      const SourceViewer('data.json', '{"name": "twk", "tags": [1, 2]}'),
      size: (50, 8),
    );
    expect(t.lines[0], contains('JSON'));
    expect(t.lines.join('\n'), contains('name'));
    expect(t.lines.join('\n'), contains('"twk"'));
  });
}
