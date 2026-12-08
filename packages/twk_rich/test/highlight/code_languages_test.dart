// The programming languages, one construct at a time: how they are found,
// what each makes of what goes on over lines (what the samples show whole),
// the code in their strings, the text around PHP's code, JSX, Markdown's
// front matter, and that none of them keeps more states, or does more work,
// than its input is long.
import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';

/// The `(kind, text)` of every token of line [line] of [code].
List<(TokenKind, String)> _line(Highlighter code, int line) => [
  for (final t in code.tokens(line)) (t.kind, t.text),
];

/// The kinds of the tokens of line [line] with [text], in order.
List<TokenKind> _kindsOf(Highlighter code, int line, String text) => [
  for (final t in code.tokens(line))
    if (t.text == text) t.kind,
];

/// The kind of the first token of line [line] that has [text] in it, a plain
/// one that has blanks round it included.
TokenKind? _kindOf(Highlighter code, int line, String text) {
  for (final t in code.tokens(line)) {
    if (t.text.contains(text)) {
      return t.kind;
    }
  }
  return null;
}

/// Whether every token of line [line] is of [kind].
bool _all(Highlighter code, int line, TokenKind kind) =>
    code.tokens(line).every((t) => t.kind == kind);

String _joined(Highlighter h, int line) =>
    h.tokens(line).map((t) => t.text).join();

/// How many states a source of [lines] lines (the first [open], the rest
/// [more]) of [language] makes in a table.
int _states(Language language, String open, String more, [int lines = 20000]) {
  final table = StateTable();
  final scanner = TokenScanner('', table);
  var state = StateId.root;
  for (var i = 0; i < lines; i++) {
    scanner.reset(i == 0 ? open : more);
    state = language.lexer.lexLine(scanner, state);
  }
  return table.length;
}

/// [node] and what it reaches, remade in [table].
LexStateNode? _copy(LexStateNode? node, StateTable table) => node == null
    ? null
    : table.node(
        node.mode,
        flags: node.flags,
        text: node.text,
        lang: node.lang,
        parent: _copy(node.parent, table),
        inner: _copy(node.inner, table),
      );

void main() {
  group('registry', () {
    final registry = LanguageRegistry.standard;

    test('finds each language by the names of its files', () {
      for (final (path, language) in [
        ('main.c', cLanguage),
        ('main.cpp', cppLanguage),
        ('a/b.hpp', cppLanguage),
        ('util.h', cppLanguage),
        ('Program.cs', csharpLanguage),
        ('Main.java', javaLanguage),
        ('App.kt', kotlinLanguage),
        ('build.gradle', groovyLanguage),
        ('Deps.groovy', groovyLanguage),
        ('main.swift', swiftLanguage),
        ('app.rb', rubyLanguage),
        ('Gemfile', rubyLanguage),
        ('Rakefile', rubyLanguage),
        ('index.php', phpLanguage),
        ('page.phtml', phpLanguage),
        ('init.lua', luaLanguage),
        ('boot.s', assemblyLanguage),
        ('start.asm', assemblyLanguage),
      ]) {
        expect(registry.byFile(path), language, reason: path);
      }
      expect(
        registry.forFile('run', firstLine: '#!/usr/bin/env ruby'),
        rubyLanguage,
      );
    });

    test('finds each language by name', () {
      for (final (name, language) in [
        ('c', cLanguage),
        ('C++', cppLanguage),
        ('cxx', cppLanguage),
        ('c#', csharpLanguage),
        ('cs', csharpLanguage),
        ('java', javaLanguage),
        ('kt', kotlinLanguage),
        ('gradle', groovyLanguage),
        ('swift', swiftLanguage),
        ('rb', rubyLanguage),
        ('php', phpLanguage),
        ('lua', luaLanguage),
        ('asm', assemblyLanguage),
        ('nasm', assemblyLanguage),
      ]) {
        expect(registry.byName(name), language, reason: name);
      }
    });
  });

  group('c and c++', () {
    test('a block comment goes on over lines', () {
      final h = Highlighter(cLanguage, 'a /* x\nint y;\n*/ b');
      expect(_all(h, 1, TokenKind.comment), isTrue);
      expect(_line(h, 2).first, (TokenKind.comment, '*/'));
      expect(_kindOf(h, 2, 'b'), TokenKind.plain);
    });

    test('a line comment a backslash ends goes on to the next line', () {
      final h = Highlighter(cLanguage, '// a \\\nb \\\nc\nint d');
      expect(_all(h, 1, TokenKind.comment), isTrue);
      expect(_all(h, 2, TokenKind.comment), isTrue);
      expect(_kindsOf(h, 3, 'int'), [TokenKind.type]);
    });

    test('a line comment goes no further without a backslash', () {
      final h = Highlighter(cLanguage, '// a\nint b');
      expect(_kindsOf(h, 1, 'int'), [TokenKind.type]);
    });

    test('a directive is a macro, and its header a string', () {
      final h = Highlighter(cLanguage, '  #  include <stdio.h>\nx = a # b');
      expect(_line(h, 0), [
        (TokenKind.plain, '  '),
        (TokenKind.macro, '#  include'),
        (TokenKind.plain, ' '),
        (TokenKind.string, '<stdio.h>'),
      ]);
      expect(_kindsOf(h, 1, '#'), [TokenKind.punctuation]);
    });

    test('a raw string goes on to its own closing delimiter', () {
      final h = Highlighter(
        cppLanguage,
        'auto s = R"x(a\n  )" */ "\n  )y" )x"; int z;',
      );
      expect(_all(h, 1, TokenKind.string), isTrue);
      expect(_line(h, 2).first, (TokenKind.string, '  )y" )x"'));
      expect(_kindsOf(h, 2, 'int'), [TokenKind.type]);
    });

    test('a raw string with no delimiter ends at )"', () {
      final h = Highlighter(cppLanguage, 'R"(a\n)" int');
      expect(_line(h, 1).first, (TokenKind.string, ')"'));
      expect(_kindsOf(h, 1, 'int'), [TokenKind.type]);
    });

    test('R"... with a space in its delimiter is no raw string', () {
      final h = Highlighter(cppLanguage, 'R"a b(x)a b"\nint');
      expect(_kindsOf(h, 1, 'int'), [TokenKind.type]);
    });

    test('c has no raw strings and no attributes', () {
      final h = Highlighter(cLanguage, 'R"(a\nint');
      expect(_kindsOf(h, 1, 'int'), [TokenKind.type], reason: 'a plain string');
    });

    test('a name before :: is a namespace', () {
      final h = Highlighter(cppLanguage, 'std::move(x)');
      expect(h.tokens(0).first, const Token(TokenKind.namespace, 'std'));
    });
  });

  group('csharp', () {
    test('a verbatim string goes on over lines, its doubled quote escaped', () {
      final h = Highlighter(
        csharpLanguage,
        'var a = @"x ""q"" y\nsecond\\n";\nb',
      );
      expect(_line(h, 0).last, (TokenKind.string, ' y'));
      expect(_kindsOf(h, 0, '""'), [TokenKind.escape, TokenKind.escape]);
      expect(_line(h, 1), [
        (TokenKind.string, r'second\n"'),
        (TokenKind.punctuation, ';'),
      ], reason: 'no backslash escapes, and the quote ends it');
    });

    test('an interpolation is code, a doubled brace is not', () {
      final h = Highlighter(csharpLanguage, r'var a = $"x{{y}} {n + 1} z";');
      expect(_kindsOf(h, 0, '{{'), [TokenKind.escape]);
      expect(_kindsOf(h, 0, '}}'), [TokenKind.escape]);
      expect(_kindsOf(h, 0, '1'), [TokenKind.number]);
      expect(_kindsOf(h, 0, '{'), [TokenKind.punctuation]);
    });

    test('a string in an interpolation does not end the outer one', () {
      final h = Highlighter(csharpLanguage, r'$"a {f("}" + b)} c" + d');
      expect(_kindsOf(h, 0, '"}"'), [TokenKind.string]);
      expect(h.tokens(0).last, const Token(TokenKind.plain, ' d'));
      expect(_kindsOf(h, 0, 'f'), [TokenKind.function]);
    });

    test('an interpolation goes on over lines', () {
      final h = Highlighter(csharpLanguage, '\$"a {\n  x + 1\n} b";\nint c');
      expect(_kindsOf(h, 1, '1'), [TokenKind.number]);
      expect(_line(h, 2).first, (TokenKind.punctuation, '}'));
      expect(_kindsOf(h, 3, 'int'), [TokenKind.type]);
    });

    test('a raw string of three quotes holds quotes and no escapes', () {
      final h = Highlighter(
        csharpLanguage,
        'var a = """\nx "y" \\n\n""";\nint b',
      );
      expect(_all(h, 1, TokenKind.string), isTrue);
      expect(_kindsOf(h, 3, 'int'), [TokenKind.type]);
    });

    test('a raw interpolated string takes its braces by its dollars', () {
      final h = Highlighter(csharpLanguage, '\$\$"""\na {x} b {{y}} c\n""";');
      expect(_kindOf(h, 1, 'y'), TokenKind.plain);
      expect(
        _line(
          h,
          1,
        ).where((t) => t.$1 == TokenKind.punctuation).map((t) => t.$2),
        ['{{', '}}'],
      );
    });

    test('a directive at the start of a line is a macro', () {
      final h = Highlighter(csharpLanguage, '#region x\n#endregion');
      expect(h.tokens(0).first, const Token(TokenKind.macro, '#region'));
    });
  });

  group('java, kotlin and groovy', () {
    test('a java text block goes on over lines, with escapes', () {
      final h = Highlighter(
        javaLanguage,
        's = """\n  a \\n "b"\n  """;\nint c',
      );
      expect(_kindsOf(h, 1, r'\n'), [TokenKind.escape]);
      expect(_all(h, 2, TokenKind.string), isFalse);
      expect(_kindsOf(h, 3, 'int'), [TokenKind.type]);
    });

    test('a doc comment goes on over lines', () {
      final h = Highlighter(javaLanguage, '/**\n * a\n */ int b');
      expect(_all(h, 1, TokenKind.docComment), isTrue);
      expect(_line(h, 2).first, (TokenKind.docComment, ' */'));
    });

    test('a java block comment does not nest', () {
      final h = Highlighter(javaLanguage, '/* a /* b */ int c');
      expect(_kindsOf(h, 0, 'int'), [TokenKind.type]);
    });

    test('a kotlin block comment nests', () {
      final h = Highlighter(kotlinLanguage, '/* a /* b */ int c\n*/ int d');
      expect(_all(h, 0, TokenKind.comment), isTrue);
      expect(_kindOf(h, 1, 'int'), TokenKind.plain);
      expect(_line(h, 1).first, (TokenKind.comment, '*/'));
    });

    test('a kotlin template is code, and a raw string has no escapes', () {
      final h = Highlighter(
        kotlinLanguage,
        r'val a = "x $n ${f("}" + b)} \n"'
        '\nval r = """\\n \$m"""',
      );
      expect(_kindsOf(h, 0, r'$n'), [TokenKind.variable]);
      expect(_kindsOf(h, 0, '"}"'), [TokenKind.string]);
      expect(_kindsOf(h, 0, r'\n'), [TokenKind.escape]);
      expect(_kindsOf(h, 1, r'\n'), isEmpty);
      expect(_kindsOf(h, 1, r'$m'), [TokenKind.variable]);
    });

    test('a kotlin template nests as deep as the code does', () {
      final h = Highlighter(
        kotlinLanguage,
        r'"a ${"b ${"c ${d} e"} f"} g"'
        '\nx',
      );
      expect(_kindOf(h, 0, 'd'), TokenKind.plain);
      expect(h.tokens(0).last, const Token(TokenKind.string, ' g"'));
      expect(h.tokens(1).single, const Token(TokenKind.plain, 'x'));
    });

    test('a groovy single quoted string has no template, a double has', () {
      final h = Highlighter(
        groovyLanguage,
        "'''a \$b\n\$c'''\n\"\"\"a \$b.c.d \${e}\n\"\"\"",
      );
      expect(_kindsOf(h, 0, r'$b'), isEmpty);
      expect(_all(h, 1, TokenKind.string), isTrue);
      expect(_kindsOf(h, 2, r'$b.c.d'), [TokenKind.variable]);
      expect(
        _kindsOf(h, 2, '{'),
        isEmpty,
        reason: r'${ is punctuation, joined',
      );
    });

    test('an annotation, and the keyword it is not', () {
      final h = Highlighter(javaLanguage, '@a.B(c) @interface D');
      expect(h.tokens(0).first, const Token(TokenKind.annotation, '@a.B'));
      expect(_kindsOf(h, 0, '@interface'), [TokenKind.keyword]);
    });
  });

  group('swift', () {
    test('block comments nest and go on over lines', () {
      final h = Highlighter(swiftLanguage, '/* a /* b */\n c */ let x');
      expect(_all(h, 0, TokenKind.comment), isTrue);
      expect(_all(h, 1, TokenKind.comment), isFalse);
      expect(_kindsOf(h, 1, 'let'), [TokenKind.keyword]);
    });

    test('an interpolation closes at its matching parenthesis', () {
      final h = Highlighter(swiftLanguage, r'"a \(f(1, ")")) b" + c');
      expect(_kindsOf(h, 0, '")"'), [TokenKind.string]);
      expect(h.tokens(0).last, const Token(TokenKind.plain, ' c'));
      expect(_kindsOf(h, 0, ' b"'), [TokenKind.string]);
    });

    test(
      'a raw string ends at its quote and hash, and escapes with its hash',
      () {
        final h = Highlighter(
          swiftLanguage,
          r'#"a \n "q" \#n \#(x) "# + b',
        );
        expect(_kindsOf(h, 0, r'\n'), isEmpty, reason: 'one backslash is text');
        expect(_kindsOf(h, 0, r'\#n'), [TokenKind.escape]);
        expect(_kindOf(h, 0, 'x'), TokenKind.plain);
        expect(h.tokens(0).last, const Token(TokenKind.plain, ' b'));
      },
    );

    test('a string of three quotes goes on, and ends at three', () {
      final h = Highlighter(
        swiftLanguage,
        'let s = """\n  a "b" \\(c)\n  """\nlet d',
      );
      expect(_kindOf(h, 1, 'c'), TokenKind.plain);
      expect(_kindsOf(h, 1, r'\('), [TokenKind.punctuation]);
      expect(_kindsOf(h, 3, 'let'), [TokenKind.keyword]);
    });

    test('a macro is #name, and the first line may start with #!', () {
      final h = Highlighter(swiftLanguage, '#!/usr/bin/swift\n#if X');
      expect(_all(h, 0, TokenKind.comment), isTrue);
      expect(h.tokens(1).first, const Token(TokenKind.macro, '#if'));
    });
  });

  group('ruby', () {
    test('a heredoc is text up to its label, interpolating', () {
      final h = Highlighter(
        rubyLanguage,
        'x = <<~EOS\n  a #{b} \\t\n  EOS\ny = 1',
      );
      expect(_line(h, 0).last, (TokenKind.string, '<<~EOS'));
      expect(_kindsOf(h, 1, '#{'), [TokenKind.punctuation]);
      expect(_kindsOf(h, 1, r'\t'), [TokenKind.escape]);
      expect(_all(h, 2, TokenKind.string), isTrue);
      expect(_kindOf(h, 3, 'y'), TokenKind.plain);
      expect(_kindsOf(h, 3, '1'), [TokenKind.number]);
    });

    test('a quoted label makes the heredoc raw', () {
      final h = Highlighter(rubyLanguage, "x = <<-'E'\n a #{b} \\t\n E\ny");
      expect(_all(h, 1, TokenKind.string), isTrue);
      expect(_all(h, 2, TokenKind.string), isTrue);
    });

    test('a label that is not alone on its line does not end the heredoc', () {
      final h = Highlighter(rubyLanguage, 'x = <<EOS\nEOS x\n EOS\nEOS\ny');
      expect(_all(h, 1, TokenKind.string), isTrue);
      expect(_all(h, 2, TokenKind.string), isTrue, reason: '<<EOS is not <<-');
      expect(_line(h, 3), [(TokenKind.string, 'EOS')]);
      expect(_kindOf(h, 4, 'y'), TokenKind.plain);
    });

    test('two heredocs on one line are read in turn', () {
      final h = Highlighter(rubyLanguage, 'f(<<A, <<B)\na1\nA\nb1\nB\nz');
      expect(_all(h, 1, TokenKind.string), isTrue);
      expect(_all(h, 2, TokenKind.string), isTrue);
      expect(_all(h, 3, TokenKind.string), isTrue);
      expect(_kindOf(h, 5, 'z'), TokenKind.plain);
    });

    test('a percent literal nests its brackets', () {
      final h = Highlighter(rubyLanguage, 'a = %w[b [c] d]\ne');
      expect(
        h.tokens(0).last,
        const Token(TokenKind.string, '%w[b [c] d]'),
      );
      expect(_kindOf(h, 1, 'e'), TokenKind.plain);
    });

    test(
      'a slash is a regular expression where a value goes, else divides',
      () {
        final h = Highlighter(
          rubyLanguage,
          'a = /b+/i\nc = d / e / f\nfoo /x/',
        );
        expect(_kindOf(h, 0, 'b+'), TokenKind.regex);
        expect(_kindsOf(h, 1, '/'), [TokenKind.operator, TokenKind.operator]);
        expect(_kindOf(h, 2, 'x'), TokenKind.regex);
      },
    );

    test('a string goes on over lines and interpolates code with strings', () {
      final h = Highlighter(rubyLanguage, 'a = "x #{f("}")}\n y" + b');
      expect(_kindsOf(h, 0, '"}"'), [TokenKind.string]);
      expect(h.tokens(1).first.kind, TokenKind.string);
      expect(_kindOf(h, 1, 'b'), TokenKind.plain);
    });

    test('=begin and =end make a comment, __END__ ends the code', () {
      final h = Highlighter(
        rubyLanguage,
        '=begin\nx = 1\n=end\ny\n__END__\nz = 1',
      );
      expect(_all(h, 1, TokenKind.comment), isTrue);
      expect(_kindOf(h, 3, 'y'), TokenKind.plain);
      expect(_all(h, 5, TokenKind.plain), isTrue);
    });

    test('a symbol, a key, and a method that ends in ?', () {
      final h = Highlighter(rubyLanguage, 'f(a: :b, c?)\ndef d? = e');
      expect(_kindsOf(h, 0, 'a'), [TokenKind.key]);
      expect(_kindsOf(h, 0, ':b'), [TokenKind.constant]);
      expect(_kindsOf(h, 1, 'd?'), [TokenKind.function]);
    });
  });

  group('php', () {
    test('the text around the code is html, and the code is php', () {
      final h = Highlighter(
        phpLanguage,
        '<p class="a">\n<?php \$a = 1; ?>\n</p>',
      );
      expect(_kindsOf(h, 0, 'p'), [TokenKind.tag]);
      expect(_line(h, 1).first, (TokenKind.macro, '<?php'));
      expect(_kindsOf(h, 1, r'$a'), [TokenKind.variable]);
      expect(_kindsOf(h, 1, '?>'), [TokenKind.macro]);
      expect(_kindsOf(h, 2, 'p'), [TokenKind.tag]);
    });

    test('code goes on over lines until its ?>', () {
      final h = Highlighter(
        phpLanguage,
        '<?php\nif (\$a) {\n  echo 1;\n}\n?>\n<b>',
      );
      expect(_kindsOf(h, 2, 'echo'), [TokenKind.keyword]);
      expect(_kindsOf(h, 5, 'b'), [TokenKind.tag]);
    });

    test('a line comment ends at ?>, a string and a block comment do not', () {
      final h = Highlighter(
        phpLanguage,
        '<?php // a ?> <b>\n<?php "?>"; /* ?> */ \$x',
      );
      expect(_kindsOf(h, 0, 'b'), [TokenKind.tag]);
      expect(
        _kindsOf(h, 1, '?>'),
        isEmpty,
        reason: 'in a string, in a comment',
      );
      expect(_kindsOf(h, 1, r'$x'), [TokenKind.variable]);
    });

    test('html resumes inside an attribute value after a block of code', () {
      final h = Highlighter(phpLanguage, r'<a class="<?= $c ?>b c">');
      expect(_kindsOf(h, 0, 'class'), [TokenKind.attribute]);
      expect(_kindOf(h, 0, 'b c'), TokenKind.string);
    });

    test('html resumes in a tag split over lines around a block', () {
      final h = Highlighter(
        phpLanguage,
        '<a\n<?php \$x = 1; ?>\n  href="y">\ntext',
      );
      expect(_kindsOf(h, 2, 'href'), [TokenKind.attribute]);
      expect(_kindOf(h, 2, '"y"'), TokenKind.string);
      expect(_kindOf(h, 3, 'text'), TokenKind.plain);
    });

    test('a script goes on in its own state after a block of code', () {
      final h = Highlighter(
        phpLanguage,
        '<script>\nvar a; /*\n<?php echo 1; ?>\nb */\n</script>\n<p>',
      );
      expect(_kindOf(h, 3, 'b'), TokenKind.comment);
      expect(_kindsOf(h, 4, 'script'), [TokenKind.tag]);
      expect(_kindsOf(h, 5, 'p'), [TokenKind.tag]);
    });

    test('lexing from the state before any line equals lexing straight', () {
      const lines = [
        r'<a class="<?= $c ?>b"',
        r'  <?php if ($x) { ?> id=',
        '<?php // c ?>"q"',
        '<script> var a = `',
        r'<?php echo "{$y}"; ?>',
        'x`; </script>',
        '<!-- <?php /* ?> -->',
        '*/ ?> done',
      ];
      final table = StateTable();
      final scanner = TokenScanner('', table);
      var state = StateId.root;
      final states = [state];
      final straight = <List<Token>>[];
      for (final line in lines) {
        scanner.reset(line);
        state = phpLanguage.lexer.lexLine(scanner, state);
        straight.add(scanner.tokens());
        states.add(state);
      }
      for (var from = 0; from < lines.length; from++) {
        // a table of its own that never saw the lines before
        final other = StateTable();
        final fresh = TokenScanner('', other);
        var s = other.idOf(
          _copy(table[states[from]], other),
        );
        for (var i = from; i < lines.length; i++) {
          fresh.reset(lines[i]);
          s = phpLanguage.lexer.lexLine(fresh, s);
          expect(fresh.tokens(), straight[i], reason: 'from $from, line $i');
          expect(
            other[s]?.toString(),
            table[states[i + 1]]?.toString(),
            reason: 'from $from, state after line $i',
          );
        }
      }
    });

    test('the states html makes around code are bounded', () {
      const open = '<a class="<?= 1 ?>';
      const more = '<b <?= 1 ?>';
      expect(_states(phpLanguage, open, more), lessThan(20));
      expect(
        _states(phpLanguage, open, more),
        _states(phpLanguage, open, more, 100),
      );
      expect(
        _states(phpLanguage, '<script><?php ?>', '<?php ?>x = `<?php ?>'),
        lessThan(20),
      );
    });

    test('a bare <?xml is text, <?= opens code', () {
      final h = Highlighter(phpLanguage, '<?xml version="1.0"?>\n<?= \$a ?>');
      expect(_kindsOf(h, 0, '<?php'), isEmpty);
      expect(h.tokens(0).any((t) => t.kind == TokenKind.macro), isFalse);
      expect(h.tokens(1).first, const Token(TokenKind.macro, '<?='));
    });

    test('a heredoc and a nowdoc go on to their label, even indented', () {
      final h = Highlighter(
        phpLanguage,
        '<?php\n\$a = <<<EOT\n  x \$b {\$c->d}\n  EOT;\n'
        "\$e = <<<'N'\n\$f\nN;\n\$g",
      );
      expect(_kindsOf(h, 2, r'$b'), [TokenKind.variable]);
      expect(_kindsOf(h, 2, r'$c'), [TokenKind.variable]);
      expect(_kindsOf(h, 3, ';'), [TokenKind.punctuation]);
      expect(_all(h, 5, TokenKind.string), isTrue);
      expect(_kindsOf(h, 7, r'$g'), [TokenKind.variable]);
    });

    test(
      'a double quoted string interpolates, a single quoted one does not',
      () {
        final h = Highlighter(
          phpLanguage,
          '<?php "a \$b[0] \${c} {\$d}"; \'a \$b\\\'\';',
        );
        expect(_kindsOf(h, 0, r'$b'), [
          TokenKind.variable,
        ]);
        expect(_kindsOf(h, 0, r'$d'), [TokenKind.variable]);
        expect(_kindsOf(h, 0, r"\'"), [TokenKind.escape]);
      },
    );

    test('a string goes on over lines', () {
      final h = Highlighter(phpLanguage, '<?php "a\nb ?> c" . \$x');
      expect(_all(h, 1, TokenKind.string), isFalse);
      expect(_kindsOf(h, 1, r'$x'), [TokenKind.variable]);
      expect(_kindsOf(h, 1, '?>'), isEmpty);
    });

    test('names are namespaced and constants cased', () {
      final h = Highlighter(phpLanguage, r'<?php new \A\B(); IF (TRUE) {}');
      expect(_kindsOf(h, 0, r'\A\B'), [TokenKind.type]);
      expect(_kindsOf(h, 0, 'IF'), [TokenKind.keyword]);
      expect(_kindsOf(h, 0, 'TRUE'), [TokenKind.constant]);
    });
  });

  group('lua', () {
    test('a long bracket goes on to the bracket of its own level', () {
      final h = Highlighter(luaLanguage, 'a = [==[x\n]] ]=] y\n]==] b');
      expect(_all(h, 1, TokenKind.string), isTrue);
      expect(_line(h, 2).first, (TokenKind.string, ']==]'));
      expect(_kindOf(h, 2, 'b'), TokenKind.plain);
    });

    test('a long comment likewise, and -- [ is no long bracket', () {
      final h = Highlighter(luaLanguage, '--[=[ a\n]] b\n]=] c\n--[ d\ne');
      expect(_all(h, 1, TokenKind.comment), isTrue);
      expect(_kindOf(h, 2, 'c'), TokenKind.plain);
      expect(_all(h, 3, TokenKind.comment), isTrue);
      expect(_kindOf(h, 4, 'e'), TokenKind.plain);
    });

    test('a string a backslash ends the line of goes on', () {
      final h = Highlighter(luaLanguage, 'a = "x\\\ny" .. b\nc = "z\nd');
      expect(_all(h, 1, TokenKind.string), isFalse);
      expect(_line(h, 1).first, (TokenKind.string, 'y"'));
      expect(_kindOf(h, 3, 'd'), TokenKind.plain, reason: 'no backslash');
    });

    test(r'a string a \z ends the line of goes on too', () {
      final h = Highlighter(
        luaLanguage,
        r'a = "x\z'
        '\n  y" .. b\nc',
      );
      expect(_line(h, 1).first, (TokenKind.string, '  y"'));
      expect(_kindOf(h, 2, 'c'), TokenKind.plain);
    });

    test('a function is where it is declared and called', () {
      final h = Highlighter(luaLanguage, 'function a.b:c() end\nf"x"\ng{1}');
      expect(_kindsOf(h, 0, 'c'), [TokenKind.function]);
      expect(_kindsOf(h, 1, 'f'), [TokenKind.function]);
      expect(_kindsOf(h, 2, 'g'), [TokenKind.function]);
    });
  });

  group('assembly', () {
    test('a block comment goes on over lines', () {
      final h = Highlighter(assemblyLanguage, 'mov /* a\nb */ ax');
      expect(_all(h, 1, TokenKind.comment), isFalse);
      expect(_line(h, 1).first, (TokenKind.comment, 'b */'));
    });

    test(
      'a hash is a comment where a comment can start, else an immediate',
      () {
        final h = Highlighter(
          assemblyLanguage,
          '# a\n  mov r0, #42 # b\nmov r0, #-1',
        );
        expect(_all(h, 0, TokenKind.comment), isTrue);
        expect(_kindsOf(h, 1, '#42'), [TokenKind.number]);
        expect(_kindsOf(h, 1, '# b'), [TokenKind.comment]);
        expect(_kindsOf(h, 2, '#-1'), [TokenKind.number]);
      },
    );

    test('@ is a comment before a blank, a symbol type otherwise', () {
      final h = Highlighter(
        assemblyLanguage,
        '.type f, @function\nmov a ; x\nb @ c',
      );
      expect(_kindsOf(h, 0, '@function'), [TokenKind.annotation]);
      expect(_kindsOf(h, 2, '@ c'), [TokenKind.comment]);
    });

    test('a mnemonic starts a statement, also after a label', () {
      final h = Highlighter(
        assemblyLanguage,
        'a: mov rax, 1\n1: b 1b\n.L2: ret',
      );
      expect(_kindsOf(h, 0, 'mov'), [TokenKind.keyword]);
      expect(_kindsOf(h, 1, 'b'), [TokenKind.keyword]);
      expect(_kindsOf(h, 1, '1b'), [TokenKind.number]);
      expect(_kindsOf(h, 2, 'ret'), [TokenKind.keyword]);
      expect(_kindsOf(h, 0, 'rax'), [TokenKind.variable]);
    });
  });

  group('jsx', () {
    test('tags, attributes and the text between are told apart', () {
      final h = Highlighter(
        javascriptLanguage,
        'const a = <div className="x" id={y}>hi <Foo.Bar/></div>;\nlet b = 1',
      );
      expect(_kindsOf(h, 0, 'div'), [TokenKind.tag, TokenKind.tag]);
      expect(_kindsOf(h, 0, 'className'), [TokenKind.attribute]);
      expect(_kindsOf(h, 0, '"x"'), [TokenKind.string]);
      expect(_kindsOf(h, 0, 'Foo.Bar'), [TokenKind.type]);
      expect(_kindOf(h, 0, 'y'), TokenKind.plain);
      expect(_kindOf(h, 0, 'hi '), TokenKind.plain);
      expect(_kindsOf(h, 1, 'let'), [TokenKind.keyword], reason: 'code again');
    });

    test('an element goes on over lines to its closing tag', () {
      final h = Highlighter(
        javascriptLanguage,
        'x = (\n  <ul\n    a="1"\n  >\n    <li>one</li>\n    text if for\n  </ul>\n);\nif (a) {}',
      );
      expect(_kindsOf(h, 2, 'a'), [TokenKind.attribute]);
      expect(_kindsOf(h, 4, 'li'), [TokenKind.tag, TokenKind.tag]);
      expect(_kindsOf(h, 5, 'if'), isEmpty, reason: 'text, not a keyword');
      expect(_kindsOf(h, 6, 'ul'), [TokenKind.tag]);
      expect(_kindsOf(h, 8, 'if'), [TokenKind.keyword]);
    });

    test('an expression is code, with strings, objects and more jsx', () {
      final h = Highlighter(
        javascriptLanguage,
        '<a>{f("}", {k: 1}) && <b c={d}/>} if</a>',
      );
      expect(_kindsOf(h, 0, '"}"'), [TokenKind.string]);
      expect(_kindsOf(h, 0, 'f'), [TokenKind.function]);
      expect(_kindsOf(h, 0, 'b'), [TokenKind.tag]);
      expect(_kindsOf(h, 0, 'c'), [TokenKind.attribute]);
      expect(_kindOf(h, 0, ' if'), TokenKind.plain, reason: 'text again');
    });

    test('an expression goes on over lines', () {
      final h = Highlighter(
        javascriptLanguage,
        '<a>{\n  items.map(i =>\n    <b>{i}</b>)\n}</a>\nlet z',
      );
      expect(_kindsOf(h, 1, 'map'), [TokenKind.function]);
      expect(_kindsOf(h, 2, 'b'), [TokenKind.tag, TokenKind.tag]);
      expect(_kindsOf(h, 4, 'let'), [TokenKind.keyword]);
    });

    test('a fragment, and a string of an attribute over lines', () {
      final h = Highlighter(
        javascriptLanguage,
        'a = <><b c="x\ny" /></>;\nlet d',
      );
      expect(_all(h, 1, TokenKind.string), isFalse);
      expect(_line(h, 1).first, (TokenKind.string, 'y"'));
      expect(_kindsOf(h, 2, 'let'), [TokenKind.keyword]);
    });

    test('a < after a value is a comparison', () {
      final h = Highlighter(javascriptLanguage, 'if (a < b && c > d) {}');
      expect(_kindOf(h, 0, 'b'), TokenKind.plain);
      expect(_kindsOf(h, 0, '<'), [TokenKind.operator]);
    });

    test('in typescript a type argument or assertion is no tag', () {
      final h = Highlighter(
        typescriptLanguage,
        'const f = <T,>(x: T) => x;\nconst g = <string>y;\nconst h = <Tag a="1"/>;',
      );
      expect(_kindsOf(h, 0, 'T'), [TokenKind.type, TokenKind.type]);
      expect(_kindsOf(h, 1, 'string'), [TokenKind.type]);
      expect(_kindsOf(h, 2, 'Tag'), [TokenKind.type]);
      expect(_kindsOf(h, 2, 'a'), [TokenKind.attribute]);
    });

    test('a template expression holds jsx, and the other way round', () {
      final h = Highlighter(
        javascriptLanguage,
        r'a = `x ${<b>{`y ${z}`}</b>} w`'
        '\nlet q',
      );
      expect(_kindsOf(h, 0, 'b'), [TokenKind.tag, TokenKind.tag]);
      expect(_kindsOf(h, 0, ' w`'), [TokenKind.string]);
      expect(_kindsOf(h, 1, 'let'), [TokenKind.keyword]);
    });
  });

  group('markdown front matter', () {
    test('a document that starts with --- has yaml up to the next ---', () {
      final h = Highlighter(
        markdownLanguage,
        '---\ntitle: "A"\ntags: [a, b]\n---\n# Head\n\ntext: not yaml',
      );
      expect(_line(h, 0), [(TokenKind.punctuation, '---')]);
      expect(h.tokens(1).first, const Token(TokenKind.key, 'title'));
      expect(_kindsOf(h, 2, 'tags'), [TokenKind.key]);
      expect(_line(h, 3), [(TokenKind.punctuation, '---')]);
      expect(_line(h, 4).first.$1, TokenKind.markupHeading);
      expect(_kindsOf(h, 6, 'text'), isEmpty);
    });

    test('... ends it too, and a --- on a later line is a rule', () {
      final h = Highlighter(
        markdownLanguage,
        '---\na: 1\n...\ntext\n\n---\nb: 2',
      );
      expect(_line(h, 2), [(TokenKind.punctuation, '...')]);
      expect(_kindOf(h, 3, 'text'), TokenKind.plain);
      expect(_line(h, 5), [(TokenKind.punctuation, '---')]);
      expect(_kindsOf(h, 6, 'b'), isEmpty, reason: 'not yaml after a rule');
    });

    test('--- on the first line only: the front matter is not a later one', () {
      final h = Highlighter(markdownLanguage, 'text\n---\na: 1\n---');
      expect(_kindsOf(h, 2, 'a'), isEmpty);
    });

    test('an edit of the first line makes and unmakes it', () {
      final h = Highlighter(markdownLanguage, '# a\nk: 1\n---\nx');
      expect(_kindsOf(h, 1, 'k'), isEmpty);
      h.update('---\nk: 1\n---\nx');
      expect(_kindsOf(h, 1, 'k'), [TokenKind.key]);
      h.update('x\nk: 1\n---\nx');
      expect(_kindsOf(h, 1, 'k'), isEmpty);
    });
  });

  group('linear', () {
    test('what goes on over lines is kept in as few states as it nests', () {
      for (final (language, open, more) in [
        (cLanguage, '/* a', 'x'),
        (cLanguage, r'// a \', r'x \'),
        (cppLanguage, 'R"x(a', 'x'),
        (csharpLanguage, 'a = @"x', 'x'),
        (csharpLanguage, 'a = """', 'x'),
        (csharpLanguage, r'a = $"{', 'x'),
        (javaLanguage, '"""', 'x'),
        (kotlinLanguage, '"""a', r'x $y'),
        (groovyLanguage, "'''a", 'x'),
        (swiftLanguage, '#"""', 'x'),
        (swiftLanguage, r'"\(', 'x'),
        (rubyLanguage, 'a = <<~E', 'x'),
        (rubyLanguage, 'a = "', 'x'),
        (rubyLanguage, 'a = %w[', 'x'),
        (phpLanguage, '<?php "a', 'x'),
        (phpLanguage, '<?php <<<E', 'x'),
        (phpLanguage, '<p', 'x'),
        (luaLanguage, 'a = [==[', 'x'),
        (luaLanguage, '--[[', 'x'),
        (assemblyLanguage, '/*', 'x'),
        (javascriptLanguage, 'a = <b>', 'x'),
        (javascriptLanguage, 'a = <b c="', 'x'),
        (markdownLanguage, '---', 'x: 1'),
      ]) {
        expect(
          _states(language, open, more),
          lessThan(8),
          reason: '${language.name}: $open',
        );
      }
    });

    test('nesting is held to the depth of a state', () {
      for (final (language, open) in [
        (kotlinLanguage, r'"${'),
        (csharpLanguage, r'$"{'),
        (swiftLanguage, r'"\('),
        (rubyLanguage, '"#{'),
        (phpLanguage, r'<?php "{$'),
        (javascriptLanguage, '<a>{'),
        (javascriptLanguage, '<a>'),
        (kotlinLanguage, '/*'),
        (swiftLanguage, '/*'),
      ]) {
        final table = StateTable();
        final scanner = TokenScanner('', table);
        var state = StateId.root;
        for (var i = 0; i < 3000; i++) {
          scanner.reset(open);
          state = language.lexer.lexLine(scanner, state);
        }
        expect(
          table[state]?.depth ?? 0,
          lessThanOrEqualTo(StateTable.maxDepth),
          reason: '${language.name}: $open',
        );
        expect(table.length, lessThan(300), reason: '${language.name}: $open');
      }
    });

    test('a line of unclosed openers is lexed once, giving its text back', () {
      const unclosed = [
        '"',
        "'",
        '`',
        '/*',
        '//',
        '#',
        '<',
        '<<',
        '<<<',
        'R"',
        'R"x(',
        r'$"{',
        r'${',
        r'\(',
        '#{',
        '[=[',
        '--[==[',
        '%w[',
        '<?php ',
        '<?',
        '{',
        '(',
        '<a ',
        '<a>{',
        '@"',
        '"""',
        '@',
        '?>',
        '/',
      ];
      for (final language in [
        cLanguage,
        cppLanguage,
        csharpLanguage,
        javaLanguage,
        kotlinLanguage,
        groovyLanguage,
        swiftLanguage,
        rubyLanguage,
        phpLanguage,
        luaLanguage,
        assemblyLanguage,
        javascriptLanguage,
        typescriptLanguage,
        markdownLanguage,
      ]) {
        for (final piece in unclosed) {
          for (final prefix in ['', '<?php ', '= ']) {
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

    test('a long bracket of a level too great for a state is no bracket', () {
      final text = '[${'=' * 300}[x\ny';
      final h = Highlighter(luaLanguage, text);
      expect(_kindOf(h, 1, 'y'), TokenKind.plain);
      expect(_all(h, 1, TokenKind.string), isFalse);
    });
  });
}
