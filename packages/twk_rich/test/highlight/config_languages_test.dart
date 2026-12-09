// The config and build languages: how they are found, what each makes of the
// constructs that go on over lines (what the samples show whole), the
// guests they hand lines to, and that none of them does work out of
// proportion to its input.
import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';

/// The `(kind, text)` of every token of line [line] of [code].
List<(TokenKind, String)> _line(Highlighter code, int line) => [
  for (final t in code.tokens(line)) (t.kind, t.text),
];

String _joined(Highlighter h, int line) =>
    h.tokens(line).map((t) => t.text).join();

/// The kinds of the tokens of line [line] with [text], in order.
List<TokenKind> _kindsOf(Highlighter code, int line, String text) => [
  for (final t in code.tokens(line))
    if (t.text == text) t.kind,
];

void main() {
  group('registry', () {
    final registry = LanguageRegistry.standard;

    test('finds each language by the names of its files', () {
      for (final (path, language) in [
        ('Cargo.toml', tomlLanguage),
        ('Cargo.lock', tomlLanguage),
        ('a/b/setup.cfg', iniLanguage),
        ('.editorconfig', iniLanguage),
        ('.gitignore', iniLanguage),
        ('.env', dotenvLanguage),
        ('prod.env', dotenvLanguage),
        ('Makefile', makefileLanguage),
        ('GNUmakefile', makefileLanguage),
        ('rules.mk', makefileLanguage),
        ('Dockerfile', dockerfileLanguage),
        ('Containerfile', dockerfileLanguage),
        ('app.dockerfile', dockerfileLanguage),
        ('CMakeLists.txt', cmakeLanguage),
        ('FindX.cmake', cmakeLanguage),
        ('go.mod', gomodLanguage),
        ('go.work', gomodLanguage),
        ('go.sum', gomodLanguage),
        ('link.ld', linkerScriptLanguage),
        ('memory.lds', linkerScriptLanguage),
        ('schema.sql', sqlLanguage),
      ]) {
        expect(registry.byFile(path), language, reason: path);
      }
    });

    test('finds each language by name, and sql by the name of a dialect', () {
      for (final (name, language) in [
        ('toml', tomlLanguage),
        ('ini', iniLanguage),
        ('dotenv', dotenvLanguage),
        ('env', dotenvLanguage),
        ('makefile', makefileLanguage),
        ('make', makefileLanguage),
        ('dockerfile', dockerfileLanguage),
        ('docker', dockerfileLanguage),
        ('cmake', cmakeLanguage),
        ('go.mod', gomodLanguage),
        ('ld', linkerScriptLanguage),
        ('SQL', sqlLanguage),
        ('postgresql', sqlLanguage),
        ('mysql', sqlLanguage),
      ]) {
        expect(registry.byName(name), language, reason: name);
      }
    });
  });

  group('toml', () {
    test('a multi-line string goes on to its closing quotes', () {
      final h = Highlighter(
        tomlLanguage,
        'a = """\nx = 1 # not a comment\n  b"""\nc = 2',
      );
      expect(_line(h, 1), [(TokenKind.string, 'x = 1 # not a comment')]);
      expect(_line(h, 2), [(TokenKind.string, '  b"""')]);
      expect(h.tokens(3).first, const Token(TokenKind.key, 'c'));
    });

    test('a quote that ends a multi-line string may be its own', () {
      final h = Highlighter(tomlLanguage, 'a = """x""""\nb = 1');
      expect(h.tokens(0).last, const Token(TokenKind.string, '"""x""""'));
      expect(h.tokens(1).first, const Token(TokenKind.key, 'b'));
    });

    test('an array goes on over lines and its elements are not keys', () {
      final h = Highlighter(tomlLanguage, 'a = [\n  b,\n  [1, 2],\n]\nc = 1');
      expect(_line(h, 1), [
        (TokenKind.plain, '  b'),
        (TokenKind.punctuation, ','),
      ]);
      expect(_line(h, 2).first, (TokenKind.plain, '  '));
      expect(_line(h, 2)[1], (TokenKind.punctuation, '['));
      expect(h.tokens(4).first, const Token(TokenKind.key, 'c'));
    });

    test('an inline table over lines has keys, an array in it has none', () {
      final h = Highlighter(
        tomlLanguage,
        'a = {\n  k = [\n  x\n  ],\n  j = 1 }',
      );
      expect(h.tokens(1).first, const Token(TokenKind.plain, '  '));
      expect(_kindsOf(h, 1, 'k'), [TokenKind.key]);
      expect(_kindsOf(h, 2, 'x'), isEmpty, reason: 'x is plain, in an array');
      expect(_kindsOf(h, 4, 'j'), [TokenKind.key]);
    });

    test('brackets nest as far as a state holds and no further', () {
      final text = '${'[' * 2000}\n${']' * 2000}\na = 1';
      final h = Highlighter(tomlLanguage, text);
      expect(h.tokens(2).first, const Token(TokenKind.key, 'a'));
    });
  });

  group('ini and dotenv', () {
    test('a value goes on after a backslash at the end of the line', () {
      final h = Highlighter(iniLanguage, 'a = b \\\n  c ; d\ne = 1');
      expect(h.tokens(0).last, const Token(TokenKind.escape, r'\'));
      expect(h.tokens(1).last, const Token(TokenKind.comment, '; d'));
      expect(h.tokens(2).first, const Token(TokenKind.key, 'e'));
    });

    test('an escaped backslash does not carry the line on', () {
      final h = Highlighter(iniLanguage, 'a = b \\\\\nc = 1');
      expect(h.tokens(1).first, const Token(TokenKind.key, 'c'));
    });

    test('a quote that does not close ends with its line in ini', () {
      final h = Highlighter(iniLanguage, 'a = "b\nc = 1');
      expect(h.tokens(1).first, const Token(TokenKind.key, 'c'));
    });

    test('and goes on to the closing quote in a dotenv', () {
      final h = Highlighter(dotenvLanguage, 'a = "b\nc = 1"\nd = 1');
      expect(_line(h, 1), [
        (TokenKind.string, 'c = 1"'),
      ]);
      expect(h.tokens(2).first, const Token(TokenKind.key, 'd'));
    });

    test('a hash after a value starts a comment, one inside it does not', () {
      final h = Highlighter(iniLanguage, 'a = #fff\nb = c #d\ne=http://x/#y');
      expect(h.tokens(0).any((t) => t.kind == TokenKind.comment), isFalse);
      expect(h.tokens(1).last, const Token(TokenKind.comment, '#d'));
      expect(h.tokens(2).any((t) => t.kind == TokenKind.comment), isFalse);
    });
  });

  group('makefile', () {
    test('a comment and a text line carry on after a backslash', () {
      final h = Highlighter(
        makefileLanguage,
        '# a \\\nb = 1\nc = 1 \\\n  \$(X) # d\ne = 1',
      );
      expect(h.tokens(1).single.kind, TokenKind.comment);
      expect(_kindsOf(h, 3, r'$(X)'), [TokenKind.variable]);
      expect(h.tokens(3).last.kind, TokenKind.comment);
      expect(h.tokens(4).first, const Token(TokenKind.key, 'e'));
    });

    test('define bodies nest to their endef', () {
      final h = Highlighter(
        makefileLanguage,
        'define A\nx: y\ndefine B\nendef\nz = 1\nendef\nw = 1',
      );
      for (final line in [1, 2, 3, 4]) {
        expect(h.tokens(line).any((t) => t.kind == TokenKind.key), isFalse);
      }
      expect(h.tokens(5), [const Token(TokenKind.keyword, 'endef')]);
      expect(h.tokens(6).first, const Token(TokenKind.key, 'w'));
    });

    test('a recipe is the shell, bash as the registry has it', () {
      final h = Highlighter(
        makefileLanguage,
        'all:\n\t@echo "\$(X)" | wc\n\techo \\\n\t  b\n\tx',
      );
      expect(_kindsOf(h, 1, 'echo'), [TokenKind.function]);
      expect(_kindsOf(h, 1, '|'), [TokenKind.operator]);
      expect(_joined(h, 3), '\t  b');
      expect(_kindsOf(h, 4, 'x'), [TokenKind.function]);
    });
  });

  group('dockerfile', () {
    test('an instruction carries on over comments and blank lines', () {
      final h = Highlighter(
        dockerfileLanguage,
        'RUN a \\\n# c\n\n  && b\nFROM x',
      );
      expect(h.tokens(1).single.kind, TokenKind.comment);
      expect(_kindsOf(h, 3, 'b'), [TokenKind.function]);
      expect(h.tokens(4).first, const Token(TokenKind.keyword, 'FROM'));
    });

    test('RUN <<EOF holds a bash script to its delimiter', () {
      final h = Highlighter(
        dockerfileLanguage,
        'RUN <<EOF\nif x; then echo a; fi\nEOF\nCMD x',
      );
      expect(_kindsOf(h, 1, 'if'), [TokenKind.keyword]);
      expect(_kindsOf(h, 1, 'echo'), [TokenKind.function]);
      expect(h.tokens(2).single, const Token(TokenKind.string, 'EOF'));
      expect(h.tokens(3).first, const Token(TokenKind.keyword, 'CMD'));
    });

    test('a script ends at the delimiter even inside one of its strings', () {
      final h = Highlighter(
        dockerfileLanguage,
        'RUN <<EOF\necho "a\nEOF\nCMD x',
      );
      expect(h.tokens(2).single, const Token(TokenKind.string, 'EOF'));
      expect(h.tokens(3).first, const Token(TokenKind.keyword, 'CMD'));
    });

    test('other heredocs are strings, and so is one of COPY', () {
      final h = Highlighter(
        dockerfileLanguage,
        'RUN cat <<A <<B\nx \$y\nA\nz\nB\nCOPY <<C /f\nif x\nC\nCMD x',
      );
      expect(h.tokens(1).single.kind, TokenKind.string);
      expect(h.tokens(3).single.kind, TokenKind.string);
      expect(h.tokens(6).single.kind, TokenKind.string);
      expect(h.tokens(8).first.kind, TokenKind.keyword);
    });

    test('a here-string and `<<` after a word open no heredoc', () {
      final h = Highlighter(
        dockerfileLanguage,
        'RUN cat <<< x\nRUN a<<b\nCMD x',
      );
      expect(h.tokens(2).first, const Token(TokenKind.keyword, 'CMD'));
    });

    test('the escape directive makes a backtick carry a line on', () {
      final h = Highlighter(
        dockerfileLanguage,
        '# escape=`\nRUN a `\n  b\nRUN c \\\nCMD x',
      );
      expect(h.tokens(0).single.kind, TokenKind.annotation);
      expect(_kindsOf(h, 2, 'b'), [TokenKind.function]);
      // a backslash carries nothing on: the next line is an instruction
      expect(h.tokens(4).first, const Token(TokenKind.keyword, 'CMD'));
    });

    test('ENV names are keys, whether they are written A=1 or A 1', () {
      final h = Highlighter(dockerfileLanguage, 'ENV A=1 B="x"\nENV C 2');
      expect(_kindsOf(h, 0, 'A'), [TokenKind.key]);
      expect(_kindsOf(h, 0, 'B'), [TokenKind.key]);
      expect(_kindsOf(h, 1, 'C'), [TokenKind.key]);
    });
  });

  group('cmake', () {
    test('a bracket comment ends at the bracket of its own level', () {
      final h = Highlighter(
        cmakeLanguage,
        '#[==[ a ]] b\n]=] c ]==] set(X 1)\nset(Y 1)',
      );
      expect(h.tokens(0).single.kind, TokenKind.comment);
      expect(h.tokens(1).first, const Token(TokenKind.comment, ']=] c ]==]'));
      expect(_kindsOf(h, 1, 'set'), [TokenKind.keyword]);
      expect(_kindsOf(h, 2, 'Y'), [TokenKind.key]);
    });

    test('a bracket argument is a string to its bracket', () {
      final h = Highlighter(cmakeLanguage, 'message([[a\n#b ]] c)');
      expect(_joined(h, 1), '#b ]] c)');
      expect(h.tokens(1).first, const Token(TokenKind.string, '#b ]]'));
    });

    test('a quoted argument and the arguments go on over lines', () {
      final h = Highlighter(
        cmakeLanguage,
        'set(A "x\n  \${B} y"\n  PARENT_SCOPE\n)\nset(C 1)',
      );
      expect(_kindsOf(h, 1, r'${B}'), [TokenKind.variable]);
      expect(_kindsOf(h, 2, 'PARENT_SCOPE'), [TokenKind.keyword]);
      expect(_kindsOf(h, 4, 'C'), [TokenKind.key]);
    });

    test('parentheses nest, a name after a closed command is plain', () {
      final h = Highlighter(
        cmakeLanguage,
        'if(a AND (b\n OR c))\nset(X)\nfoo bar',
      );
      expect(_kindsOf(h, 0, 'AND'), [TokenKind.keyword]);
      expect(_kindsOf(h, 1, 'OR'), [TokenKind.keyword]);
      expect(_kindsOf(h, 2, 'set'), [TokenKind.keyword]);
      expect(h.tokens(3).single.kind, TokenKind.plain);
    });
  });

  group('go.mod and linker scripts', () {
    test('a require block holds paths, not directives', () {
      final h = Highlighter(
        gomodLanguage,
        'require (\n\tgo v1\n\tmodule v1.0.0\n)\nmodule m',
      );
      expect(_kindsOf(h, 1, 'go'), isEmpty);
      expect(_kindsOf(h, 2, 'module'), isEmpty);
      expect(_kindsOf(h, 2, 'v1.0.0'), [TokenKind.number]);
      expect(_kindsOf(h, 4, 'module'), [TokenKind.keyword]);
    });

    test('a block comment goes on over lines', () {
      final h = Highlighter(linkerScriptLanguage, '/* a\nb\nc */ ENTRY(x)');
      expect(h.tokens(1).single.kind, TokenKind.comment);
      expect(_kindsOf(h, 2, 'ENTRY'), [TokenKind.keyword]);
    });
  });

  group('sql', () {
    test('block comments nest and go on over lines', () {
      final h = Highlighter(sqlLanguage, '/* a /* b\n*/ c\n*/ select');
      expect(h.tokens(1).single.kind, TokenKind.comment);
      expect(h.tokens(2).first, const Token(TokenKind.comment, '*/'));
      expect(_kindsOf(h, 2, 'select'), [TokenKind.keyword]);
    });

    test('a string and a dollar-quoted string go on over lines', () {
      final h = Highlighter(
        sqlLanguage,
        "'a\nselect '' b'; \$t\$\nfrom\n\$t\$ where",
      );
      expect(_kindsOf(h, 1, 'select'), isEmpty);
      expect(h.tokens(1).first.kind, TokenKind.string);
      expect(h.tokens(2).single.kind, TokenKind.string);
      expect(_kindsOf(h, 3, 'where'), [TokenKind.keyword]);
    });

    test('keywords are told in any case, names after a dot are not', () {
      final h = Highlighter(sqlLanguage, 'SeLeCt t.Order, key, primary key');
      expect(_kindsOf(h, 0, 'SeLeCt'), [TokenKind.keyword]);
      expect(_kindsOf(h, 0, 'Order'), isEmpty);
      expect(_kindsOf(h, 0, 'key'), [TokenKind.keyword]);
    });

    test('a Bash heredoc named SQL holds it', () {
      final h = Highlighter(
        bashLanguage,
        "psql <<'SQL'\nselect 1 -- c\nfrom t;\nSQL\necho x",
      );
      expect(_kindsOf(h, 1, 'select'), [TokenKind.keyword]);
      expect(_kindsOf(h, 1, '1'), [TokenKind.number]);
      expect(_kindsOf(h, 2, 'from'), [TokenKind.keyword]);
      expect(h.tokens(3).single, const Token(TokenKind.string, 'SQL'));
      expect(_kindsOf(h, 4, 'echo'), [TokenKind.function]);
    });

    test('an unquoted delimiter holds a string, not the language', () {
      final h = Highlighter(bashLanguage, 'psql <<SQL\nselect 1\nSQL');
      expect(h.tokens(1).single.kind, TokenKind.string);
    });
  });

  // No clock: lines at the longest a lexer is given, of what would make a
  // pass over the rest of the line for each of its starts, and sources of
  // many lines whose states must not grow with them.
  group('linear', () {
    test('what opens and never closes is lexed once, by every language', () {
      const unclosed = [
        r'$(',
        r'${',
        r'$<',
        '"',
        "'",
        '[a (',
        '[=[',
        '#[=[',
        r'$a$',
        '/*',
        '<<A ',
        '`',
        '{',
        '[',
      ];
      for (final language in [
        tomlLanguage,
        iniLanguage,
        dotenvLanguage,
        makefileLanguage,
        dockerfileLanguage,
        cmakeLanguage,
        gomodLanguage,
        linkerScriptLanguage,
        sqlLanguage,
      ]) {
        for (final piece in unclosed) {
          for (final prefix in ['', 'RUN ', 'set(', 'a = ', 'a: ', 'SELECT ']) {
            final text = prefix + piece * (60000 ~/ piece.length);
            expect(
              _joined(Highlighter(language, text), 0),
              text,
              reason: '${language.name} $prefix$piece',
            );
          }
        }
      }
    });

    test('a dockerfile line with a hash for each of many words', () {
      final text = 'ENV ${' ' * 30000}${'# ' * 15000}';
      expect(_joined(Highlighter(dockerfileLanguage, text), 0), text);
    });

    test('the states of sources of many lines stay as few as the nesting', () {
      for (final (language, open, more) in [
        (tomlLanguage, 'a = [', 'x,'),
        (cmakeLanguage, 'set(A', 'x'),
        (sqlLanguage, "'a", 'x'),
        (makefileLanguage, r'a = b \', r'x \'),
        (dockerfileLanguage, r'RUN a \', r'x \'),
        (iniLanguage, r'a = b \', r'x \'),
        (linkerScriptLanguage, '/* a', 'x'),
        (gomodLanguage, 'require (', 'x'),
      ]) {
        final table = StateTable();
        final scanner = TokenScanner('', table);
        var state = StateId.root;
        for (var i = 0; i < 20000; i++) {
          scanner.reset(i == 0 ? open : more);
          state = language.lexer.lexLine(scanner, state);
        }
        expect(table.length, lessThan(8), reason: language.name);
      }
    });
  });
}
