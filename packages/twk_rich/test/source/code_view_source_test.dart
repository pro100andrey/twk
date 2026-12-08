// CodeView over a SourceDocument: what it shows, selects and copies is what
// the string shows, a file of bytes is opened by its index, and the widest
// line of a large one is found in the background.
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/src/highlight/code_document.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

SourceDocument bytes(String text) =>
    SourceDocument.fromUtf8(Uint8List.fromList(utf8.encode(text)));

const multibyte = 'var s = "héllo";\r\n// 日本語 ünï\r\nint x = 1;\r\n';

final _paint = CodePaint(
  syntax: SyntaxTheme.from(const ThemeData.terminal(Brightness.dark)),
  numbers: null,
  first: 1,
  signs: false,
  tabWidth: 4,
  wrap: TextWrap.none,
  segmenter: TextSegmenter(),
);

void main() {
  Future<(List<String>, String)> shown(
    TwkTester t,
    Widget Function(Widget) wrap,
  ) async {
    final area = SelectionAreaController();
    addTearDown(area.dispose);
    await t.pumpWidget(
      Theme.terminal(
        child: SelectionArea(controller: area, child: wrap(const SizedBox())),
      ),
      size: (30, 5),
    );
    area.selectAll();
    await t.pump();
    return ([...t.lines], area.text);
  }

  testTwk('a document of UTF-8 shows, selects and copies as the string does', (
    t,
  ) async {
    final fromString = await shown(
      t,
      (_) => const CodeView(multibyte, language: dartLanguage, autofocus: true),
    );
    final fromBytes = await shown(
      t,
      (_) => CodeView.source(
        bytes(multibyte),
        language: dartLanguage,
        autofocus: true,
      ),
    );
    expect(fromBytes.$1, fromString.$1);
    expect(fromBytes.$1.first, 'var s = "héllo";');
    expect(fromBytes.$2, fromString.$2);
    expect(fromBytes.$2, 'var s = "héllo";\n// 日本語 ünï\nint x = 1;');
  });

  testTwk('a file of 100000 lines is shown from its index', (t) async {
    final doc = bytes(
      [for (var i = 0; i < 100000; i++) 'int v$i = $i;'].join('\n'),
    );
    await t.pumpWidget(
      Theme.terminal(child: CodeView.source(doc, language: dartLanguage)),
      size: (30, 5),
    );
    expect(t.lines.take(2), ['int v0 = 0;', 'int v1 = 1;']);
    // the last lines are far from what was lexed: the jump finds them
    final c = CodeController();
    addTearDown(c.dispose);
    await t.pumpWidget(
      Theme.terminal(
        child: CodeView.source(doc, language: dartLanguage, controller: c),
      ),
      size: (30, 5),
    );
    c.scrollToLine(100000);
    await t.pump();
    expect(t.lines[4], 'int v99999 = 99999;');
  });

  test(
    'a document of 100000 lines has no line made until one is asked for',
    () {
      final doc = bytes(
        [for (var i = 0; i < 100000; i++) 'int v$i = $i;'].join('\n'),
      );
      final d = CodeDocument()
        ..update(
          source: doc,
          language: dartLanguage,
          paint: _paint,
          madeWith: 0,
          lit: const {},
          signs: const {},
        );
      expect(d.itemCount, 100000);
      expect(d.estimateHeight(5, 20), 1);
      expect(doc.linesMade, 0);
      // a line in view: itself, and the lines before it in its checkpoint
      d.source!.lineTokens(70);
      expect(doc.linesMade, lessThanOrEqualTo(71));
    },
  );

  test('knownMaxWidth of a large document is what is seen, then what the '
      'background job measured', () {
    final lines = [
      for (var i = 0; i < 5000; i++) 'short $i',
    ];
    lines[3000] = 'x' * 70;
    final doc = bytes(lines.join('\n'));
    final d = CodeDocument()
      ..update(
        source: doc,
        language: Language.plain,
        paint: _paint,
        madeWith: 0,
        lit: const {},
        signs: const {},
      );
    expect(d.knownMaxWidth, 0);
    final job = CodeWidthJob(d);
    var notified = 0;
    d.addListener(() => notified++);
    expect(job.isDone, isFalse);
    job.step(100);
    expect(d.isMeasured, isFalse);
    expect(d.knownMaxWidth, lessThan(70));
    while (!job.isDone) {
      job.step(4000);
    }
    expect(d.knownMaxWidth, 70);
    expect(notified, 1);
    // read in place: no line string made
    expect(doc.linesMade, 0);
  });
}
