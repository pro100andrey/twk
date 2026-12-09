// The width of a line of a CodeDocument is measured where the line is, in
// the source's own string or bytes: a plain line makes no string.
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/src/highlight/code_document.dart';
import 'package:twk_rich/twk_rich.dart';

final _segmenter = TextSegmenter();

final _paint = CodePaint(
  syntax: SyntaxTheme.from(const ThemeData.terminal(Brightness.dark)),
  numbers: null,
  first: 1,
  signs: false,
  tabWidth: 4,
  wrap: TextWrap.none,
  segmenter: _segmenter,
);

SourceDocument _bytes(String text) =>
    SourceDocument.fromUtf8(Uint8List.fromList(utf8.encode(text)));

CodeDocument _over(SourceDocument doc) => CodeDocument()
  ..update(
    source: doc,
    language: Language.plain,
    paint: _paint,
    madeWith: 0,
    lit: const {},
    signs: const {},
  );

// the columns of a line as a string is measured: each tab to the next stop
int _reference(String line) {
  var column = 0;
  var run = 0;
  for (var i = line.indexOf('\t'); i >= 0; i = line.indexOf('\t', run)) {
    column += _segmenter.width(line.substring(run, i));
    column += 4 - column % 4;
    run = i + 1;
  }
  return column + _segmenter.width(line.substring(run));
}

void main() {
  const mixed = [
    '',
    'plain ascii',
    '\tindented',
    'a\tb\t\tc',
    '  \t  x',
    'wide 日本語 text',
    'é combining',
    '😀 surrogates 😀',
    'tab\t日本\tend',
    'control \u0001 char',
    'del \u007f char',
    'ünïcode',
  ];

  test('the width of each line is the same from a string and from bytes', () {
    for (final line in mixed) {
      final want = _reference(line);
      expect(
        _over(SourceDocument.fromString(line)).knownMaxWidth,
        want,
        reason: line,
      );
      expect(_over(_bytes(line)).knownMaxWidth, want, reason: line);
    }
  });

  test('the widest of many mixed lines is the same from both', () {
    final text = [for (var i = 0; i < 3000; i++) mixed[i % mixed.length]]
        .join('\n');
    final want = mixed.map(_reference).reduce((a, b) => a > b ? a : b);
    for (final doc in [SourceDocument.fromString(text), _bytes(text)]) {
      final d = _over(doc);
      final job = CodeWidthJob(d);
      while (!job.isDone) {
        job.step(4096);
      }
      expect(d.knownMaxWidth, want);
    }
  });

  test('measuring a string document of plain lines makes no string', () {
    final text = [
      for (var i = 0; i < 5000; i++) '\tint v$i = $i; // x',
    ].join('\n');
    final doc = SourceDocument.fromString(text);
    final d = _over(doc);
    final job = CodeWidthJob(d);
    while (!job.isDone) {
      job.step(4096);
    }
    expect(d.knownMaxWidth, greaterThan(0));
    expect(doc.linesMade, 0);
  });

  test('measuring a document of bytes of plain lines makes no string', () {
    final text = [for (var i = 0; i < 5000; i++) '\tint v$i;'].join('\n');
    final doc = _bytes(text);
    final d = _over(doc);
    final job = CodeWidthJob(d);
    while (!job.isDone) {
      job.step(4096);
    }
    expect(doc.linesMade, 0);
  });
}
