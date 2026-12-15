/// The lexer the languages of the C family share: C, C++, C#, Java, Kotlin,
/// Groovy and Swift.
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import '../word_set.dart';

/// How a string of a language holds code.
enum Interpolation {
  /// No string does.
  none,

  /// `$name` and `${code}` in a string of double quotes (Kotlin, Groovy).
  dollar,

  /// `{code}` in a string whose quotes have a `$` before them (C#).
  brace,

  /// `\(code)` in any string (Swift).
  paren,
}

// The modes of the frames of the state.
const _comment = 0; // flags: depth * 2, plus 1 for a doc comment
const _string = 1; // flags: the _ bits below
const _interpolation = 2; // code in a string, a guest; flags: braces open
const _rawString = 3; // C++ `R"x(`: the text is what ends it, `)x"`
const _lineComment = 4; // a `//` comment a backslash goes on; flags: doc

const _double = 1;
const _triple = 2;
const _verbatim = 4;
const _noEscape = 8;
const _interpolates = 16;
// hashes (Swift) in bits 8 to 11 and dollars (C#) in bits 12 to 15
const _hashesShift = 8;
const _dollarsShift = 12;

final _noWords = WordSet(const []);

/// Prefixes of a C++ raw string: `R"x(...)x"`.
final _rawPrefixes = WordSet.split('R LR uR UR u8R');

const _braces = BalancedEmbedExit(openChar: _openBrace, closeChar: _closeBrace);
const _parens = BalancedEmbedExit(openChar: _openParen, closeChar: _closeParen);

/// A lexer of the C family, which a language makes by what it holds: its
/// words, and the constructs its strings and comments have. Everything
/// that goes on over lines, comments (nested ones where [nestedComments]),
/// strings of three quotes, verbatim and raw ones, and the code
/// interpolated in strings, is a frame of the state.
abstract base class CFamilyLexer extends Lexer {
  /// A lexer with the features a language has.
  const CFamilyLexer({
    this.nestedComments = false,
    this.interpolation = Interpolation.none,
    this.tripleQuotes = false,
    this.rawTriples = false,
    this.singleQuoteIsString = false,
    this.charLiterals = true,
    this.csharpStrings = false,
    this.hashStrings = false,
    this.annotations = false,
    this.preprocessor = false,
    this.hashMacros = false,
    this.includes = false,
    this.shebang = false,
    this.cppRawStrings = false,
    this.lineContinuation = false,
    this.cppAttributes = false,
    this.scopes = false,
    this.dottedTemplates = false,
  });

  /// Block comments nest.
  final bool nestedComments;

  /// What strings interpolate.
  final Interpolation interpolation;

  /// `"""` (and `'''` where [singleQuoteIsString]) open a string that goes
  /// on across lines.
  final bool tripleQuotes;

  /// Strings of three quotes have no escapes.
  final bool rawTriples;

  /// A string in single quotes, not a character.
  final bool singleQuoteIsString;

  /// Single quotes make a character literal.
  final bool charLiterals;

  /// `@"verbatim"` and `$"interpolated"` strings of C#.
  final bool csharpStrings;

  /// `#"raw"#` strings of Swift.
  final bool hashStrings;

  /// `@Name` is an annotation.
  final bool annotations;

  /// A `#` that starts a line is a preprocessor directive.
  final bool preprocessor;

  /// `#name` is a macro anywhere.
  final bool hashMacros;

  /// `#include <header>`: the header is a string.
  final bool includes;

  /// `#!` on the first line is a comment.
  final bool shebang;

  /// `R"x(...)x"` strings.
  final bool cppRawStrings;

  /// A `//` comment that ends with a backslash goes on to the next line.
  final bool lineContinuation;

  /// `[[attribute]]`.
  final bool cppAttributes;

  /// A name before `::` is a namespace.
  final bool scopes;

  /// `$a.b` in a template string takes the members.
  final bool dottedTemplates;

  /// The reserved words.
  WordSet get keywords;

  /// The built-in types.
  WordSet get types;

  /// `true`, `null` and the like.
  WordSet get constants;

  /// Words that are keywords unless a call or a member.
  WordSet get softKeywords => _noWords;

  /// Words after which the next name is a type.
  WordSet get introducers => _noWords;

  /// Letters before a quote that belong to the string (`L"x"`).
  WordSet get stringPrefixes => _noWords;

  @override
  StateId lexLine(TokenScanner s, StateId state) =>
      s.states.idOf(_lex(s, s.states[state]));

  LexStateNode? _lex(TokenScanner s, LexStateNode? start) {
    var frame = start;
    if (frame == null && s.pos == 0 && shebang && s.startsWith('#!')) {
      s.emitRest(TokenKind.comment);
      return null;
    }
    if (frame?.mode == _lineComment && s.atEnd) {
      return null;
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => _blockComment(s, frame!),
        _string => _stringBody(s, frame!),
        _interpolation => _interpolate(s, frame!),
        _rawString => _rawBody(s, frame!),
        _lineComment => _continuedComment(s, frame!),
        _ => _code(s),
      };
    }
    // a string on one line ends with it, unless code interpolated in it
    // goes on: that is the frame, and the string is below it
    var carried = frame;
    while (carried != null &&
        carried.mode == _string &&
        carried.flags & (_triple | _verbatim) == 0) {
      carried = carried.parent;
    }
    return carried;
  }

  LexStateNode? _interpolate(TokenScanner s, LexStateNode frame) {
    final string = frame.parent!;
    final exit = interpolation == Interpolation.paren ? _parens : _braces;
    final next = s.embed(this, frame, exit);
    if (identical(next, string)) {
      final dollars = (string.flags >> _dollarsShift) & 15;
      s.emitLength(
        TokenKind.punctuation,
        interpolation == Interpolation.brace && dollars > 1 ? dollars : 1,
      );
    }
    return next;
  }

  LexStateNode? _continuedComment(TokenScanner s, LexStateNode frame) {
    s.emitRest(
      frame.flags == 1 ? TokenKind.docComment : TokenKind.comment,
    );
    return s.unitAt(s.length - 1) == 0x5C ? frame : frame.parent;
  }

  LexStateNode? _blockComment(TokenScanner s, LexStateNode frame) {
    final doc = frame.flags & 1;
    final kind = doc == 1 ? TokenKind.docComment : TokenKind.comment;
    var depth = frame.flags >> 1;
    var i = s.pos;
    while (i < s.length) {
      if (nestedComments && s.startsWithAt('/*', i)) {
        depth++;
        i += 2;
      } else if (s.startsWithAt('*/', i)) {
        depth--;
        i += 2;
        if (depth == 0) {
          s.emit(kind, i);
          return frame.parent;
        }
      } else {
        i++;
      }
    }
    s.emit(kind, i);
    // nested as far as a state may be, and no further: past it a comment
    // keeps the depth it has, so that its states stay as few
    return frame.withFlags(
      (depth > StateTable.maxDepth ? StateTable.maxDepth : depth) << 1 | doc,
    );
  }

  LexStateNode? _rawBody(TokenScanner s, LexStateNode frame) {
    final close = s.indexOf(frame.text);
    s.emit(
      TokenKind.string,
      close < 0 ? s.length : close + frame.text.length,
    );
    return close < 0 ? frame : frame.parent;
  }

  /// Lexes code up to where a comment or string opens, or an interpolation
  /// ends, and returns the frame lexing goes on in.
  LexStateNode? _code(TokenScanner s) {
    var typeNext = false;
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      final afterIntroducer = typeNext;
      if (!TokenScanner.isBlank(c)) {
        typeNext = false;
      }
      if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
      } else if (c == _slash && next == _slash) {
        final doc = s.peek(2) == _slash && s.peek(3) != _slash;
        final kind = doc ? TokenKind.docComment : TokenKind.comment;
        s.emitRest(kind);
        if (lineContinuation && s.unitAt(s.length - 1) == 0x5C) {
          return s.states.node(_lineComment, flags: doc ? 1 : 0);
        }
      } else if (c == _slash && next == _star) {
        final doc = s.peek(2) == _star && s.peek(3) != _slash;
        s.emitLength(doc ? TokenKind.docComment : TokenKind.comment, 2);
        return s.states.node(_comment, flags: 2 | (doc ? 1 : 0));
      } else if (c == _doubleQuote) {
        return _openString(s, s.pos);
      } else if (c == _quote) {
        if (singleQuoteIsString) {
          return _openString(s, s.pos);
        } else if (charLiterals) {
          _char(s);
        } else {
          s.emitLength(TokenKind.plain, 1);
        }
      } else if (TokenScanner.isDigit(c) ||
          c == _dot && TokenScanner.isDigit(next)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (TokenScanner.isIdentifierStart(c)) {
        final raw = _nameOrPrefix(s, afterIntroducer);
        if (raw is LexStateNode) {
          return raw;
        }
        typeNext = raw == true;
      } else if (c == _at) {
        final string = csharpStrings ? _csharpString(s) : null;
        if (string != null) {
          return string;
        }
        _annotation(s);
      } else if (c == _dollar && csharpStrings) {
        final string = _csharpString(s);
        if (string != null) {
          return string;
        }
        s.emitLength(TokenKind.plain, 1);
      } else if (c == _hash) {
        final string = _hashToken(s);
        if (string != null) {
          return string;
        }
      } else if (c == _openBrace ||
          c == _closeBrace ||
          c == _openParen ||
          c == _closeParen) {
        if (s.balance()) {
          return null;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == _openBracket && next == _openBracket && cppAttributes) {
        // no `]]` from one place on is none from any later: remembered
        // for the line, so that a line of `[[` is not scanned for each
        final memo = _LineMemo.of(s);
        final none = memo?.noCloseFrom;
        final close = none != null && s.pos >= none ? -1 : s.indexOf(']]');
        if (close < 0 && none == null) {
          memo?.noCloseFrom = s.pos;
        }
        s.emit(
          close < 0 ? TokenKind.punctuation : TokenKind.annotation,
          close < 0 ? s.pos + 2 : close + 2,
        );
      } else if (_isOperator(c)) {
        s.emitLength(TokenKind.operator, 1);
      } else if (_isPunctuation(c)) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return null;
  }

  /// The `#` at [s]'s position: a directive at the start of a line, a macro
  /// or a raw string, else punctuation. A frame when a string opens.
  LexStateNode? _hashToken(TokenScanner s) {
    if (hashStrings) {
      final quote = s.endWhile((unit) => unit == _hash);
      if (quote < s.length && s.unitAt(quote) == _doubleQuote) {
        return _openString(s, quote, hashes: quote - s.pos);
      }
    }
    if (preprocessor && _atLineStart(s)) {
      var i = s.endWhile(TokenScanner.isBlank, s.pos + 1);
      i = s.endWhile(TokenScanner.isIdentifierPart, i);
      final word = s.endWhile(TokenScanner.isBlank, s.pos + 1);
      final isInclude =
          includes &&
          (s.isWord(word, i, 'include') ||
              s.isWord(word, i, 'import') ||
              s.isWord(word, i, 'include_next'));
      s.emit(TokenKind.macro, i);
      if (isInclude) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
        if (s.current == _less) {
          final close = s.indexOf('>');
          s.emit(TokenKind.string, close < 0 ? s.length : close + 1);
        }
      }
    } else if (hashMacros && TokenScanner.isIdentifierStart(s.peek(1))) {
      s.emit(
        TokenKind.macro,
        s.endWhile(TokenScanner.isIdentifierPart, s.pos + 1),
      );
    } else if (hashMacros && s.pos == 0 && s.peek(1) == 0x21) {
      s.emitRest(TokenKind.comment);
    } else {
      s.emitLength(TokenKind.punctuation, 1);
    }
    return null;
  }

  /// A `$`/`@` prefix of a C# string at [s]'s position, then the string; null
  /// where none follows (`@name`, a lone `$`).
  LexStateNode? _csharpString(TokenScanner s) {
    var i = s.pos;
    var dollars = 0;
    var verbatim = false;
    while (i < s.length && i - s.pos < 16) {
      final u = s.unitAt(i);
      if (u == _dollar) {
        dollars++;
      } else if (u == _at) {
        verbatim = true;
      } else {
        break;
      }
      i++;
    }
    if (i < s.length && s.unitAt(i) == _doubleQuote) {
      return _openString(s, i, dollars: dollars, verbatim: verbatim);
    }
    return null;
  }

  /// Whether only blanks are before [s]'s position on its line, which the
  /// scanner keeps once for the line.
  bool _atLineStart(TokenScanner s) {
    final memo = _LineMemo.of(s);
    final lead = memo?.lead ?? s.endWhile(TokenScanner.isBlank, 0);
    memo?.lead = lead;
    return s.pos == lead;
  }

  /// Emits the opening of a string whose first quote is at [quoteAt], with
  /// whatever prefix is before it, and returns its frame.
  LexStateNode _openString(
    TokenScanner s,
    int quoteAt, {
    int dollars = 0,
    bool verbatim = false,
    int hashes = 0,
  }) {
    final quote = s.unitAt(quoteAt);
    final triple =
        tripleQuotes &&
        !verbatim &&
        quoteAt + 2 < s.length &&
        s.unitAt(quoteAt + 1) == quote &&
        s.unitAt(quoteAt + 2) == quote;
    final interpolates = switch (interpolation) {
      Interpolation.none => false,
      Interpolation.dollar => quote == _doubleQuote,
      Interpolation.brace => dollars > 0,
      Interpolation.paren => true,
    };
    final flags =
        (quote == _doubleQuote ? _double : 0) |
        (triple ? _triple : 0) |
        (verbatim ? _verbatim | _noEscape : 0) |
        (triple && rawTriples ? _noEscape : 0) |
        (interpolates ? _interpolates : 0) |
        (hashes << _hashesShift) |
        (dollars << _dollarsShift);
    s.emit(TokenKind.string, quoteAt + (triple ? 3 : 1));
    return s.states.node(_string, flags: flags);
  }

  /// Lexes the inside of the string of [frame] up to where it ends or code
  /// interpolated in it opens, and returns the frame lexing goes on in.
  LexStateNode? _stringBody(TokenScanner s, LexStateNode frame) {
    final f = frame.flags;
    final quote = f & _double != 0 ? _doubleQuote : _quote;
    final triple = f & _triple != 0;
    final verbatim = f & _verbatim != 0;
    final escapes = f & _noEscape == 0;
    final hashes = (f >> _hashesShift) & 15;
    final dollars = (f >> _dollarsShift) & 15;
    final interpolates = f & _interpolates != 0;
    final dollar = interpolates && interpolation == Interpolation.dollar;
    final brace = interpolates && interpolation == Interpolation.brace;
    final paren = interpolates && interpolation == Interpolation.paren;
    final doubled = dollars == 1 && !triple;
    while (!s.atEnd) {
      s.emit(
        TokenKind.string,
        s.endWhile(
          (unit) =>
              unit != quote &&
              !(escapes && unit == _backslash) &&
              !(dollar && unit == _dollar) &&
              !(brace && (unit == _openBrace || unit == _closeBrace)),
        ),
      );
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      if (c == quote) {
        if (verbatim) {
          if (s.peek(1) == quote) {
            s.emitLength(TokenKind.escape, 2);
            continue;
          }
          s.emitLength(TokenKind.string, 1);
          return frame.parent;
        }
        final quotes = triple ? 3 : 1;
        if ((!triple || s.peek(1) == quote && s.peek(2) == quote) &&
            _hashesAt(s, quotes, hashes)) {
          s.emitLength(TokenKind.string, quotes + hashes);
          return frame.parent;
        }
        s.emitLength(TokenKind.string, 1);
      } else if (c == _backslash) {
        if (hashes > 0 && !_hashesAt(s, 1, hashes)) {
          s.emitLength(TokenKind.string, 1);
        } else if (paren && s.peek(1 + hashes) == _openParen) {
          s.emitLength(TokenKind.punctuation, 2 + hashes);
          return s.states.node(_interpolation, parent: frame);
        } else {
          s.emit(TokenKind.escape, _escapeEnd(s, s.pos + 1 + hashes));
        }
      } else if (c == _dollar) {
        final next = s.peek(1);
        if (next == _openBrace) {
          s.emitLength(TokenKind.punctuation, 2);
          return s.states.node(_interpolation, parent: frame);
        }
        if (_isAsciiNameStart(next)) {
          var end = s.endWhile(_isAsciiNamePart, s.pos + 1);
          while (dottedTemplates &&
              end + 1 < s.length &&
              s.unitAt(end) == _dot &&
              _isAsciiNameStart(s.unitAt(end + 1))) {
            end = s.endWhile(_isAsciiNamePart, end + 1);
          }
          s.emit(TokenKind.variable, end);
        } else {
          s.emitLength(TokenKind.string, 1);
        }
      } else if (c == _openBrace) {
        if (doubled && s.peek(1) == _openBrace) {
          s.emitLength(TokenKind.escape, 2);
        } else {
          final run = s.endWhile((unit) => unit == _openBrace) - s.pos;
          if (run < dollars) {
            s.emitLength(TokenKind.string, run);
          } else {
            if (run > dollars) {
              s.emitLength(TokenKind.string, run - dollars);
            }
            s.emitLength(TokenKind.punctuation, dollars);
            return s.states.node(_interpolation, parent: frame);
          }
        }
      } else {
        // a `}` in a string that interpolates with braces
        if (doubled && s.peek(1) == _closeBrace) {
          s.emitLength(TokenKind.escape, 2);
        } else {
          s.emitLength(TokenKind.string, 1);
        }
      }
    }
    return frame;
  }

  /// Whether [count] `#` are at [s]'s position + [offset].
  static bool _hashesAt(TokenScanner s, int offset, int count) {
    for (var i = 0; i < count; i++) {
      if (s.peek(offset + i) != _hash) {
        return false;
      }
    }
    return true;
  }

  /// Emits the character literal at [s]'s position, or the quote alone.
  void _char(TokenScanner s) {
    s.emitLength(TokenKind.string, 1);
    if (s.current == _backslash) {
      s.emit(TokenKind.escape, _escapeEnd(s, s.pos + 1));
    } else if (!s.atEnd && s.current != _quote) {
      s.emit(TokenKind.string, s.characterEnd(s.pos));
    }
    if (s.current == _quote) {
      s.emitLength(TokenKind.string, 1);
    }
  }

  void _annotation(TokenScanner s) {
    if (!annotations || !TokenScanner.isIdentifierStart(s.peek(1))) {
      s.emitLength(TokenKind.plain, 1);
      return;
    }
    final from = s.pos + 1;
    var end = s.endWhile(TokenScanner.isIdentifierPart, from);
    if (s.isWord(from, end, 'interface')) {
      s.emit(TokenKind.keyword, end);
      return;
    }
    while (end + 1 < s.length &&
        s.unitAt(end) == _dot &&
        TokenScanner.isIdentifierStart(s.unitAt(end + 1))) {
      end = s.endWhile(TokenScanner.isIdentifierPart, end + 1);
    }
    s.emit(TokenKind.annotation, end);
  }

  /// Emits the name at [s]'s position, or the prefix of a string with the
  /// string's opening (a [LexStateNode], for C++'s raw one). True when the
  /// name introduces a type name, else false.
  Object _nameOrPrefix(TokenScanner s, bool declaresType) {
    final start = s.pos;
    final end = s.endWhile(TokenScanner.isIdentifierPart);
    final after = end < s.length ? s.unitAt(end) : -1;
    if (after == _doubleQuote || after == _quote) {
      if (cppRawStrings &&
          after == _doubleQuote &&
          s.hasWord(_rawPrefixes, start, end)) {
        final raw = _openRaw(s, end);
        if (raw != null) {
          return raw;
        }
      }
      if (s.hasWord(stringPrefixes, start, end)) {
        s.emit(TokenKind.string, end);
        return false;
      }
    }
    final member = s.peek(-1) == _dot && s.peek(-2) != _dot;
    final call =
        after == _openParen || after == _less && _hasGenericCall(s, end);
    final scope =
        scopes && after == _colon && s.peek(end - start + 1) == _colon;
    final TokenKind kind;
    if (member) {
      kind = call
          ? TokenKind.function
          : _capitalCase(s, start, end)
          ? TokenKind.type
          : TokenKind.plain;
    } else if (s.hasWord(keywords, start, end)) {
      kind = TokenKind.keyword;
    } else if (s.hasWord(constants, start, end)) {
      kind = TokenKind.constant;
    } else if (declaresType) {
      kind = TokenKind.type;
    } else if (s.hasWord(types, start, end)) {
      kind = TokenKind.type;
    } else if (!call && s.hasWord(softKeywords, start, end)) {
      kind = TokenKind.keyword;
    } else if (call) {
      kind = TokenKind.function;
    } else if (scope) {
      kind = TokenKind.namespace;
    } else if (_capitalCase(s, start, end)) {
      kind = TokenKind.type;
    } else {
      kind = TokenKind.plain;
    }
    s.emit(kind, end);
    return !member && s.hasWord(introducers, start, end);
  }

  /// Emits the C++ raw string prefix and `"delimiter(` of the string whose
  /// quote is at [quote], and returns its frame; null where the delimiter
  /// is none.
  LexStateNode? _openRaw(TokenScanner s, int quote) {
    var i = quote + 1;
    while (i < s.length && i - quote <= 17) {
      final u = s.unitAt(i);
      if (u == _openParen) {
        final delimiter = s.substring(quote + 1, i);
        s.emit(TokenKind.string, i + 1);
        return s.states.node(_rawString, text: ')$delimiter"');
      }
      if (u == 0x20 ||
          u == _closeParen ||
          u == _backslash ||
          u == _doubleQuote) {
        return null;
      }
      i++;
    }
    return null;
  }
}

/// What the lexer learns of a line once, kept in [TokenScanner.scratch]:
/// the end of its leading blanks, and where on it no `]]` follows.
final class _LineMemo {
  int? lead;
  int? noCloseFrom;

  /// The memo of [s]'s line, made where there is none; null where the
  /// scratch is another lexer's (a host's), which then is not remembered.
  static _LineMemo? of(TokenScanner s) => switch (s.scratch) {
    final _LineMemo memo => memo,
    null => s.scratch = _LineMemo(),
    _ => null,
  };
}

/// The end of the escape at [s]'s position, which starts at [from] after its
/// backslash: `\xHH`, `\uHHHH`, `\u{H...}`, `\UHHHHHHHH`, octal digits, or the
/// character after the backslash. Always past the backslash.
int _escapeEnd(TokenScanner s, int from) {
  if (from >= s.length) {
    return s.length;
  }
  final unit = s.unitAt(from);
  switch (unit) {
    case 0x78: // x
      return _upTo(s, from + 1, 4);
    case 0x55: // U
      return _upTo(s, from + 1, 8);
    case 0x75: // u
      if (from + 1 < s.length && s.unitAt(from + 1) == _openBrace) {
        final digits = s.endWhile(TokenScanner.isHexDigit, from + 2);
        return digits < s.length && s.unitAt(digits) == _closeBrace
            ? digits + 1
            : from + 1;
      }
      return _upTo(s, from + 1, 4);
    case >= 0x30 && <= 0x37:
      final end = s.endWhile((u) => u >= 0x30 && u <= 0x37, from);
      return end - from > 3 ? from + 3 : end;
  }
  return s.characterEnd(from);
}

int _upTo(TokenScanner s, int from, int count) {
  final end = s.endWhile(TokenScanner.isHexDigit, from);
  return end - from > count ? from + count : end;
}

/// Whether the name `[from, to)` is in CapitalCase: starts with a capital and
/// has a lower case letter, so a constant such as `MAX` is not a type.
bool _capitalCase(TokenScanner s, int from, int to) {
  if (!s.startsWithCapitalAt(from, to)) {
    return false;
  }
  for (var i = from; i < to; i++) {
    final u = s.unitAt(i);
    if (u >= 0x61 && u <= 0x7A) {
      return true;
    }
  }
  return false;
}

/// Whether the `<` at [open] starts type arguments a call follows:
/// `f<int>(x)`. Looks a bounded way ahead, so a line of unclosed `<` is
/// scanned once for each name, not for all the rest.
bool _hasGenericCall(TokenScanner s, int open) {
  var depth = 0;
  final limit = open + _lookahead < s.length ? open + _lookahead : s.length;
  for (var i = open; i < limit; i++) {
    final u = s.unitAt(i);
    if (u == _less) {
      depth++;
    } else if (u == 0x3E) {
      if (--depth == 0) {
        var j = i + 1;
        while (j < s.length && TokenScanner.isBlank(s.unitAt(j))) {
          j++;
        }
        return j < s.length && s.unitAt(j) == _openParen;
      }
    } else if (u == 0x3B || u == 0x7B || u == 0x7D || u == 0x22 || u == 0x27) {
      return false;
    }
  }
  return false;
}

bool _isAsciiNameStart(int unit) =>
    (unit | 0x20) >= 0x61 && (unit | 0x20) <= 0x7A || unit == 0x5F;

bool _isAsciiNamePart(int unit) =>
    _isAsciiNameStart(unit) || TokenScanner.isDigit(unit);

bool _isOperator(int unit) => switch (unit) {
  0x21 || 0x25 || 0x26 || 0x2A || 0x2B || 0x2D || 0x2F => true, // ! % & * + - /
  0x3C || 0x3D || 0x3E || 0x3F || 0x5E || 0x7C || 0x7E => true, // < = > ? ^ | ~
  _ => false,
};

bool _isPunctuation(int unit) => switch (unit) {
  0x2C || 0x2E || 0x3A || 0x3B || 0x5B || 0x5D => true, // , . : ; [ ]
  _ => false,
};

const _slash = 0x2F;
const _star = 0x2A;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _backslash = 0x5C;
const _dollar = 0x24;
const _dot = 0x2E;
const _at = 0x40;
const _hash = 0x23;
const _colon = 0x3A;
const _less = 0x3C;
const _openParen = 0x28;
const _closeParen = 0x29;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
const _openBracket = 0x5B;

/// How far a name looks ahead for the close of its type arguments.
const _lookahead = 128;
