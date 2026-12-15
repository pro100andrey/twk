// Passes that were quadratic, or recursed as deep as the source nests, held
// to being linear by sizes the old code could not finish within the test
// timeout (seconds to tens of seconds): no clock is read.
import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';

String _joined(Highlighter h, int line) =>
    h.tokens(line).map((t) => t.text).join();

void main() {
  group('bash case patterns', () {
    test('keep their tokens', () {
      final h = Highlighter(bashLanguage, 'a | b)\n(x|y )\nz|w c)');
      expect(h.tokens(0).map((t) => (t.kind, t.text)), [
        (TokenKind.plain, 'a '),
        (TokenKind.operator, '|'),
        (TokenKind.plain, ' b'),
        (TokenKind.punctuation, ')'),
      ]);
    });

    test('a chain of pipes with no closing paren is lexed once', () {
      final text = 'a|' * 40000;
      final h = Highlighter(bashLanguage, text);
      expect(_joined(h, 0), text);
    });

    test('a chain of spaced pipes with no closing paren is lexed once', () {
      final text = 'a | ' * 20000;
      final h = Highlighter(bashLanguage, text);
      expect(_joined(h, 0), text);
    });

    test('a pattern after a failed chain is still found', () {
      final h = Highlighter(bashLanguage, 'a|b c|d)');
      expect(h.tokens(0).last, const Token(TokenKind.punctuation, ')'));
    });
  });

  group('javascript regular expressions', () {
    test('a line of unclosed classes is scanned once', () {
      final text = '/[' * 80000;
      expect(_joined(Highlighter(javascriptLanguage, text), 0), text);
    });

    test('closing slashes are found as before', () {
      final h = Highlighter(javascriptLanguage, r'x = /[/]a\//g; /[ /]/ y');
      expect(
        h.tokens(0).where((t) => t.kind == TokenKind.string).map((t) => t.text),
        [r'/[/]a\//g', '/[ /]/'],
      );
    });

    test('after a table is built a closing slash is still found', () {
      final h = Highlighter(javascriptLanguage, r'/[ /[ /a/ /[\]/');
      expect(
        h.tokens(0).where((t) => t.kind == TokenKind.string).map((t) => t.text),
        ['/a/'],
      );
    });
  });

  group('python decorators and soft keywords', () {
    test('a long indent is scanned once for many `@`', () {
      final text = '${' ' * 150000}${'@a ' * 20000}';
      expect(_joined(Highlighter(pythonLanguage, text), 0), text);
    });

    test('a long indent is scanned once for many `match`', () {
      final text = '${' ' * 150000}${'match ' * 20000}';
      expect(_joined(Highlighter(pythonLanguage, text), 0), text);
    });
  });

  group('generic calls', () {
    // 400000 names the old lookahead scanned to the end of the line each:
    // minutes.
    for (final (language, text) in [
      (dartLanguage, 'a<' * 400000),
      (javascriptLanguage, 'a<' * 400000),
      (typescriptLanguage, 'a<' * 400000),
      (rustLanguage, 'a::<' * 400000),
      (goLanguage, 'a[' * 400000),
    ]) {
      test('${language.name}: a line of unclosed openers is scanned once', () {
        expect(_joined(Highlighter(language, text), 0), text);
      });
    }

    test('calls with type arguments are still found', () {
      TokenKind of(Language l, String text, String name) => Highlighter(
        l,
        text,
      ).tokens(0).firstWhere((t) => t.text == name).kind;
      expect(of(dartLanguage, 'f<List<int>>(x)', 'f'), TokenKind.function);
      expect(of(dartLanguage, 'a < b', 'a '), TokenKind.plain);
      expect(
        of(javascriptLanguage, 'f<Map<K, V>>(x)', 'f'),
        TokenKind.function,
      );
      expect(of(rustLanguage, 'a::<Vec<u8>>(x)', 'a'), TokenKind.function);
      expect(of(goLanguage, 'f[int](x)', 'f'), TokenKind.function);
    });
  });

  group('bash command substitutions', () {
    test('many nested command substitutions with blanks are lexed once', () {
      final text = r'$(' * 300000 + ' x' * 300000;
      expect(_joined(Highlighter(bashLanguage, text), 0), text);
    });

    test('an assignment in a substitution still ends at the blank', () {
      final h = Highlighter(bashLanguage, r'a=1 b=2 $(c=3 d=4) e=5 f');
      expect(
        h
            .tokens(0)
            .where((t) => t.kind == TokenKind.variable)
            .map((t) => t.text),
        ['a', 'b', 'c', 'd', 'e'],
      );
    });
  });

  group('diff hunk headers', () {
    test('a line of `@` and one `@` fewer after a blank is scanned once', () {
      final text = '${'@' * 4000000} ${'@' * 3999999}x';
      expect(_joined(Highlighter(diffLanguage, text), 0), text);
    });

    test('headers without counts keep their extent', () {
      for (final (line, heading) in [
        ('@@ -1 +1 @@ tail', '@@ -1 +1 @@'),
        ('@@@ -1 -1 +1 @@@ t', '@@@ -1 -1 +1 @@@'),
        ('@@@@ a @@ b', '@@@@'),
        ('@@ no close', '@@ no close'),
      ]) {
        final first = Highlighter(diffLanguage, line).tokens(0).first;
        expect(
          (first.kind, first.text),
          (TokenKind.heading, heading),
          reason: line,
        );
      }
    });
  });

  group('html', () {
    // 300000 of each: a scan that starts again at every mark is quadratic
    // in the line and does not end within the test's timeout
    for (final (name, text) in [
      ('open brackets', '<' * 300000),
      ('unclosed tags', '<a ' * 100000),
      ('unclosed quotes', '<a b="' * 100000),
      ('ampersands', '&' * 300000),
      ('named references with no end', '&a' * 150000),
      ('numeric references', '&#x' * 100000),
      ('comment openers', '<!-' * 100000),
      ('script end tags that are not', '<script>${'</scrip ' * 100000}'),
      ('script inside script', '<script>${'<script>' * 100000}'),
      ('style attributes', '<a style="${'a:{' * 100000}'),
      ('type attributes', '<script type="${'x' * 300000}'),
    ]) {
      test('a line of $name is lexed once', () {
        expect(_joined(Highlighter(htmlLanguage, text), 0), text);
      });
    }

    test('script ends are found as before', () {
      final h = Highlighter(
        htmlLanguage,
        '<script>${'</scrip ' * 5}</script>x',
      );
      expect(h.tokens(0).last, const Token(TokenKind.plain, 'x'));
    });
  });

  group('css', () {
    for (final (name, text) in [
      ('open braces', '${'a{' * 100000}b:c'),
      ('colons', '${'a{' * 10}${'a:' * 100000}'),
      ('names and colons that open a rule', '{${'a:b ' * 100000}'),
      ('declarations', '{${'a:b;' * 100000}'),
      ('comment openers', '/*' * 150000),
      ('quotes', '"' * 300000),
      ('functions', 'a{b:${'f(' * 100000}'),
      ('urls', 'a{b:${'url(x ' * 100000}'),
      ('numbers', 'a{b:${'1.5e+3x-2 ' * 50000}'),
    ]) {
      test('a line of $name is lexed once', () {
        expect(_joined(Highlighter(cssLanguage, text), 0), text);
      });
    }
  });

  group('markdown', () {
    for (final (name, text) in [
      ('emphasis openers', '**a ' * 100000),
      ('single emphasis openers', '*a ' * 100000),
      ('underscore openers', ' _a' * 100000),
      ('code spans', '`a ' * 100000),
      (
        'code spans of rising length',
        [
          for (var i = 1; i < 300; i++) '`' * i,
        ].join(' a '),
      ),
      ('brackets', '[a ' * 100000),
      ('images', '![a](' * 60000),
      ('links with no end', '[a](b ' * 60000),
      ('references', '[a][b ' * 60000),
      ('angle brackets', '<a ' * 100000),
      ('escapes', r'\\*' * 100000),
      ('table bars', '|a' * 150000),
      ('block quotes', '> ' * 150000),
      ('list markers', '- ' * 150000),
    ]) {
      test('a line of $name is lexed once', () {
        expect(_joined(Highlighter(markdownLanguage, text), 0), text);
      });
    }

    test('a fence of very many lines is lexed in a pass', () {
      final text = '```dart\n${'var a = "x";\n' * 100000}```\nend';
      final h = Highlighter(markdownLanguage, text);
      expect(_joined(h, h.lineCount - 1), 'end');
      expect(_joined(h, 100000), 'var a = "x";');
    });
  });

  group('embedded languages', () {
    test('interpolations nested a hundred thousand deep stop at the cap', () {
      final dart = r"'${" * 100000;
      expect(_joined(Highlighter(dartLanguage, dart), 0), dart);
      final script = r'`${' * 100000;
      expect(_joined(Highlighter(javascriptLanguage, script), 0), script);
    });

    test('guests of guests in a markdown fence are lexed once', () {
      final inner = r'<script>`${' * 50000;
      final h = Highlighter(markdownLanguage, '````html\n$inner\n````');
      expect(_joined(h, 1), inner);
    });
  });

  group('StateTable', () {
    test('nesting a hundred thousand deep stops at the depth cap', () {
      final table = StateTable();
      var node = table.node(1);
      for (var i = 0; i < 100000; i++) {
        node = table.node(2, flags: i & 1, parent: node);
      }
      expect(node.depth, StateTable.maxDepth);
      expect(table.length, StateTable.maxDepth + 1);
    });

    test('collecting keeps what the roots reach, renumbered', () {
      final table = StateTable();
      final keep = table.node(2, parent: table.node(1));
      for (var i = 0; i < 1000; i++) {
        table.node(3, flags: i);
      }
      final roots = [table.idOf(keep).id, -1, 0];
      table.collect(roots);
      expect(table.length, 3);
      expect(roots, [2, -1, 0]);
      expect(table[StateId(roots[0])], same(keep));
      expect(table.node(2, parent: table.node(1)), same(keep));
      expect(keep.id, 2);
    });

    test('a Highlighter updated after a deeply nested line completes', () {
      final h = Highlighter(
        javascriptLanguage,
        '${r'`${' * 30000}\nx\ny\nw',
      )..update('${r'`${' * 30000}\nx\nz\nw');
      expect(h.lineCount, 4);
    });
  });

  group('C++ attributes', () {
    test('a line of `[[` with no `]]` is scanned once', () {
      final text = '[[' * 320000;
      expect(_joined(Highlighter(cppLanguage, text), 0), text);
    });

    test('a preprocessor line of `[[` with no `]]`, and `#` after `[[` on '
        'a line of leading blanks, are scanned once', () {
      for (final text in [
        '#define X ${'[[' * 300000}',
        '${' ' * 300000}[[${'#' * 300000}',
      ]) {
        expect(_joined(Highlighter(cppLanguage, text), 0), text);
      }
    });

    test('an attribute after unclosed ones is still found', () {
      final h = Highlighter(cppLanguage, '[[ [[nodiscard]]');
      expect(
        h.tokens(0).where((t) => t.kind == TokenKind.annotation).length,
        1,
      );
    });
  });

  group('json strings', () {
    test('a line of `"""` is scanned once', () {
      final text = '"""' * 300000;
      expect(_joined(Highlighter(jsonLanguage, text), 0), text);
    });
  });
}
