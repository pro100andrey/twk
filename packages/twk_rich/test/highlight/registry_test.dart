// Finding a language: by name and alias, by the extension or name of a file,
// by a shebang line; the default registry cannot change, a fork can.
import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';

import 'highlighter_test.dart' show CommentLexer;

const _tmpl = Language(
  name: 'tmpl',
  lexer: CommentLexer(),
  extensions: ['tmpl'],
);
const _blade = Language(
  name: 'blade',
  lexer: CommentLexer(),
  extensions: ['blade.tmpl'],
  fileNames: ['makefile'],
  interpreters: ['bladerun'],
);

void main() {
  final standard = LanguageRegistry.standard;

  test('finds a language by name or alias, in any case', () {
    expect(standard.byName('dart'), dartLanguage);
    expect(standard.byName('JSON'), jsonLanguage);
    expect(standard.byName('Yml'), yamlLanguage);
    expect(standard.byName('tsx'), typescriptLanguage);
    expect(standard.byName('text'), Language.plain);
    expect(standard.byName('cobol'), isNull);
    expect(standard.named('cobol'), Language.plain);
    expect(standard.named(''), Language.plain);
  });

  test('numbers the languages and gives them back', () {
    expect(standard.idOf(Language.plain), 0);
    for (final language in standard.all) {
      expect(standard.at(standard.idOf(language)), same(language));
    }
    expect(standard.all, [Language.plain, ...languages]);
    expect(standard.idOf(_tmpl), -1);
  });

  test('finds the language of a file by its longest extension', () {
    expect(standard.byFile('main.dart'), dartLanguage);
    expect(standard.byFile('lib/src/Main.DART'), dartLanguage);
    expect(standard.byFile(r'C:\x\y\run.sh'), bashLanguage);
    expect(standard.byFile('index.d.ts'), typescriptLanguage);
    expect(standard.byFile('index.ts'), typescriptLanguage);
    expect(standard.byFile('a.b.c.yaml'), yamlLanguage);
    expect(standard.byFile('notes'), isNull);
    expect(standard.byFile('dir.dart/notes'), isNull);
    expect(standard.byFile('.dart'), isNull, reason: 'a hidden file');
    expect(standard.byFile(''), isNull);
  });

  test('finds the language of a file by its whole name first', () {
    expect(standard.byFile('home/.bashrc'), bashLanguage);
    expect(standard.byFile('.ZSHRC'), bashLanguage);
  });

  test('finds the language of a shebang line', () {
    for (final (line, language) in [
      ('#!/bin/sh', bashLanguage),
      ('#!/usr/bin/env bash', bashLanguage),
      ('#! /usr/bin/env -S python3 -u', pythonLanguage),
      ('#!/usr/bin/env LC_ALL=C python3.11', pythonLanguage),
      ('#!/usr/bin/python2.7', pythonLanguage),
      ('#!/usr/bin/node --harmony', javascriptLanguage),
    ]) {
      expect(standard.byShebang(line), language, reason: line);
    }
    for (final line in [
      '',
      '#',
      '# /bin/sh',
      '#!',
      '#!/usr/bin/env',
      '#!/x/y',
    ]) {
      expect(standard.byShebang(line), isNull, reason: line);
    }
  });

  test('forFile reads the first line when the name does not tell', () {
    expect(standard.forFile('a.dart', firstLine: '#!/bin/sh'), dartLanguage);
    expect(standard.forFile('run', firstLine: '#!/bin/sh'), bashLanguage);
    expect(standard.forFile('run', firstLine: 'x'), Language.plain);
    expect(standard.forFile('run'), Language.plain);
  });

  test('the standard registry cannot change, a fork can', () {
    expect(() => standard.register(_tmpl), throwsStateError);
    final fork = standard.fork()..register(_tmpl);
    expect(fork.byName('tmpl'), _tmpl);
    expect(fork.byFile('a.tmpl'), _tmpl);
    expect(standard.byName('tmpl'), isNull);
    expect(fork.byName('dart'), dartLanguage);
    expect(fork.all, [...standard.all, _tmpl]);
  });

  test('an extension longer than another wins; a later claim replaces', () {
    final fork = standard.fork()
      ..register(_tmpl)
      ..register(_blade);
    expect(fork.byFile('page.blade.tmpl'), _blade);
    expect(fork.byFile('page.tmpl'), _tmpl);
    expect(fork.byFile('Makefile'), _blade);
    expect(fork.byShebang('#!/usr/bin/env bladerun'), _blade);
    const other = Language(
      name: 'blade',
      lexer: CommentLexer(),
      extensions: ['bld'],
    );
    fork.register(other);
    expect(fork.byName('blade'), other);
    expect(fork.byFile('x.bld'), other);
    expect(fork.byFile('page.blade.tmpl'), _tmpl, reason: 'its old claims go');
    expect(fork.idOf(other), fork.idOf(_tmpl) + 1, reason: 'same place');
    expect(fork.idOf(_blade), -1);
  });

  test('languageNamed uses the registry', () {
    expect(languageNamed('PY'), pythonLanguage);
    expect(languageNamed('nope'), Language.plain);
    expect(languageNamed('js', among: [jsonLanguage]), Language.plain);
  });
}
