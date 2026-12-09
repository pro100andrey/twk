// Languages inside languages: a script and a style in HTML, a fence in
// Markdown, in states that survive the line, and an edit that re-lexes only
// as far as the states differ.
import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';

List<(TokenKind, String)> _line(
  Language language,
  String source,
  int line, [
  LanguageRegistry? registry,
]) => [
  for (final t in Highlighter(language, source, registry).tokens(line))
    (t.kind, t.text),
];

/// A language that counts the lines its lexer is asked to lex.
final class _Counting extends Lexer {
  _Counting(this.inner);

  final Lexer inner;
  var lines = 0;

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    lines++;
    return inner.lexLine(s, state);
  }
}

void main() {
  group('html', () {
    test('a script ends at its end tag inside one of its strings', () {
      const source = '<script>var s = "</script>"; x</script>y';
      expect(_line(htmlLanguage, source, 0), [
        (TokenKind.punctuation, '<'),
        (TokenKind.tag, 'script'),
        (TokenKind.punctuation, '>'),
        (TokenKind.keyword, 'var'),
        (TokenKind.plain, ' s '),
        (TokenKind.operator, '='),
        (TokenKind.plain, ' '),
        (TokenKind.string, '"'),
        (TokenKind.punctuation, '</'),
        (TokenKind.tag, 'script'),
        (TokenKind.punctuation, '>'),
        (TokenKind.plain, '"; x'),
        (TokenKind.punctuation, '</'),
        (TokenKind.tag, 'script'),
        (TokenKind.punctuation, '>'),
        (TokenKind.plain, 'y'),
      ]);
    });

    test('a script over lines goes on in its state, and ends in any case', () {
      const source = '<script>\nconst a = `x\n</SCRIPT> y\nconst b';
      // the template was open at the end of line 1: line 2 is HTML
      expect(_line(htmlLanguage, source, 1).first, (
        TokenKind.keyword,
        'const',
      ));
      expect(_line(htmlLanguage, source, 2).first, (
        TokenKind.punctuation,
        '</',
      ));
      // and line 3 is HTML text again, not code
      expect(_line(htmlLanguage, source, 3), [(TokenKind.plain, 'const b')]);
    });

    test('the type of a script says what it holds', () {
      expect(
        _line(
          htmlLanguage,
          '<script type="application/json">{"a": 1}',
          0,
        ).map((t) => t.$1),
        contains(TokenKind.key),
      );
      expect(
        _line(
          htmlLanguage,
          '<script type="text/plain">var a</script>',
          0,
        ).map((t) => t.$1),
        isNot(contains(TokenKind.keyword)),
      );
      expect(
        _line(htmlLanguage, '<script type=module>var a', 0).map((t) => t.$1),
        contains(TokenKind.keyword),
      );
    });

    test('a style holds CSS, in a tag and across lines', () {
      const source = '<style>\na { color: red }\n</style>';
      expect(_line(htmlLanguage, source, 1), [
        (TokenKind.selector, 'a'),
        (TokenKind.plain, ' '),
        (TokenKind.punctuation, '{'),
        (TokenKind.plain, ' '),
        (TokenKind.property, 'color'),
        (TokenKind.punctuation, ':'),
        (TokenKind.plain, ' red '),
        (TokenKind.punctuation, '}'),
      ]);
    });

    test('the value of a style attribute is CSS and ends at its quote', () {
      expect(
        _line(htmlLanguage, '<p style="color: red; a: \'}\'">x</p>', 0).skip(3),
        [
          (TokenKind.attribute, 'style'),
          (TokenKind.punctuation, '='),
          (TokenKind.string, '"'),
          (TokenKind.property, 'color'),
          (TokenKind.punctuation, ':'),
          (TokenKind.plain, ' red'),
          (TokenKind.punctuation, ';'),
          (TokenKind.plain, ' '),
          (TokenKind.property, 'a'),
          (TokenKind.punctuation, ':'),
          (TokenKind.plain, ' '),
          (TokenKind.string, "'}'\""),
          (TokenKind.punctuation, '>'),
          (TokenKind.plain, 'x'),
          (TokenKind.punctuation, '</'),
          (TokenKind.tag, 'p'),
          (TokenKind.punctuation, '>'),
        ],
      );
    });

    test('a tag and a quoted value go on across lines', () {
      const source = '<a href="x\ny" id=z\n>t';
      expect(_line(htmlLanguage, source, 1), [
        (TokenKind.string, 'y"'),
        (TokenKind.plain, ' '),
        (TokenKind.attribute, 'id'),
        (TokenKind.punctuation, '='),
        (TokenKind.string, 'z'),
      ]);
      expect(_line(htmlLanguage, source, 2), [
        (TokenKind.punctuation, '>'),
        (TokenKind.plain, 't'),
      ]);
    });

    test('a comment, CDATA and a declaration go on across lines', () {
      expect(_line(htmlLanguage, '<!-- a\n<b> -->x', 1), [
        (TokenKind.comment, '<b> -->'),
        (TokenKind.plain, 'x'),
      ]);
      expect(_line(htmlLanguage, '<![CDATA[ a\n<b> ]]>x', 1), [
        (TokenKind.string, '<b> ]]>'),
        (TokenKind.plain, 'x'),
      ]);
      expect(_line(htmlLanguage, '<!DOCTYPE\nhtml>x', 1), [
        (TokenKind.annotation, 'html>'),
        (TokenKind.plain, 'x'),
      ]);
    });

    test('xml is html by name and by file', () {
      final registry = LanguageRegistry.standard;
      expect(registry.byName('xml'), htmlLanguage);
      expect(registry.byFile('pom.xml'), htmlLanguage);
      expect(registry.byFile('logo.svg'), htmlLanguage);
      expect(registry.byName('css'), cssLanguage);
      expect(registry.byFile('a.md'), markdownLanguage);
    });
  });

  group('bash heredocs', () {
    const source = "cat <<'JSON' >f\n{\"a\": [1, true]}\nJSON\necho \$x";

    test('hold the language their quoted delimiter names', () {
      expect(_line(bashLanguage, source, 1), [
        (TokenKind.punctuation, '{'),
        (TokenKind.key, '"a"'),
        (TokenKind.punctuation, ':'),
        (TokenKind.plain, ' '),
        (TokenKind.punctuation, '['),
        (TokenKind.number, '1'),
        (TokenKind.punctuation, ','),
        (TokenKind.plain, ' '),
        (TokenKind.constant, 'true'),
        (TokenKind.punctuation, ']}'),
      ]);
      expect(_line(bashLanguage, source, 2), [(TokenKind.string, 'JSON')]);
      expect(_line(bashLanguage, source, 3).first, (
        TokenKind.function,
        'echo',
      ));
    });

    test('end at the delimiter line, not at the word in the code', () {
      const text = "cat <<-'JSON'\n\t{\"JSON\": 1}\n\tJSON\n{";
      expect(
        _line(bashLanguage, text, 1).map((t) => t.$1),
        contains(TokenKind.key),
      );
      expect(_line(bashLanguage, text, 2), [(TokenKind.string, '\tJSON')]);
      expect(_line(bashLanguage, text, 3), [(TokenKind.punctuation, '{')]);
    });

    test('hold text as before where the delimiter is not quoted or no '
        'language', () {
      for (final text in [
        'cat <<JSON\n{"a": 1}\nJSON',
        "cat <<'EOF'\n{\"a\": 1}\nEOF",
      ]) {
        expect(
          _line(bashLanguage, text, 1).map((t) => t.$1),
          isNot(contains(TokenKind.key)),
        );
      }
    });
  });

  group('css', () {
    test('tells a declaration from a nested rule', () {
      final kinds = _line(
        cssLanguage,
        'a { b:hover { c: d } }',
        0,
      ).where((t) => t.$1 == TokenKind.property || t.$1 == TokenKind.selector);
      expect(kinds, [
        (TokenKind.selector, 'a'),
        (TokenKind.selector, 'b:hover'),
        (TokenKind.property, 'c'),
      ]);
    });

    test('a value goes on over lines until its semicolon', () {
      const source = 'a {\n  b: 1px,\n    2px;\n  c: 3 }';
      expect(_line(cssLanguage, source, 2).map((t) => t.$1), [
        TokenKind.plain,
        TokenKind.number,
        TokenKind.punctuation,
      ]);
      expect(
        _line(cssLanguage, source, 3).map((t) => t.$1),
        contains(TokenKind.property),
      );
    });
  });

  group('markdown fences', () {
    const source = '```dart\nvar a = "```";\n```\n# not code';

    test('hold the language their info string names', () {
      expect(_line(markdownLanguage, source, 0), [
        (TokenKind.markupCode, '```dart'),
      ]);
      expect(_line(markdownLanguage, source, 1).first, (
        TokenKind.keyword,
        'var',
      ));
      expect(_line(markdownLanguage, source, 2), [
        (TokenKind.markupCode, '```'),
      ]);
      expect(_line(markdownLanguage, source, 3), [
        (TokenKind.markupHeading, '# not code'),
      ]);
    });

    test('hold code as markup where no registry knows the language', () {
      final registry = LanguageRegistry.standard.fork();
      expect(_line(markdownLanguage, '```x\nvar a\n```', 1, registry), [
        (TokenKind.markupCode, 'var a'),
      ]);
      expect(
        _line(markdownLanguage, '```dart\nvar a\n```', 1, registry).first,
        (TokenKind.keyword, 'var'),
      );
    });

    test('are found in the registry the highlighter is given', () {
      final registry = LanguageRegistry.standard.fork()
        ..register(
          const Language(
            name: 'toy',
            lexer: _ToyLexer(),
            aliases: ['t'],
          ),
        );
      expect(_line(markdownLanguage, '```t\nabc\n```', 1, registry), [
        (TokenKind.keyword, 'abc'),
      ]);
      expect(_line(markdownLanguage, '```t\nabc\n```', 1), [
        (TokenKind.markupCode, 'abc'),
      ]);
    });

    test('close only at a fence of the same kind that is as long', () {
      const text = '````\n```\n~~~\n````\nout';
      expect(_line(markdownLanguage, text, 1), [(TokenKind.markupCode, '```')]);
      expect(_line(markdownLanguage, text, 3), [
        (TokenKind.markupCode, '````'),
      ]);
      expect(_line(markdownLanguage, text, 4), [(TokenKind.plain, 'out')]);
    });

    test('a fence nests: markdown in markdown', () {
      const text = '````markdown\n```dart\nvar a\n```\n````\nout';
      expect(_line(markdownLanguage, text, 2).first, (
        TokenKind.keyword,
        'var',
      ));
      expect(_line(markdownLanguage, text, 5), [(TokenKind.plain, 'out')]);
    });

    test('an edit in the middle of a long fence lexes to the next equal '
        'checkpoint only', () {
      final lines = [
        for (var i = 0; i < 300; i++) 'plain text line $i',
        '```dart',
        for (var i = 0; i < 200; i++) 'final x$i = "a";',
        '```',
        for (var i = 0; i < 500; i++) 'more text $i',
      ];
      final counting = _Counting(markdownLanguage.lexer);
      final language = Language(name: 'counting', lexer: counting);
      final code = Highlighter(language, lines.join('\n'));
      for (var i = 0; i < code.lineCount; i += 64) {
        code.tokens(i);
      }
      code.tokens(600);
      counting.lines = 0;
      code.replaceLines(400, 401, ['final changed = 1 + 2;']);
      final last = code.tokens(600);
      // lexed from the checkpoint above the edit to the next that is the
      // same, then from the checkpoint above line 600: not from the edit
      // to it
      expect(counting.lines, lessThan(64 * 2 + 24));
      final fresh = Highlighter(
        markdownLanguage,
        lines
            .toList()
            .join('\n')
            .replaceFirst(
              lines[400],
              'final changed = 1 + 2;',
            ),
      );
      expect(
        last.map((t) => t.text).join(),
        fresh.tokens(600).map((t) => t.text).join(),
      );
      for (var i = 395; i < 410; i++) {
        expect(
          code.tokens(i).map((t) => '${t.kind}${t.text}').join(),
          fresh.tokens(i).map((t) => '${t.kind}${t.text}').join(),
        );
      }
      // an edit that changes the state of what follows is another matter
      counting.lines = 0;
      code
        ..replaceLines(300, 301, ['not a fence'])
        ..tokens(600);
      expect(counting.lines, greaterThan(64 * 4));
    });
  });
}

final class _ToyLexer extends Lexer {
  const _ToyLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    s.emitRest(TokenKind.keyword);
    return StateId.root;
  }
}
