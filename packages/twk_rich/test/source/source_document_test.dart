// SourceDocument: the line index of a string and of UTF-8 bytes, lines
// made only when asked for and kept as far as the cache, ASCII lines read
// without strings, CRLF kept as it was, and the Highlighter reading from it.
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';

SourceDocument bytes(String text) =>
    SourceDocument.fromUtf8(Uint8List.fromList(utf8.encode(text)));

List<String> lines(SourceDocument d) => [
  for (var i = 0; i < d.lineCount; i++) d.line(i),
];

void main() {
  group('lines', () {
    for (final (name, make) in <(String, SourceDocument Function(String))>[
      ('of a string', SourceDocument.fromString),
      ('of bytes', bytes),
    ]) {
      test('$name split at \\n and \\r\\n, a lone \\r kept', () {
        expect(lines(make('a\r\nb\nc\rd\r\n')), ['a', 'b', 'c\rd', '']);
        expect(lines(make('')), ['']);
        expect(lines(make('\n')), ['', '']);
        expect(lines(make('x\r')), ['x']);
        expect(lines(make('\r\n\r\n')), ['', '', '']);
      });

      test('$name give the same as Highlighter.splitLines', () {
        for (final text in ['a\r\nb\n', 'é\r\nñ\n\n', '\r', 'a\n\r\nb']) {
          expect(lines(make(text)), Highlighter.splitLines(text));
        }
      });

      test('$name round-trip their text through slice, CRLF kept', () {
        const text = 'one\r\nдва\nthree\r\n\r\nend';
        final d = make(text);
        expect(d.text, text);
        expect(d.slice(0, d.lineCount), text);
        expect(d.slice(1, 3), 'два\nthree');
        expect(d.slice(0, 2), 'one\r\nдва');
        expect(d.slice(2, 2), '');
        expect(d.slice(4, 5), 'end');
      });
    }

    test(
      'a document of bytes with multibyte characters reads as the string',
      () {
        const text = 'héllo wörld\n日本語 text\r\n😀 emoji\nplain\n';
        final a = SourceDocument.fromString(text);
        final b = bytes(text);
        expect(lines(b), lines(a));
        for (var i = 0; i < a.lineCount; i++) {
          expect(b.lineLength(i), a.lineLength(i), reason: 'length of $i');
          expect(b.lineHash(i), a.lineHash(i), reason: 'hash of $i');
          expect(b.isAsciiLine(i), a.isAsciiLine(i));
          expect(b.lineEquals(i, a, i), isTrue);
          for (var k = 0; k < a.lineLength(i); k++) {
            expect(b.codeUnitAt(i, k), a.codeUnitAt(i, k));
          }
        }
        expect(b.lineEquals(0, a, 1), isFalse);
        expect(b.isAscii, isFalse);
        expect(a.isAscii, isFalse);
        expect(bytes('abc\n').isAscii, isTrue);
      },
    );

    test('line index out of range is a RangeError', () {
      final d = bytes('a\nb');
      expect(() => d.line(2), throwsRangeError);
      expect(() => d.line(-1), throwsRangeError);
      expect(() => d.codeUnitAt(0, 1), throwsRangeError);
      expect(() => d.slice(1, 3), throwsRangeError);
    });
  });

  group('strings made', () {
    final text = [for (var i = 0; i < 100000; i++) 'line $i of text']
        .join('\n');

    test('none when the document is made, four bytes a line of index', () {
      final d = bytes(text);
      expect(d.lineCount, 100000);
      expect(d.linesMade, 0);
      expect(d.indexBytes, 4 * (100000 + 1));
      final s = SourceDocument.fromString(text);
      expect(s.linesMade, 0);
      expect(s.indexBytes, d.indexBytes);
    });

    test('none for what reads an ASCII line in place', () {
      final d = bytes(text);
      final other = SourceDocument.fromString(text);
      for (var i = 0; i < d.lineCount; i++) {
        d
          ..lineLength(i)
          ..codeUnitAt(i, 0)
          ..lineHash(i);
        expect(d.lineEquals(i, other, i), isTrue);
        expect(d.asciiBytes(i)!.length, d.lineLength(i));
      }
      expect(d.linesMade, 0);
      expect(other.linesMade, 0);
    });

    test('none for the ASCII lines of a document with other characters', () {
      final d = bytes('plain\nfür\nplain too')
        ..lineLength(0)
        ..lineHash(0)
        ..lineHash(2)
        ..codeUnitAt(2, 3)
        ..lineLength(2);
      expect(d.asciiBytes(1), isNull);
      expect(d.linesMade, 0);
      expect(d.lineLength(1), 3);
      expect(d.linesMade, 1);
    });

    test('a line is made once while it is among the last asked for', () {
      final d =
          SourceDocument.fromUtf8(
              Uint8List.fromList(utf8.encode(text)),
              cacheLines: 4,
            )
            ..line(0)
            ..line(0);
      expect(d.linesMade, 1);
      for (var i = 1; i <= 4; i++) {
        d.line(i);
      }
      // 0 is the oldest of five, gone; 4 is kept
      d.line(4);
      expect(d.linesMade, 5);
      d.line(0);
      expect(d.linesMade, 6);
      // asked for again, a line is the newest: 1 goes before it
      d
        ..line(2)
        ..line(5)
        ..line(2);
      expect(d.linesMade, 7);
    });
  });

  group('equality and hash', () {
    test('equal text hashes equal, whatever it is made from', () {
      final a = SourceDocument.fromString('abc\nxyz\nabc');
      final b = bytes('abc\r\nxyz\nabc');
      expect(a.lineHash(0), a.lineHash(2));
      expect(a.lineHash(0), b.lineHash(0));
      expect(a.lineHash(0), isNot(a.lineHash(1)));
      expect(a.lineEquals(0, b, 2), isTrue);
      expect(a.lineEquals(0, b, 1), isFalse);
    });
  });

  group('the Highlighter over it', () {
    const code = '''
// héllo — 日本語
String s = "ünï\u{1F600}cödé";
/* block
   über */ int x = 1;
var t = 'end';
''';

    test('lexes a document of bytes as it lexes the string', () {
      final fromString = Highlighter(dartLanguage, code);
      final fromBytes = Highlighter.over(dartLanguage, bytes(code));
      expect(fromBytes.lineCount, fromString.lineCount);
      for (var i = 0; i < fromString.lineCount; i++) {
        expect(fromBytes.tokens(i), fromString.tokens(i), reason: 'line $i');
        expect(fromBytes.lineLength(i), fromString.line(i).length);
      }
    });

    test('lexes none of its lines until asked', () {
      final d = bytes(code);
      final h = Highlighter.over(dartLanguage, d);
      expect(d.linesMade, 0);
      h.lineTokens(2);
      // the lines of its checkpoint, not the ones after
      expect(d.linesMade, lessThanOrEqualTo(3));
    });

    test('updateSource lexes again only what differs', () {
      final lines = [for (var i = 0; i < 300; i++) 'int a$i = $i;'];
      final a = bytes(lines.join('\n'));
      final h = Highlighter.over(dartLanguage, a);
      for (var i = 0; i < 300; i++) {
        h.lineTokens(i);
      }
      h.catchUp(1 << 20);
      final edited = [...lines]..[150] = '/* open';
      final b = bytes(edited.join('\n'));
      h.updateSource(b);
      expect(h.line(150), '/* open');
      final fresh = Highlighter(dartLanguage, edited.join('\n'));
      for (var i = 0; i < 300; i++) {
        expect(h.tokens(i), fresh.tokens(i), reason: 'line $i');
      }
      // the same text again changes nothing
      h.updateSource(bytes(edited.join('\n')));
      expect(h.tokens(299), fresh.tokens(299));
    });

    test('replaceLines still edits a source that is a document', () {
      final h = Highlighter.over(dartLanguage, bytes('a\nb\nc'))
        ..replaceLines(1, 2, ['x', 'y']);
      expect(
        [for (var i = 0; i < h.lineCount; i++) h.line(i)],
        [
          'a',
          'x',
          'y',
          'c',
        ],
      );
    });
  });
}
