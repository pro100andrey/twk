/// C#.
library;

import '../lexer.dart';
import '../word_set.dart';
import 'c_family.dart';

/// C#: keywords, contextual keywords where they are not calls or members,
/// built-in types, the types `class`, `struct` and the like declare and
/// names in CapitalCase, calls, numbers, characters and strings with
/// escapes, directives (`#region`) at the start of a line, and `///`
/// comments. Verbatim strings (`@"..."`, the quote doubled inside), raw
/// strings of three quotes and block comments go on across lines, and so do
/// the strings interpolated with `$` (`$"a {b + 1}"`, `$$"""..{{x}}.."""`):
/// the code in their braces is C# again, inside it other strings.
const csharpLanguage = Language(
  name: 'csharp',
  aliases: ['cs', 'c#'],
  extensions: ['cs', 'csx'],
  lexer: _CSharpLexer(),
);

final _keywords = WordSet.split(
  'abstract as base break case catch checked class const continue default '
  'delegate do else enum event explicit extern finally fixed for foreach '
  'goto if implicit in interface internal is lock namespace new operator out '
  'override params private protected public readonly ref return sealed '
  'sizeof stackalloc static struct switch this throw try typeof unchecked '
  'unsafe using virtual volatile while record init required',
);

final _soft = WordSet.split(
  'add alias and ascending async await by descending dynamic equals from '
  'get global group into join let managed nameof nint nuint not notnull on '
  'or orderby partial remove select set unmanaged value var when where with '
  'yield file scoped',
);

final _types = WordSet.split(
  'bool byte char decimal double float int long object sbyte short string '
  'uint ulong ushort void',
);

final _constants = WordSet.split('true false null');
final _introducers = WordSet.split('class struct interface enum record new');

final class _CSharpLexer extends CFamilyLexer {
  const _CSharpLexer()
    : super(
        interpolation: Interpolation.brace,
        tripleQuotes: true,
        rawTriples: true,
        csharpStrings: true,
        preprocessor: true,
      );

  @override
  WordSet get keywords => _keywords;

  @override
  WordSet get softKeywords => _soft;

  @override
  WordSet get types => _types;

  @override
  WordSet get constants => _constants;

  @override
  WordSet get introducers => _introducers;
}
