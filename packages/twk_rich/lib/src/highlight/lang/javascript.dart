/// JavaScript and TypeScript.
library;

import 'dart:typed_data';

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import '../word_set.dart';

/// JavaScript: keywords, capitalized types, calls, decorators, numbers,
/// `true`, `false`, `null`, `undefined`, `NaN` and `Infinity`, comments,
/// strings with escapes, regular expressions told from division, and
/// template literals with code interpolated in them (`${code}`), which
/// holds templates of its own. Comments in blocks, templates and the code
/// in them go on across lines, and so does a string whose line ends in a
/// backslash.
///
/// JSX is lexed where a value goes: a tag's name, its attributes (names,
/// strings and `{expressions}`), the text between tags, and the
/// `{expressions}` in it, which are JavaScript again, hold more JSX and
/// end at their matching `}`. An element goes on across lines, as far as
/// its closing tag. In TypeScript a `<` before a built-in type (`<string>x`)
/// or a lone capital (`<T>(x) => x`) is no tag.
///
/// A `/` starts a regular expression where a value goes, at the start of
/// its line or after an operator, a keyword or punctuation other than a
/// closing bracket, when a `/` closes it on the line; elsewhere it
/// divides.
const javascriptLanguage = Language(
  name: 'javascript',
  aliases: ['js', 'jsx', 'mjs', 'cjs'],
  extensions: ['js', 'jsx', 'mjs', 'cjs'],
  interpreters: ['node', 'nodejs', 'deno', 'bun'],
  lexer: _ScriptLexer(typescript: false),
);

/// TypeScript: JavaScript ([javascriptLanguage]) and the keywords and
/// built-in types TypeScript adds.
const typescriptLanguage = Language(
  name: 'typescript',
  aliases: ['ts', 'tsx', 'mts', 'cts'],
  extensions: ['ts', 'tsx', 'mts', 'cts', 'd.ts'],
  interpreters: ['ts-node', 'tsx'],
  lexer: _ScriptLexer(typescript: true),
);

// The modes of the frames of the state: a block comment; a string its line
// ended in after a backslash, its quote the frame's flags; a template; or
// code interpolated in a template: a guest, this language, that a `}` ends
// (`TokenScanner.embed`), with as many braces open in it as its flags.
const _comment = 0;
const _string = 1;
const _template = 2;
const _interpolation = 3;
// JSX: inside a tag (flags: `_closing`, `_named`), the text of an element
// between its tags, an `{expression}` in either (a guest, like an
// interpolation), and an attribute's string (flags: its quote)
const _jsxTag = 4;
const _jsxChildren = 5;
const _jsxExpression = 6;
const _jsxString = 7;

const _closing = 1;
const _named = 2;

final _reserved = WordSet.split(
  'break case catch class const continue debugger default delete do else '
  'enum export extends finally for function if import in instanceof new '
  'return super switch this throw try typeof var void while with',
);

/// Keywords that are also names: a keyword unless a call or a member.
final _contextual = WordSet.split(
  'as async await from get let of set static yield',
);

/// What TypeScript adds to [_contextual].
final _typescriptContextual = WordSet.split(
  'abstract accessor asserts declare implements infer interface is keyof '
  'module namespace out override private protected public readonly '
  'satisfies type unique',
);

/// The built-in types of TypeScript, `void` among them.
final _typescriptTypes = WordSet.split(
  'any bigint boolean never number object string symbol unknown void',
);

final _constants = WordSet.split('true false null undefined NaN Infinity');

final class _ScriptLexer extends Lexer {
  const _ScriptLexer({required this.typescript});

  final bool typescript;

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    // the code of an interpolation is lexed by this lexer again, on the
    // same line: it goes on with what the line has learned
    final outer = s.scratch;
    final line = outer is _Line && outer.lexer == this ? outer : _Line(s, this);
    s.scratch = line;
    final end = _lex(s, line, s.states[state]);
    s.scratch = outer;
    return s.states.idOf(end);
  }

  LexStateNode? _lex(TokenScanner s, _Line line, LexStateNode? start) {
    var frame = start;
    if (frame == null && s.pos == 0 && s.startsWith('#!')) {
      s.emitRest(TokenKind.comment);
      return null;
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => line.blockComment(frame!),
        _string => line.string(frame!),
        _template => line.template(frame!),
        _interpolation => line.interpolation(frame!),
        _jsxTag => line.jsxTag(frame!),
        _jsxChildren => line.jsxChildren(frame!),
        _jsxExpression => line.jsxExpression(frame!),
        _jsxString => line.jsxString(frame!),
        _ => line.code(),
      };
    }
    // a string in quotes ends with its line, unless a backslash ends it
    if (frame?.mode == _string && !_continues(s)) {
      return frame!.parent;
    }
    return frame;
  }
}

const _braces = BalancedEmbedExit(openChar: _openBrace, closeChar: _closeBrace);

/// Whether `[from, to)` of the line has a `.`.
bool _hasDot(TokenScanner s, int from, int to) {
  for (var i = from; i < to; i++) {
    if (s.unitAt(i) == 0x2E) {
      return true;
    }
  }
  return false;
}

/// Whether the line ends in a backslash that escapes its line break.
bool _continues(TokenScanner s) {
  var i = s.length;
  while (i > 0 && s.unitAt(i - 1) == _backslash) {
    i--;
  }
  return (s.length - i).isOdd;
}

/// A line being lexed and what lexing it has found so far.
final class _Line {
  _Line(this.s, this.lexer);

  final TokenScanner s;
  final _ScriptLexer lexer;
  bool get typescript => lexer.typescript;

  /// Whether a `/` here starts a regular expression.
  var regex = true;

  /// Where a regular expression body starting at each index of the line
  /// ends, once a scan found none closed.
  Int32List? _regexEnds;

  /// Lexes the code interpolated in the template whose `${` opened [frame],
  /// up to its closing `}`, and returns the frame lexing goes on in.
  LexStateNode? interpolation(LexStateNode frame) {
    final next = s.embed(lexer, frame, _braces);
    if (identical(next, frame.parent)) {
      s.emitLength(TokenKind.punctuation, 1);
      regex = false;
    }
    return next;
  }

  /// Lexes code, at the top or interpolated in a template, up to where a
  /// comment, a string or a template opens, or the interpolation closes at
  /// a `}`, and returns the frame lexing goes on in.
  LexStateNode? code() {
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
        continue;
      }
      var value = false;
      var regexEnd = -1;
      if (c == _slash && next == _slash) {
        s.emitRest(TokenKind.comment);
        return null;
      } else if (c == _slash && next == _star) {
        s.emitLength(TokenKind.comment, 2);
        return s.states.node(_comment);
      } else if (c == _slash && regex && (regexEnd = _regexEnd()) > 0) {
        s.emit(TokenKind.string, regexEnd);
        value = true;
      } else if (c == _quote || c == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        regex = false;
        return s.states.node(_string, flags: c);
      } else if (c == _backtick) {
        s.emitLength(TokenKind.string, 1);
        return s.states.node(_template);
      } else if (TokenScanner.isDigit(c) ||
          c == _dot && TokenScanner.isDigit(next)) {
        s.emit(TokenKind.number, s.numberEnd());
        value = true;
      } else if (_isNameStart(c)) {
        value = _name();
      } else if (c == _hash && _isNameStart(next)) {
        s.emit(TokenKind.plain, s.endWhile(_isNamePart, s.pos + 1));
        value = true;
      } else if (c == _at && _isNameStart(next)) {
        s.emit(TokenKind.annotation, _dottedNameEnd(s.pos + 1));
      } else if (c == _openBrace || c == _closeBrace) {
        if (s.balance()) {
          return null;
        }
        s.emitLength(TokenKind.punctuation, 1);
        value = c == _closeBrace;
      } else if ((c == _plus || c == _minus) && next == c) {
        // after a value, `++` and `--` end it
        s.emitLength(TokenKind.operator, 2);
        value = !regex;
      } else if (c == _less && regex && _startsTag()) {
        s.emitLength(TokenKind.punctuation, 1);
        return s.states.node(_jsxTag);
      } else if (_isOperator(c)) {
        s.emitLength(TokenKind.operator, 1);
      } else if (_isPunctuation(c)) {
        s.emitLength(TokenKind.punctuation, 1);
        value = c == _closeParen || c == _closeBracket;
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
      regex = !value;
    }
    return null;
  }

  /// Whether the `<` at [s]'s position, where a value goes, opens a JSX
  /// tag: a fragment `<>`, or a name followed by a blank, `>`, `/` or the
  /// end of the line.
  bool _startsTag() {
    final next = s.peek(1);
    if (next == _greater) {
      return true;
    }
    if (!_isNameStart(next)) {
      return false;
    }
    final from = s.pos + 1;
    final end = s.endWhile(_isTagNamePart, from);
    final after = end < s.length ? s.unitAt(end) : -1;
    if (after != -1 &&
        after != _greater &&
        after != _slash &&
        !TokenScanner.isBlank(after)) {
      return false;
    }
    if (typescript &&
        (s.hasWord(_typescriptTypes, from, end) ||
            end - from == 1 &&
                s.unitAt(from) >= 0x41 &&
                s.unitAt(from) <= 0x5A &&
                (after == _greater || after == _comma))) {
      return false;
    }
    return true;
  }

  /// Where an element ends: its frames are popped to [frame], the code it
  /// stood in.
  LexStateNode? _endElement(LexStateNode? frame) {
    if (frame == null) {
      regex = false;
    }
    return frame;
  }

  /// Lexes inside the tag of [frame], up to the `>` that ends it.
  LexStateNode? jsxTag(LexStateNode frame) {
    var current = frame;
    final closing = frame.flags & _closing != 0;
    while (!s.atEnd) {
      final c = s.current;
      if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
      } else if (c == _slash && s.peek(1) == _greater) {
        s.emitLength(TokenKind.punctuation, 2);
        return _endElement(frame.parent);
      } else if (c == _greater) {
        s.emitLength(TokenKind.punctuation, 1);
        if (closing) {
          // the closing tag and the children it closes
          return _endElement(frame.parent?.parent);
        }
        return s.states.node(_jsxChildren, parent: frame.parent);
      } else if (c == _openBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        return s.states.node(_jsxExpression, parent: current);
      } else if (c == _quote || c == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return s.states.node(_jsxString, flags: c, parent: current);
      } else if (_isNameStart(c)) {
        final end = s.endWhile(_isTagNamePart);
        if (current.flags & _named == 0) {
          final lower = c >= 0x61 && c <= 0x7A;
          final dotted = _hasDot(s, s.pos, end);
          s.emit(lower && !dotted ? TokenKind.tag : TokenKind.type, end);
          current = current.withFlags(current.flags | _named);
        } else {
          s.emit(TokenKind.attribute, end);
        }
      } else if (c == 0x3D) {
        s.emitLength(TokenKind.operator, 1);
      } else {
        s.emitLength(TokenKind.punctuation, 1);
      }
    }
    return current;
  }

  /// Lexes the text of the element of [frame] up to a tag or an
  /// `{expression}` in it.
  LexStateNode? jsxChildren(LexStateNode frame) {
    while (!s.atEnd) {
      s.emit(
        TokenKind.plain,
        s.endWhile((u) => u != _less && u != _openBrace),
      );
      if (s.atEnd) {
        break;
      }
      final next = s.peek(1);
      if (s.current == _openBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        return s.states.node(_jsxExpression, parent: frame);
      }
      if (next == _slash) {
        s.emitLength(TokenKind.punctuation, 2);
        return s.states.node(_jsxTag, flags: _closing, parent: frame);
      }
      if (next == _greater || _isNameStart(next)) {
        s.emitLength(TokenKind.punctuation, 1);
        return s.states.node(_jsxTag, parent: frame);
      }
      s.emitLength(TokenKind.plain, 1);
    }
    return frame;
  }

  /// Lexes the `{expression}` of [frame]: JavaScript, up to its closing
  /// brace.
  LexStateNode? jsxExpression(LexStateNode frame) {
    final next = s.embed(lexer, frame, _braces);
    if (identical(next, frame.parent)) {
      s.emitLength(TokenKind.punctuation, 1);
    }
    return next;
  }

  /// Lexes the string of an attribute up to its closing quote, which may
  /// be lines on.
  LexStateNode? jsxString(LexStateNode frame) {
    final quote = frame.flags;
    final close = s.indexOf(String.fromCharCode(quote));
    s.emit(TokenKind.string, close < 0 ? s.length : close + 1);
    return close < 0 ? frame : frame.parent;
  }

  /// Emits a name as what it is: a keyword, constant, type, call or other;
  /// whether a value ends with it.
  bool _name() {
    final start = s.pos;
    final end = s.endWhile(_isNamePart);
    final member = s.peek(-1) == _dot && s.peek(-2) != _dot;
    final call =
        end < s.length &&
        (s.unitAt(end) == _openParen ||
            s.unitAt(end) == 0x3C && _hasGenericCall(s, end));
    final kind = switch (end - start) {
      _ when member => call ? TokenKind.function : _typeOrPlain(s, start, end),
      _ when typescript && s.hasWord(_typescriptTypes, start, end) =>
        TokenKind.type,
      _ when s.hasWord(_reserved, start, end) => TokenKind.keyword,
      _ when s.hasWord(_constants, start, end) => TokenKind.constant,
      _ when !call && s.hasWord(_contextual, start, end) => TokenKind.keyword,
      _
          when !call &&
              typescript &&
              s.hasWord(_typescriptContextual, start, end) =>
        TokenKind.keyword,
      _ when call && !s.startsWithCapitalAt(start, end) => TokenKind.function,
      _ => _typeOrPlain(s, start, end),
    };
    s.emit(kind, end);
    return kind != TokenKind.keyword ||
        s.isWord(start, end, 'this') ||
        s.isWord(start, end, 'super');
  }

  /// The end of the regular expression at [s]'s position, its flags
  /// included; -1 when no `/` closes it on the line.
  ///
  /// A scan that finds no closing `/` builds, once, the table of where a
  /// scan from any position ends, so that a line of `/[` costs one pass,
  /// not one to its end at each `/`.
  int _regexEnd() {
    final ends = _regexEnds;
    if (ends == null) {
      final close = _scanRegex(s, s.pos + 1);
      if (close >= 0) {
        return s.endWhile(TokenScanner.isIdentifierPart, close + 1);
      }
      _regexEnds = _regexTable(s);
      return -1;
    }
    final close = ends[s.pos + 1];
    return close < 0
        ? -1
        : s.endWhile(TokenScanner.isIdentifierPart, close + 1);
  }

  /// Where the `/` closing a regular expression whose body starts at
  /// [from] is; -1 when none does on the line.
  static int _scanRegex(TokenScanner s, int from) {
    var inClass = false;
    for (var i = from; i < s.length; i++) {
      switch (s.unitAt(i)) {
        case _backslash:
          i++;
        case _openBracket:
          inClass = true;
        case _closeBracket:
          inClass = false;
        case _slash when !inClass:
          return i;
      }
    }
    return -1;
  }

  /// For each index `i` of the line, `_scanRegex(s, i)` (-1 for none),
  /// filled from the end: a scan from `i` goes on as one from the next
  /// index, in the class or out of it.
  static Int32List _regexTable(TokenScanner s) {
    final n = s.length;
    // the scan starting outside a class, and inside one, at each index;
    // beyond the end there is nothing to close
    final out = Int32List(n + 2)..fillRange(0, n + 2, -1);
    final inside = Int32List(n + 2)..fillRange(0, n + 2, -1);
    for (var i = n - 1; i >= 0; i--) {
      switch (s.unitAt(i)) {
        case _backslash:
          out[i] = out[i + 2];
          inside[i] = inside[i + 2];
        case _openBracket:
          out[i] = inside[i + 1];
          inside[i] = inside[i + 1];
        case _closeBracket:
          out[i] = out[i + 1];
          inside[i] = out[i + 1];
        case _slash:
          out[i] = i;
          inside[i] = inside[i + 1];
        default:
          out[i] = out[i + 1];
          inside[i] = inside[i + 1];
      }
    }
    return out;
  }

  /// Lexes the string of [frame] up to its closing quote or the end of the
  /// line, and returns the frame lexing goes on in.
  LexStateNode? string(LexStateNode frame) {
    final quote = frame.flags;
    while (!s.atEnd) {
      s.emit(
        TokenKind.string,
        s.endWhile((unit) => unit != quote && unit != _backslash),
      );
      if (s.current == quote) {
        s.emitLength(TokenKind.string, 1);
        regex = false;
        return frame.parent;
      }
      if (!s.atEnd) {
        s.emit(TokenKind.escape, _escapeEnd(s));
      }
    }
    return frame;
  }

  /// Lexes the template of [frame] up to where it ends or an interpolation
  /// opens, and returns the frame lexing goes on in.
  LexStateNode? template(LexStateNode frame) {
    while (!s.atEnd) {
      s.emit(
        TokenKind.string,
        s.endWhile(
          (unit) => unit != _backtick && unit != _backslash && unit != _dollar,
        ),
      );
      final c = s.current;
      if (c == _backtick) {
        s.emitLength(TokenKind.string, 1);
        regex = false;
        return frame.parent;
      } else if (c == _backslash) {
        s.emit(TokenKind.escape, _escapeEnd(s));
      } else if (c == _dollar && s.peek(1) == _openBrace) {
        s.emitLength(TokenKind.punctuation, 2);
        regex = true;
        return s.states.node(_interpolation, parent: frame);
      } else if (c == _dollar) {
        s.emitLength(TokenKind.string, 1);
      }
    }
    return frame;
  }

  /// Lexes the block comment of [frame] up to its end or the end of the
  /// line, and returns the frame lexing goes on in.
  LexStateNode? blockComment(LexStateNode frame) {
    final close = s.indexOf('*/');
    s.emit(TokenKind.comment, close < 0 ? s.length : close + 2);
    return close < 0 ? frame : frame.parent;
  }

  /// The end of a name and the names after it, a dot before each, from
  /// [from]: `a.b.c`.
  int _dottedNameEnd(int from) {
    var end = s.endWhile(_isNamePart, from);
    while (end + 1 < s.length &&
        s.unitAt(end) == _dot &&
        _isNameStart(s.unitAt(end + 1))) {
      end = s.endWhile(_isNamePart, end + 1);
    }
    return end;
  }
}

/// The end of the escape sequence at [s]'s position: `\xHH`, `\uHHHH`,
/// `\u{H…}`, or a backslash and the character after it.
int _escapeEnd(TokenScanner s) {
  final start = s.pos + 1;
  switch (s.peek(1)) {
    case -1:
      return start;
    case _x:
      return _hexEnd(s, start + 1, 2);
    case _u when s.peek(2) == _openBrace:
      final digits = s.endWhile(TokenScanner.isHexDigit, start + 2);
      final count = digits - (start + 2);
      if (count >= 1 &&
          count <= 6 &&
          digits < s.length &&
          s.unitAt(digits) == _closeBrace) {
        var value = 0;
        for (var i = start + 2; i < digits; i++) {
          final u = s.unitAt(i);
          value = value * 16 + (u <= 0x39 ? u - 0x30 : (u | 0x20) - 0x61 + 10);
        }
        if (value <= 0x10FFFF) {
          return digits + 1;
        }
      }
      return start + 1;
    case _u:
      final digits = s.endWhile(TokenScanner.isHexDigit, start + 1);
      return digits - (start + 1) >= 4 ? start + 5 : start + 1;
  }
  return s.characterEnd(start);
}

bool _hasGenericCall(TokenScanner s, int open) {
  var depth = 0;
  final limit = open + _lookahead < s.length ? open + _lookahead : s.length;
  for (var i = open; i < limit; i++) {
    final u = s.unitAt(i);
    if (u == 0x3C) {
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

/// The end of up to [count] hexadecimal digits from [from].
int _hexEnd(TokenScanner s, int from, int count) {
  final end = s.endWhile(TokenScanner.isHexDigit, from);
  return end - from > count ? from + count : end;
}

TokenKind _typeOrPlain(TokenScanner s, int start, int end) =>
    s.startsWithCapitalAt(start, end) ? TokenKind.type : TokenKind.plain;

bool _isNameStart(int unit) =>
    TokenScanner.isIdentifierStart(unit) || unit == _dollar;

bool _isNamePart(int unit) =>
    TokenScanner.isIdentifierPart(unit) || unit == _dollar;

/// Whether [unit] goes in the name of a tag or an attribute, which may have
/// dots, colons and dashes.
bool _isTagNamePart(int unit) =>
    _isNamePart(unit) || unit == _dot || unit == _minus || unit == 0x3A;

bool _isOperator(int unit) => switch (unit) {
  0x21 || 0x25 || 0x26 || 0x2A || 0x2B || 0x2D || 0x2F => true, // ! % & * + - /
  0x3C || 0x3D || 0x3E || 0x3F || 0x5E || 0x7C || 0x7E => true, // < = > ? ^ | ~
  _ => false,
};

bool _isPunctuation(int unit) => switch (unit) {
  0x28 || 0x29 || 0x2C || 0x2E || 0x3A || 0x3B || 0x5B || 0x5D => true,
  _ => false,
};

const _slash = 0x2F;
const _plus = 0x2B;
const _minus = 0x2D;
const _star = 0x2A;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _backtick = 0x60;
const _backslash = 0x5C;
const _dollar = 0x24;
const _dot = 0x2E;
const _at = 0x40;
const _hash = 0x23;
const _less = 0x3C;
const _greater = 0x3E;
const _comma = 0x2C;
const _openParen = 0x28;
const _closeParen = 0x29;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
const _u = 0x75;
const _x = 0x78;

/// How far a name looks ahead for the close of its type arguments: a call
/// with generics is told from a comparison within this, so a line of
/// unclosed `<` is scanned once a name, not once a name and all the rest.
const _lookahead = 128;
