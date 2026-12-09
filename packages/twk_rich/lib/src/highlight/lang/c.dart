/// C and C++.
library;

import '../lexer.dart';
import '../word_set.dart';
import 'c_family.dart';

/// C: keywords, built-in types, the types `struct`, `union` and `enum`
/// declare and names in CapitalCase, calls, numbers, characters and
/// strings with escapes (and their `L`, `u`, `U` and `u8` prefixes),
/// comments (a `//` one a backslash ends the line with goes on), and
/// preprocessor directives, `#include <header>` with its header as a
/// string. Block comments go on across lines.
const cLanguage = Language(
  name: 'c',
  extensions: ['c'],
  lexer: _CLexer(),
);

/// C++, which is C and: the keywords and `::` scopes of C++, `[[attributes]]`
/// and raw strings, `R"x(...)x"`, which go on across lines to the `)x"`
/// that ends them, however many lines and whatever they hold.
const cppLanguage = Language(
  name: 'cpp',
  aliases: ['c++', 'cxx', 'cc', 'hpp'],
  extensions: [
    'cpp',
    'cc',
    'cxx',
    'c++',
    'hpp',
    'hh',
    'hxx',
    'h',
    'ipp',
    'inl',
  ],
  lexer: _CppLexer(),
);

const _keywordList = [
  'auto', 'break', 'case', 'const', 'continue', 'default', 'do', 'else', //
  'enum', 'extern', 'for', 'goto', 'if', 'inline', 'register', 'restrict',
  'return', 'sizeof', 'static', 'struct', 'switch', 'typedef', 'union',
  'volatile', 'while', 'alignas', 'alignof', 'asm', 'constexpr',
  'static_assert', 'thread_local', 'typeof', 'typeof_unqual', '_Alignas',
  '_Alignof', '_Atomic', '_Generic', '_Noreturn', '_Static_assert',
  '_Thread_local', '__asm__', '__attribute__', '__extension__', '__inline',
  '__inline__', '__restrict', '__restrict__', '__volatile__',
];

const _cppKeywordList = [
  'and', 'and_eq', 'bitand', 'bitor', 'catch', 'class', 'compl', 'concept', //
  'consteval', 'constinit', 'const_cast', 'co_await', 'co_return', 'co_yield',
  'decltype', 'delete', 'dynamic_cast', 'explicit', 'export', 'final',
  'friend', 'mutable', 'namespace', 'new', 'noexcept', 'not', 'not_eq',
  'operator', 'or', 'or_eq', 'override', 'private', 'protected', 'public',
  'reinterpret_cast', 'requires', 'static_cast', 'template', 'this', 'throw',
  'try', 'typeid', 'typename', 'using', 'virtual', 'xor', 'xor_eq',
];

const _typeList = [
  'void', 'char', 'short', 'int', 'long', 'float', 'double', 'signed', //
  'unsigned', 'bool', '_Bool', '_Complex', '_Imaginary', '__int128', 'wchar_t',
  'char8_t', 'char16_t', 'char32_t', 'size_t', 'ssize_t', 'ptrdiff_t',
  'intptr_t', 'uintptr_t', 'int8_t', 'int16_t', 'int32_t', 'int64_t',
  'uint8_t', 'uint16_t', 'uint32_t', 'uint64_t', 'FILE',
];

final _cKeywords = WordSet(_keywordList);
final _cppKeywords = WordSet([..._keywordList, ..._cppKeywordList]);
final _types = WordSet(_typeList);
final _constants = WordSet.split('true false NULL nullptr');
final _introducers = WordSet.split('struct union enum class typename');
final _prefixes = WordSet.split('L u U u8');

final class _CLexer extends CFamilyLexer {
  const _CLexer()
    : super(
        preprocessor: true,
        includes: true,
        lineContinuation: true,
      );

  @override
  WordSet get keywords => _cKeywords;

  @override
  WordSet get types => _types;

  @override
  WordSet get constants => _constants;

  @override
  WordSet get introducers => _introducers;

  @override
  WordSet get stringPrefixes => _prefixes;
}

final class _CppLexer extends CFamilyLexer {
  const _CppLexer()
    : super(
        preprocessor: true,
        includes: true,
        lineContinuation: true,
        cppRawStrings: true,
        cppAttributes: true,
        scopes: true,
      );

  @override
  WordSet get keywords => _cppKeywords;

  @override
  WordSet get types => _types;

  @override
  WordSet get constants => _constants;

  @override
  WordSet get introducers => _introducers;

  @override
  WordSet get stringPrefixes => _prefixes;
}
