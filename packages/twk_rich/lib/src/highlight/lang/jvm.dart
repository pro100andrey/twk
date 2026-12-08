/// Java, Kotlin and Groovy.
library;

import '../lexer.dart';
import '../word_set.dart';
import 'c_family.dart';

/// Java: keywords, built-in types and names in CapitalCase, calls,
/// annotations, numbers, characters and strings with escapes, and `/** */`
/// and `///` documentation comments. Text blocks (`"""`) and block comments
/// go on across lines.
const javaLanguage = Language(
  name: 'java',
  extensions: ['java'],
  lexer: _JavaLexer(),
);

/// Kotlin: Java's, with `fun`, `val` and the soft keywords, block comments
/// that nest, and string templates: `$name` and `${code}` in a string, one
/// of three quotes included (which has no escapes), the code being Kotlin
/// again and ending at the `}` that closes it.
const kotlinLanguage = Language(
  name: 'kotlin',
  aliases: ['kt', 'kts'],
  extensions: ['kt', 'kts'],
  lexer: _KotlinLexer(),
);

/// Groovy: Java's, with `def` and `trait`, strings in single quotes and
/// three, `'''` and `"""` going on across lines, and templates in the
/// double quoted ones: `$name`, `$a.b` and `${code}`. A `#!` line is a
/// comment.
const groovyLanguage = Language(
  name: 'groovy',
  aliases: ['gradle', 'gvy'],
  extensions: ['groovy', 'gradle', 'gvy'],
  lexer: _GroovyLexer(),
);

final _javaKeywords = WordSet.split(
  'abstract assert break case catch class const continue default do else '
  'enum extends final finally for goto if implements import instanceof '
  'interface native new package private protected public return static '
  'strictfp super switch synchronized this throw throws transient try '
  'volatile while record sealed permits non-sealed yield var',
);

final _javaTypes = WordSet.split(
  'boolean byte char double float int long short void String Object',
);

final _javaConstants = WordSet.split('true false null');
final _javaIntroducers = WordSet.split(
  'class interface enum record extends '
  'implements new',
);

final _kotlinKeywords = WordSet.split(
  'as break class continue do else for fun if in interface is object '
  'package return super this throw try typealias typeof val var when while',
);

final _kotlinSoft = WordSet.split(
  'by catch constructor delegate dynamic field file finally get import init '
  'param property receiver set setparam value where abstract actual annotation '
  'companion const crossinline data enum expect external final infix inline '
  'inner internal lateinit noinline open operator out override private '
  'protected public reified sealed suspend tailrec vararg',
);

final _kotlinTypes = WordSet.split(
  'Any Boolean Byte Char Double Float Int Long Nothing Number Short String '
  'Unit Array List Map Set',
);

final _kotlinConstants = WordSet.split('true false null');
final _kotlinIntroducers = WordSet.split('class interface object typealias');

final _groovyKeywords = WordSet.split(
  'abstract as assert break case catch class const continue def default do '
  'else enum extends final finally for goto if implements import in '
  'instanceof interface native new package private protected public return '
  'static strictfp super switch synchronized this threadsafe throw throws '
  'trait transient try volatile while var',
);

final _groovyTypes = WordSet.split(
  'boolean byte char double float int long short void String Object List '
  'Map Set',
);

final class _JavaLexer extends CFamilyLexer {
  const _JavaLexer() : super(tripleQuotes: true, annotations: true);

  @override
  WordSet get keywords => _javaKeywords;

  @override
  WordSet get types => _javaTypes;

  @override
  WordSet get constants => _javaConstants;

  @override
  WordSet get introducers => _javaIntroducers;
}

final class _KotlinLexer extends CFamilyLexer {
  const _KotlinLexer()
    : super(
        nestedComments: true,
        interpolation: Interpolation.dollar,
        tripleQuotes: true,
        rawTriples: true,
        annotations: true,
      );

  @override
  WordSet get keywords => _kotlinKeywords;

  @override
  WordSet get softKeywords => _kotlinSoft;

  @override
  WordSet get types => _kotlinTypes;

  @override
  WordSet get constants => _kotlinConstants;

  @override
  WordSet get introducers => _kotlinIntroducers;
}

final class _GroovyLexer extends CFamilyLexer {
  const _GroovyLexer()
    : super(
        interpolation: Interpolation.dollar,
        tripleQuotes: true,
        singleQuoteIsString: true,
        annotations: true,
        shebang: true,
        dottedTemplates: true,
      );

  @override
  WordSet get keywords => _groovyKeywords;

  @override
  WordSet get types => _groovyTypes;

  @override
  WordSet get constants => _javaConstants;

  @override
  WordSet get introducers => _javaIntroducers;
}
