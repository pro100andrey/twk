// CodeView over an EditableSourceDocument: it stays live while the document
// is edited, without a rebuild of the widget: the rows, the colours the
// highlighter gives them, the numbers of the gutter and the changes the
// document tells the viewport.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/src/highlight/code_document.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

final _paint = CodePaint(
  syntax: SyntaxTheme.from(const ThemeData.terminal(Brightness.dark)),
  numbers: null,
  first: 1,
  signs: false,
  tabWidth: 4,
  wrap: TextWrap.none,
  segmenter: TextSegmenter(),
);

CodeDocument _document(EditableSourceDocument doc) => CodeDocument()
  ..update(
    source: doc,
    language: dartLanguage,
    paint: _paint,
    madeWith: 0,
    lit: const {},
    signs: const {},
  );

void main() {
  testTwk('rows and colours follow edits made through the document', (t) async {
    final doc = EditableSourceDocument('int a = 1;\nint b = 2;\nint c = 3;');
    await t.pumpWidget(
      Theme.terminal(
        child: CodeView.source(doc, language: dartLanguage),
      ),
      size: (20, 6),
    );
    expect(t.lines.take(3), ['int a = 1;', 'int b = 2;', 'int c = 3;']);
    final type = t.cell(0, 0).fgColor;
    expect(t.cell(0, 2).fgColor, type);

    // a line in at the top, and text in the middle of one
    doc.insert(0, 'x\n');
    await t.pump();
    expect(t.lines.take(4), ['x', 'int a = 1;', 'int b = 2;', 'int c = 3;']);
    expect(t.cell(0, 1).fgColor, type);
    doc.replaceRange(doc.lineStart(2) + 4, doc.lineStart(2) + 5, 'bb');
    await t.pump();
    expect(t.lines[2], 'int bb = 2;');

    // a comment opened at the top colours the lines under it, and closing it
    // in the middle gives the lines after it their colours back
    doc.insert(0, '/* ');
    await t.pump();
    final comment = t.cell(0, 2).fgColor;
    expect(comment, isNot(type));
    expect(t.cell(0, 3).fgColor, comment);
    final close = doc.lineStart(2);
    doc.insert(close, '*/ ');
    await t.pump();
    expect(t.lines[2], '*/ int bb = 2;');
    expect(t.cell(0, 1).fgColor, comment);
    expect(t.cell(3, 2).fgColor, type);
    expect(t.cell(0, 3).fgColor, type);

    // lines taken out
    doc.replaceRange(doc.lineStart(1), doc.lineStart(3), '');
    await t.pump();
    expect(t.lines.take(3), ['/* x', 'int c = 3;', '']);
    expect(t.cell(0, 1).fgColor, comment);
  });

  testTwk('the numbers of the gutter widen as lines are added', (t) async {
    final doc = EditableSourceDocument(
      [for (var i = 1; i <= 9; i++) 'l$i'].join('\n'),
    );
    await t.pumpWidget(
      Theme.terminal(
        child: CodeView.source(
          doc,
          language: dartLanguage,
          lineNumbers: true,
        ),
      ),
      size: (14, 12),
    );
    expect(t.lines.take(2), ['1 l1', '2 l2']);
    doc.insert(doc.length, '\nl10\nl11');
    await t.pump();
    expect(t.lines.take(3), [' 1 l1', ' 2 l2', ' 3 l3']);
    expect(t.lines[10], '11 l11');
    doc.replaceRange(doc.lineStart(3), doc.length, '');
    await t.pump();
    expect(t.lines.take(4), ['1 l1', '2 l2', '3 l3', '']);
  });

  testTwk('a CodeView over another document or over a string lets go', (
    t,
  ) async {
    final doc = EditableSourceDocument('a\nb');
    await t.pumpWidget(
      Theme.terminal(child: CodeView.source(doc)),
      size: (6, 3),
    );
    expect(t.lines.take(2), ['a', 'b']);
    await t.pumpWidget(
      const Theme.terminal(child: CodeView('one\ntwo')),
      size: (6, 3),
    );
    expect(t.lines.take(2), ['one', 'two']);
    // nobody listens to the document any more: editing it is harmless
    doc.insert(0, 'x\n');
    await t.pump();
    expect(t.lines.take(2), ['one', 'two']);
    final other = EditableSourceDocument('p\nq');
    await t.pumpWidget(
      Theme.terminal(child: CodeView.source(other)),
      size: (6, 3),
    );
    other.insert(0, 'z');
    await t.pump();
    expect(t.lines.take(2), ['zp', 'q']);
  });

  test('the document tells the viewport what an edit replaced', () {
    final doc = EditableSourceDocument('a\nb\nc\nd');
    final d = _document(doc);
    var told = 0;
    d.addListener(() => told++);
    final v = d.version;
    // `b` and `c` made into three lines
    doc.replaceRange(doc.lineStart(1), doc.lineStart(3) - 1, 'x\ny\nz');
    expect(told, 1);
    expect(d.itemCount, 5);
    expect(d.changesSince(v)!.map((c) => '$c'), [
      'DocChange(${v + 1}, 1, 2, 3)',
    ]);
    // a line break at the end of the text hides the line it ends in
    doc.insert(doc.length, '\n');
    expect(d.itemCount, 5);
    doc.insert(doc.length, 'e');
    expect(d.itemCount, 6);
    expect(d.changesSince(v)!.length, 3);
    // the same document given again is the one already shown
    d.update(
      source: doc,
      language: dartLanguage,
      paint: _paint,
      madeWith: 0,
      lit: const {},
      signs: const {},
    );
    expect(d.version, v + 3);
    d.dispose();
    doc.insert(0, 'late');
  });

  test('an edit that is not in the viewport is no work for it', () {
    final doc = EditableSourceDocument(
      [for (var i = 0; i < 100000; i++) 'int v$i = $i;'].join('\n'),
    );
    final d = _document(doc);
    addTearDown(d.dispose);
    expect(d.itemCount, 100000);
    final tokens = d.source!..lineTokens(3);
    final made = doc.linesMade;
    doc.insert(0, 'new\n');
    expect(d.itemCount, 100001);
    expect(doc.lastEditNodes, lessThan(20));
    tokens.lineTokens(3);
    // the lines up to line 3 lexed again, no others
    expect(doc.linesMade - made, lessThanOrEqualTo(5));
  });
}
