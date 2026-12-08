// A string-backed document is highlighted where its text is: the scanner
// reads a range of the document's string, so no line string is made, neither
// by the document nor by the scanner (`linesMade`, `linesSliced`).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';

import 'samples_test.dart' show samples;

String _source(int lines) => [
  for (var i = 0; i < lines; i++)
    switch (i % 6) {
      0 => 'class Thing$i extends Base<int> {',
      1 => r"  final String name = 'a $i \u{1F600} \x41';",
      2 => '  /* a /* nested */ comment */ int run(int x) => x + 0x1F;',
      3 => '  List<Map<String, int>> make() => foo<int>(1.5e3, 2);',
      4 => '  // a line comment @annotation #symbol',
      _ => '}',
    },
].join('\n');

List<List<Token>> _allTokens(Highlighter h) => [
  for (var i = 0; i < h.lineCount; i++) h.tokens(i),
];

void main() {
  test('lexing a string document makes no line string', () {
    final doc = SourceDocument.fromString(_source(500));
    final h = Highlighter.over(languageNamed('dart'), doc);
    final seen = <int>[];
    h.walk(0, h.lineCount, (line, tokens) => seen.add(tokens.count));
    for (var i = 0; i < h.lineCount; i += 7) {
      h.lineTokens(i);
    }
    expect(h.lineCount, 500);
    expect(seen, hasLength(500));
    expect(doc.linesMade, 0);
    expect(h.linesSliced, 0);
  });

  test('a tail of the document, lexed from a checkpoint, makes none', () {
    final doc = SourceDocument.fromString(_source(2000));
    final h = Highlighter.over(languageNamed('dart'), doc)
      ..lineTokens(1999)
      ..lineTokens(1000);
    expect(doc.linesMade, 0);
    expect(h.linesSliced, 0);
  });

  test('the tokens are those of the same lines as strings', () {
    final text = _source(300);
    final doc = SourceDocument.fromString(text);
    final inPlace = Highlighter.over(languageNamed('dart'), doc);
    final asStrings = Highlighter.over(
      languageNamed('dart'),
      SourceDocument.fromUtf8(
        Uint8List.fromList(utf8.encode(text)),
      ),
    );
    expect(_allTokens(inPlace), _allTokens(asStrings));
  });

  test('asking the scanner for the line cuts it, and it is counted', () {
    final s = TokenScanner('')..resetRange('ab\ncd\nef', 3, 5);
    expect(s.length, 2);
    expect(s.linesSliced, 0);
    expect(s.line, 'cd');
    expect(s.line, 'cd');
    expect(s.linesSliced, 1);
  });

  // every language of the oracle corpus: the lexer reads the scanner's range
  // and no line is cut out of the document's string
  for (final MapEntry(key: name, value: language) in samples.entries) {
    test('$name: lexed in place, no line string', () {
      final text = File('test/highlight/samples/$name.txt').readAsStringSync();
      final doc = SourceDocument.fromString(text);
      final h = Highlighter.over(language, doc);
      var tokens = 0;
      h.walk(0, h.lineCount, (line, t) => tokens += t.count);
      for (var i = h.lineCount - 1; i >= 0; i -= 5) {
        h.lineTokens(i);
      }
      expect(tokens, greaterThan(0));
      expect(doc.linesMade, 0);
      expect(h.linesSliced, 0);
    });
  }
}
