import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart' show TextMode;
import 'package:twk_term/emulator.dart';
import 'package:twk_web/src/terminal/input/links.dart';
import 'package:twk_web/src/terminal/input/selection.dart';

TerminalEmulator emulator({int width = 20, int height = 6}) => TerminalEmulator(
  width: width,
  height: height,
  scrollbackLimit: 100,
  textMode: TextMode.graphemes,
);

int abs(TerminalEmulator em, int y) => em.screenAbsoluteRow + y;

/// The link text found at [needle]'s first character in [text].
LinkTarget? found(String text, String needle, {int skip = 0}) {
  final at = text.indexOf(needle) + skip;
  final hit = findLinkIn(text, at);
  return hit?.$3;
}

void main() {
  group('OSC 8', () {
    test('a link is the run of cells with its id, and its uri', () {
      final em = emulator(width: 30)
        ..feedText(
          'see \x1b]8;;https://dart.dev\x1b\\the docs\x1b]8;;\x1b\\ now',
        );
      final finder = LinkFinder(em, plainText: false);
      final run = finder.at(abs(em, 0), 6)!;
      expect(run.target.kind, LinkKind.osc8);
      expect(run.target.uri, 'https://dart.dev');
      expect(run.target.text, 'the docs');
      expect(run.start, (row: abs(em, 0), col: 4));
      expect(run.end, (row: abs(em, 0), col: 11));
      expect(finder.at(abs(em, 0), 3), isNull);
      expect(finder.at(abs(em, 0), 12), isNull);
    });

    test('a link follows a soft wrap to the next row', () {
      final em = emulator(width: 10)
        ..feedText(
          'ab \x1b]8;;https://x.io/p\x1b\\0123456789abc\x1b]8;;\x1b\\ z',
        );
      final finder = LinkFinder(em);
      final r0 = abs(em, 0);
      // "0123456" in row 0, "789abc" in row 1
      final run = finder.at(r0 + 1, 2)!;
      expect(run.start, (row: r0, col: 3));
      expect(run.end, (row: r0 + 1, col: 5));
      expect(run.target.text, '0123456789abc');
      expect(finder.at(r0, 5), run);
      final spans = LinkFinder.spans(run, r0, 6, 10);
      expect(spans, [
        (y: 0, x0: 3, x1: 10),
        (y: 1, x0: 0, x1: 6),
      ]);
    });

    test('two links with other uris are two runs', () {
      final em = emulator(width: 30)
        ..feedText(
          '\x1b]8;;http://a.io\x1b\\aa\x1b]8;;\x1b\\\x1b]8;;http://b.io\x1b\\bb\x1b]8;;\x1b\\',
        );
      final finder = LinkFinder(em);
      expect(finder.at(abs(em, 0), 1)!.target.uri, 'http://a.io');
      expect(finder.at(abs(em, 0), 1)!.end.col, 1);
      expect(finder.at(abs(em, 0), 2)!.target.uri, 'http://b.io');
    });

    test('a link in the scrollback is found by its absolute row', () {
      final em = emulator(height: 3)
        ..feedText(
          '\x1b]8;;http://a.io\x1b\\old\x1b]8;;\x1b\\\r\n1\r\n2\r\n3\r\n4',
        );
      final first = em.firstAbsoluteRow;
      expect(LinkFinder(em).at(first, 1)!.target.uri, 'http://a.io');
    });

    test('a wide glyph in a link is covered whole', () {
      final em = emulator()
        ..feedText('\x1b]8;;http://a.io\x1b\\日本\x1b]8;;\x1b\\');
      final run = LinkFinder(em).at(abs(em, 0), 1)!;
      expect(run.target.text, '日本');
      expect(run.end.col, 3);
    });

    test('OSC 8 wins over a URL in the same cells', () {
      final em = emulator(width: 40)
        ..feedText('\x1b]8;;http://real.io\x1b\\http://shown.io\x1b]8;;\x1b\\');
      expect(
        LinkFinder(em).at(abs(em, 0), 3)!.target.uri,
        'http://real.io',
      );
    });
  });

  group('plain text on the screen', () {
    test('a URL is found, its trailing dot and bracket are not part', () {
      final em = emulator(width: 50)
        ..feedText('docs (https://dart.dev/guides). Next');
      final run = LinkFinder(em).at(abs(em, 0), 10)!;
      expect(run.target.kind, LinkKind.url);
      expect(run.target.uri, 'https://dart.dev/guides');
      expect(run.start.col, 6);
      expect(run.end.col, 28);
      expect(LinkFinder(em).at(abs(em, 0), 29), isNull);
    });

    test('plainText off finds none', () {
      final em = emulator(width: 50)..feedText('https://dart.dev');
      expect(LinkFinder(em, plainText: false).at(abs(em, 0), 3), isNull);
    });

    test('a URL longer than the row wraps and is one run', () {
      final em = emulator(width: 12)
        ..feedText('go https://example.com/a/b/c ok');
      final finder = LinkFinder(em);
      final run = finder.at(abs(em, 1), 2)!;
      expect(run.target.uri, 'https://example.com/a/b/c');
      expect(run.start, (row: abs(em, 0), col: 3));
      expect(run.end.row, abs(em, 2));
      expect(finder.at(abs(em, 0), 0), isNull);
    });

    test('a path with line and column after a wrapped line break', () {
      final em = emulator(width: 10)..feedText('at lib/src/a.dart:12:3 x');
      final run = LinkFinder(em).at(abs(em, 1), 1)!;
      expect(run.target.path, 'lib/src/a.dart');
      expect(run.target.line, 12);
      expect(run.target.column, 3);
    });

    test('a number too long for an int is no line, and throws nothing', () {
      const big = '99999999999999999999';
      final path = emulator(width: 60)..feedText('at lib/a.dart:$big x');
      expect(LinkFinder(path).at(abs(path, 0), 5), isNull);
      final col = emulator(width: 60)..feedText('at lib/a.dart:3:$big x');
      final run = LinkFinder(col).at(abs(col, 0), 5)!;
      expect(run.target.line, 3);
      expect(run.target.column, 1);
      final uri = emulator(width: 60)..feedText('file:///a/b.dart:$big:$big');
      final file = LinkFinder(uri).at(abs(uri, 0), 5)!;
      expect(file.target.line, 1);
      expect(file.target.column, 1);
    });

    test('a blank cell is no link', () {
      final em = emulator(width: 40)..feedText('https://a.io   lib/a.dart:1');
      expect(LinkFinder(em).at(abs(em, 0), 12), isNull);
    });
  });

  group('providers on sample output', () {
    test('dart analyze lines', () {
      const out = r'''
Analyzing twk_web...

  error - lib/src/terminal/a.dart:12:5 - The name 'x' isn't defined. - undefined_identifier
   info - packages/twk_core/lib/b.dart:3:10 - Unused import. Try removing it. - unused_import
warning - test\win\c_test.dart:7:1 - Dead code - dead_code
''';
      var t = found(out, 'lib/src/terminal/a.dart:12:5')!;
      expect(t.kind, LinkKind.file);
      expect(t.path, 'lib/src/terminal/a.dart');
      expect((t.line, t.column), (12, 5));
      expect(t.uri, isNull, reason: 'relative: the host resolves it');
      expect(t.text, 'lib/src/terminal/a.dart:12:5');
      t = found(out, 'packages/twk_core/lib/b.dart:3:10')!;
      expect(t.path, 'packages/twk_core/lib/b.dart');
      expect((t.line, t.column), (3, 10));
      t = found(out, r'test\win\c_test.dart:7:1')!;
      expect(t.path, r'test\win\c_test.dart');
      expect((t.line, t.column), (7, 1));
      // the message, the rule and the words around are not links
      expect(found(out, "The name 'x'"), isNull);
      expect(found(out, 'undefined_identifier'), isNull);
      expect(found(out, 'Analyzing'), isNull);
    });

    test('dart test failure', () {
      const out = '''
00:01 +0 -1: test/terminal/links_test.dart: parses [E]
  Expected: <1>
    Actual: <2>

  package:test_api                        expect
  test/terminal/links_test.dart 12:5      main.<fn>
  package:test_api/src/backend/declarer.dart 215:19  Declarer.test.<fn>
''';
      var t = found(out, 'test/terminal/links_test.dart 12:5')!;
      expect(t.path, 'test/terminal/links_test.dart');
      expect((t.line, t.column), (12, 5));
      expect(t.text, 'test/terminal/links_test.dart 12:5');
      t = found(out, 'package:test_api/src/backend/declarer.dart')!;
      expect(t.path, 'package:test_api/src/backend/declarer.dart');
      expect((t.line, t.column), (215, 19));
      // the header names the file with no line: not a link
      expect(found(out, 'test/terminal/links_test.dart: parses'), isNull);
      expect(found(out, 'package:test_api  '), isNull);
    });

    test('dart vm stack trace', () {
      const out = '''
Unhandled exception:
Bad state: no
#0      main (file:///home/u/my%20app/bin/main.dart:5:3)
#1      _delayEntrypointInvocation.<anonymous closure> (dart:isolate-patch/isolate_patch.dart:300:32)
#2      foo (package:app/src/foo.dart:10:5)
''';
      var t = found(out, 'file:///home')!;
      expect(t.kind, LinkKind.file);
      expect(t.path, '/home/u/my app/bin/main.dart');
      expect((t.line, t.column), (5, 3));
      expect(t.uri, 'file:///home/u/my%20app/bin/main.dart#L5C3');
      expect(t.text, 'file:///home/u/my%20app/bin/main.dart:5:3');
      t = found(out, 'package:app/src/foo.dart')!;
      expect(t.path, 'package:app/src/foo.dart');
      expect((t.line, t.column), (10, 5));
      expect(found(out, 'dart:isolate-patch'), isNull);
      expect(found(out, 'isolate_patch.dart'), isNull);
    });

    test('javascript stack trace', () {
      const out = r'''
Error: boom
    at Object.<anonymous> (/home/u/app/index.js:10:15)
    at Module._compile (node:internal/modules/cjs/loader:1256:14)
    at async file:///home/u/app/m.mjs:3:1
    at fetch (https://cdn.example.com/lib/x.js:1:2)
    at run (C:\Users\u\app\run.js:4:9)
''';
      var t = found(out, '/home/u/app/index.js')!;
      expect(t.path, '/home/u/app/index.js');
      expect(t.uri, 'file:///home/u/app/index.js#L10C15');
      expect((t.line, t.column), (10, 15));
      expect(found(out, 'node:internal'), isNull);
      t = found(out, 'file:///home/u/app/m.mjs')!;
      expect((t.line, t.column), (3, 1));
      t = found(out, 'https://cdn.example.com')!;
      expect(t.kind, LinkKind.url);
      expect(t.uri, 'https://cdn.example.com/lib/x.js:1:2');
      t = found(out, r'C:\Users')!;
      expect(t.path, r'C:\Users\u\app\run.js');
      expect(t.uri, 'file:///C:/Users/u/app/run.js#L4C9');
    });

    test(
      'a line number alone is not a link, nor a name without an extension',
      () {
        expect(found('see page 12:30 of file', 'page'), isNull);
        expect(found('Makefile:12', 'Makefile'), isNull);
      },
    );

    test('a bare scheme is no link', () {
      expect(found('use http:// here', 'http'), isNull);
    });

    test('urls: query, fragment, balanced parens, trailing punctuation', () {
      expect(
        found('see https://a.io/p?q=1&r=2#frag, ok', 'https')!.uri,
        'https://a.io/p?q=1&r=2#frag',
      );
      expect(
        found('https://en.wikipedia.org/wiki/Dart_(language)', 'https')!.uri,
        'https://en.wikipedia.org/wiki/Dart_(language)',
      );
      expect(found('(https://a.io/x)', 'https')!.uri, 'https://a.io/x');
      expect(found('"https://a.io/x".', 'https')!.uri, 'https://a.io/x');
    });
  });
}
