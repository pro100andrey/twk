/// What a lexer splits a line of source into: tokens of a [TokenKind], kept
/// packed ([PackedToken], [LineTokens]) and, where a piece of text is wanted
/// with its kind, as a [Token].
library;

import 'dart:convert';
import 'dart:typed_data';

/// What a piece of source is, which picks its style in a `SyntaxTheme`. Each
/// language uses the kinds it has; what Pygments calls a token of a kind is
/// the guide for what a lexer gives it.
enum TokenKind {
  /// Text of no other kind: names, blanks, and what a lexer does not know.
  plain,

  /// A reserved word or one that acts as a keyword where it stands: `if`,
  /// `class`, `return`.
  keyword,

  /// The name of a type: a built-in one, and by convention one that starts
  /// with a capital, a YAML tag, or a Rust lifetime.
  type,

  /// The name of a function or method where it is declared or called, a
  /// Rust macro, or the command of a shell command line.
  function,

  /// A variable a language marks as one: `$x` in a shell, a string
  /// interpolation or a Rust macro, the name an assignment of a shell sets,
  /// a YAML anchor or alias.
  variable,

  /// A literal constant other than a number: `true`, `false`, `null`.
  constant,

  /// A string or character literal, its quotes included, or text a
  /// language takes as a string: a heredoc, a YAML scalar, a regular
  /// expression literal, the format spec of a Python f-string.
  string,

  /// An escape sequence in a string: `\n`, `\u{1F600}`, `''` in YAML,
  /// `{{` in a Python f-string.
  escape,

  /// A number literal, its prefix and suffix included: `0xFF`, `1.5e3`,
  /// `10u32`.
  number,

  /// A comment, its markers included.
  comment,

  /// An annotation, decorator, attribute or directive: `@override`,
  /// `#[derive(Debug)]`, `%YAML 1.2`.
  annotation,

  /// The key of a mapping in data: of a JSON object, a YAML mapping.
  key,

  /// Brackets, separators and delimiters: `( ) { } , ;`, and those that
  /// open and close an interpolation.
  punctuation,

  /// An operator: `+`, `=`, `=>`, `&&`, a shell's `|` and redirections.
  operator,

  /// A line a diff adds.
  inserted,

  /// A line a diff removes.
  deleted,

  /// A header of a diff: of a file, of a hunk.
  heading,

  /// The name of a markup tag: `div` in `<div>`, `</div>`, a template tag.
  tag,

  /// The name of an attribute of a tag or element: `class` in
  /// `<a class="x">`, a TOML or INI key in a table.
  attribute,

  /// A property or field name: `color` in a CSS rule, a member after a dot.
  property,

  /// The name of a namespace, package or module: `std` in `std::io`.
  namespace,

  /// A selector of a style sheet: `.row > a:hover`.
  selector,

  /// A regular expression literal, its delimiters and flags included.
  regex,

  /// A macro, or a preprocessor directive: `#include`, `#define`, `println!`.
  macro,

  /// A comment that documents the declaration it is by: `///`, `/** */`, a
  /// docstring.
  docComment,

  /// A heading of a markup document: `# Title`, a setext heading.
  markupHeading,

  /// Strong emphasis in markup: `**bold**`.
  markupBold,

  /// Emphasis in markup: `*italic*`.
  markupItalic,

  /// A link in markup: `[text](url)`, an autolink.
  markupLink,

  /// Code in markup: `` `code` ``, a fenced block's fence line.
  markupCode,
}

/// A piece of a line of source and what it is: [text] of [kind].
final class Token {
  /// [text] of [kind].
  const Token(this.kind, this.text);

  /// What the text is, which picks its style.
  final TokenKind kind;

  /// The text, without the line break that ends a line.
  final String text;

  @override
  bool operator ==(Object other) =>
      other is Token && other.kind == kind && other.text == text;

  @override
  int get hashCode => Object.hash(kind, text);

  @override
  String toString() => '${kind.name}${jsonEncode(text)}';
}

/// The longest line a lexer is given, in UTF-16 code units: what a line
/// has beyond it is not lexed and is plain. It keeps every token end within
/// the 24 bits of a [PackedToken].
const maxTokenizedLineLength = 65536;

/// A token of a line as one word: the offset where it ends (up to
/// [maxTokenizedLineLength]) in the 24 bits above the 8 bits of its
/// [TokenKind]'s index. Where it starts is where the token before it ends.
extension type const PackedToken._(int word) {
  /// The token of [kind] that ends at [end].
  PackedToken(int end, TokenKind kind) : this._((end << 8) | kind.index);

  /// The code unit offset in the line where the token ends.
  int get end => word >>> 8;

  /// What the token is.
  TokenKind get kind => TokenKind.values[word & 0xFF];
}

/// The tokens of one line, as [count] [PackedToken] words of an [arena]
/// from [offset]: a view that holds no tokens of its own.
///
/// The words give the ends of tokens in order and cover the line from its
/// start; what the last one leaves of the line (all of it when there are
/// none) is [TokenKind.plain] and is no word, so a line that is plain to
/// its end, or empty, has fewer words than tokens. A token never has
/// length 0.
final class LineTokens {
  /// The [count] words of [arena] from [offset].
  const LineTokens(this.arena, this.offset, this.count);

  /// The tokens of no line: a line that is plain throughout.
  static final empty = LineTokens(Uint32List(0), 0, 0);

  /// The words the tokens are in, which other lines' tokens share.
  final Uint32List arena;

  /// Where in [arena] the first word is.
  final int offset;

  /// How many tokens there are, the plain tail not counted.
  final int count;

  /// Where token [i] ends.
  int tokenEnd(int i) => arena[offset + i] >>> 8;

  /// Where token [i] starts: where the one before it ends, 0 for the first.
  int tokenStart(int i) => i == 0 ? 0 : tokenEnd(i - 1);

  /// What token [i] is.
  TokenKind tokenKind(int i) => TokenKind.values[arena[offset + i] & 0xFF];

  /// Where the last token ends and the plain tail starts; 0 with none.
  int get lastEnd => count == 0 ? 0 : tokenEnd(count - 1);

  /// The index of the token that has the code unit at [codeUnitOffset]: the
  /// first that ends after it, found in O(log [count]). It is [count], the
  /// plain tail, when none does.
  int tokenAt(int codeUnitOffset) {
    var low = 0;
    var high = count;
    while (low < high) {
      final mid = (low + high) >>> 1;
      if (tokenEnd(mid) > codeUnitOffset) {
        high = mid;
      } else {
        low = mid + 1;
      }
    }
    return low;
  }

  /// The tokens as [Token]s of the text of [line] they are for, the plain
  /// tail a token of its own.
  List<Token> toTokens(String line) {
    final tokens = <Token>[];
    var start = 0;
    for (var i = 0; i < count; i++) {
      final end = tokenEnd(i);
      tokens.add(Token(tokenKind(i), line.substring(start, end)));
      start = end;
    }
    if (start < line.length) {
      tokens.add(Token(TokenKind.plain, line.substring(start)));
    }
    return List.unmodifiable(tokens);
  }
}
