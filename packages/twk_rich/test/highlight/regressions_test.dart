import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

import 'tokens.dart';

void main() {
  test('surrogate-pair escapes are not split in bash and python', () {
    expect(lexed(bashLanguage, r'"a\😀b"'), r'string"\"a\\😀b\""');
    expect(lexed(bashLanguage, r'\😀'), r'escape"\\😀"');
    expect(
      lexed(bashLanguage, r"$'a\😀b'"),
      r'''string"$'a" escape"\\😀" string"b'"''',
    );
    expect(lexed(pythonLanguage, r"r'\😀'"), r'''string"r'\\😀'"''');
  });

  test('unicode escape bounds in dart, javascript, rust, and json', () {
    expect(
      lexed(dartLanguage, r"'\u{10FFFF}' '\u{110000}' '\u12Z4'"),
      r'''string"'" escape"\\u{10FFFF}" string"'" " " '''
      r'''string"'" escape"\\u" string"{110000}'" " " '''
      r'''string"'" escape"\\u" string"12Z4'"''',
    );
    expect(
      lexed(javascriptLanguage, r"'\u{1234567}' '\u12'"),
      r'''string"'" escape"\\u" string"{1234567}'" " " '''
      r'''string"'" escape"\\u" string"12'"''',
    );
    expect(
      lexed(rustLanguage, r'"\u{1F_600}" "\u{1234567}"'),
      r'''string"\"" escape"\\u{1F_600}" string"\"" " " '''
      r'''string"\"" escape"\\u" string"{1234567}\""''',
    );
    expect(
      lexed(jsonLanguage, r'"\u123Z" "\u0041"'),
      r'''string"\"" escape"\\u" string"123Z\"" " " '''
      r'''string"\"" escape"\\u0041" string"\""''',
    );
  });

  test('4-quote and 5-quote triple strings close in dart and python', () {
    expect(
      lexed(dartLanguage, '"""a"""" + 1'),
      r'string"\"\"\"a\"\"\"\"" " " operator"+" " " number"1"',
    );
    expect(
      lexed(pythonLanguage, "'''x''''' + 1"),
      'string"\'\'\'x\'\'\'\'\'" " " operator"+" " " number"1"',
    );
  });

  test('javascript treats slash after this or super as division', () {
    expect(
      lexed(javascriptLanguage, 'this / 2 + super / 2'),
      'keyword"this" " " operator"/" " " number"2" " " operator"+" '
      '" " keyword"super" " " operator"/" " " number"2"',
    );
  });

  test('generic function calls are highlighted in dart, js, go, and rust', () {
    expect(
      lexed(dartLanguage, 'foo<int>(1)'),
      'function"foo" operator"<" type"int" operator">" punctuation"(" '
      'number"1" punctuation")"',
    );
    expect(
      lexed(javascriptLanguage, 'foo<T>(1)'),
      'function"foo" operator"<" type"T" operator">" punctuation"(" '
      'number"1" punctuation")"',
    );
    expect(
      lexed(goLanguage, 'foo[int](1)'),
      'function"foo" punctuation"[" type"int" punctuation"](" '
      'number"1" punctuation")"',
    );
    expect(
      lexed(rustLanguage, 'foo::<i32>(1)'),
      'function"foo" punctuation"::" operator"<" type"i32" operator">" '
      'punctuation"(" number"1" punctuation")"',
    );
  });

  test('bash handles multiple heredocs and braces in expansion', () {
    const multiHeredocHeader =
        'function"cat" " " operator"<<" string"\'A\'" " " '
        'operator"<<" string"\'B\'"';
    expect(
      lexed(bashLanguage, "cat <<'A' <<'B'\none\nA\ntwo\nB\necho hi"),
      [
        multiHeredocHeader,
        'string"one"',
        'string"A"',
        'string"two"',
        'string"B"',
        'function"echo" " hi"',
      ].join('\n'),
    );
    expect(
      lexed(bashLanguage, r'echo ${x:-"}"} after'),
      r'function"echo" " " variable"${x:-\"}\"}" " after"',
    );
  });

  test('yaml supports explicit indent and top-level block scalars', () {
    expect(
      lexed(yamlLanguage, '---\n|\n  top\nkey: |2\n  hello\n next: 1'),
      [
        'punctuation"---"',
        'punctuation"|"',
        '"  " string"top"',
        'key"key" punctuation":" " " punctuation"|2"',
        '"  " string"hello"',
        '" " key"next" punctuation":" " " number"1"',
      ].join('\n'),
    );
  });

  test('CodeView uses segmenterOf(context) for ambiguous-width lines', () {
    final controller = CodeViewController();
    final shot = Shot(
      CodeView('→→→', controller: controller, autofocus: true),
      4,
      2,
      ambiguousWidth: 2,
    );
    expect(shot.vt.cell(0, 0).text, '→');
    controller.dispose();
  });
}
