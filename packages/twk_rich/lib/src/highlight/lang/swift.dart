/// Swift.
library;

import '../lexer.dart';
import '../word_set.dart';
import 'c_family.dart';

/// Swift: keywords, built-in types and names in CapitalCase, calls,
/// attributes (`@MainActor`), `#if`-style macros, numbers and strings with
/// escapes. Block comments nest, and go on across lines. Strings of three
/// quotes go on across lines too, and so do raw ones, `#"..."#`, whose
/// escapes and interpolation take the same number of `#` (`\#(x)`); the
/// `\(code)` in a string is Swift again, ending at its matching `)`.
const swiftLanguage = Language(
  name: 'swift',
  extensions: ['swift'],
  lexer: _SwiftLexer(),
);

final _keywords = WordSet.split(
  'actor any as associatedtype async await break case catch class continue '
  'default defer deinit do else enum extension fallthrough fileprivate for '
  'func guard if import in indirect infix init inout internal is lazy let '
  'macro mutating nonisolated nonmutating open operator optional override '
  'postfix precedencegroup prefix private protocol public repeat required '
  'rethrows return rethrows static struct subscript super switch throw '
  'throws try typealias unowned var weak where while willSet didSet get set '
  'some',
);

final _types = WordSet.split(
  'Any AnyObject Bool Character Double Float Int Int8 Int16 Int32 Int64 '
  'Never Self String UInt UInt8 UInt16 UInt32 UInt64 Void Array Dictionary '
  'Set Optional',
);

final _constants = WordSet.split('true false nil self');
final _introducers = WordSet.split(
  'class struct enum protocol extension typealias actor associatedtype',
);

final class _SwiftLexer extends CFamilyLexer {
  const _SwiftLexer()
    : super(
        nestedComments: true,
        interpolation: Interpolation.paren,
        tripleQuotes: true,
        charLiterals: false,
        hashStrings: true,
        hashMacros: true,
        annotations: true,
      );

  @override
  WordSet get keywords => _keywords;

  @override
  WordSet get types => _types;

  @override
  WordSet get constants => _constants;

  @override
  WordSet get introducers => _introducers;
}
