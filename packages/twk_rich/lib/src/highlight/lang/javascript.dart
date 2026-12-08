/// JavaScript and TypeScript.
library;

import 'dart:typed_data';

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';

/// JavaScript: keywords, capitalized types, calls, decorators, numbers,
/// `true`, `false`, `null`, `undefined`, `NaN` and `Infinity`, comments,
/// strings with escapes, regular expressions told from division, and
/// template literals with code interpolated in them (`${code}`), which
/// holds templates of its own. Comments in blocks, templates and the code
/// in them go on across lines, and so does a string whose line ends in a
/// backslash. JSX is not told apart: its tags lex as code.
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
// ended in after a backslash, its quote the frame's depth; a template; or
// code interpolated in a template, with as many braces open in it as its
// depth.
const _comment = 0;
const _string = 1;
const _template = 2;
const _interpolation = 3;

final Set<String> _reserved = _words(
  'break case catch class const continue debugger default delete do else '
  'enum export extends finally for function if import in instanceof new '
  'return super switch this throw try typeof var void while with',
);

/// Keywords that are also names: a keyword unless a call or a member.
final Set<String> _contextual = _words(
  'as async await from get let of set static yield',
);

/// What TypeScript adds to [_contextual].
final Set<String> _typescriptContextual = _words(
  'abstract accessor asserts declare implements infer interface is keyof '
  'module namespace out override private protected public readonly '
  'satisfies type unique',
);

/// The built-in types of TypeScript, `void` among them.
final Set<String> _typescriptTypes = _words(
  'any bigint boolean never number object string symbol unknown void',
);

const _constants = {'true', 'false', 'null', 'undefined', 'NaN', 'Infinity'};

/// The words of [text], apart by blanks.
Set<String> _words(String text) => text.split(' ').toSet();

final class _ScriptLexer extends Lexer {
  const _ScriptLexer({required this.typescript});

  final bool typescript;

  @override
  StateId lexLine(TokenScanner s, StateId state) =>
      s.states.idOf(_lex(s, s.states[state]));

  LexStateNode? _lex(TokenScanner s, LexStateNode? start) {
    var frame = start;
    if (frame == null && s.startsWith('#!')) {
      s.emitRest(TokenKind.comment);
      return null;
    }
    final line = _Line(s, typescript);
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => line.blockComment(frame!),
        _string => line.string(frame!),
        _template => line.template(frame!),
        _ => line.code(frame),
      };
    }
    // a string in quotes ends with its line, unless a backslash ends it
    if (frame?.mode == _string && !_continues(s.line)) {
      return frame!.parent;
    }
    return frame;
  }
}

/// Whether [line] ends in a backslash that escapes its line break.
bool _continues(String line) {
  var i = line.length;
  while (i > 0 && line.codeUnitAt(i - 1) == _backslash) {
    i--;
  }
  return (line.length - i).isOdd;
}

/// A line being lexed and what lexing it has found so far.
final class _Line {
  _Line(this.s, this.typescript);

  final TokenScanner s;
  final bool typescript;

  /// Whether a `/` here starts a regular expression.
  var regex = true;

  /// Where a regular expression body starting at each index of the line
  /// ends, once a scan found none closed.
  Int32List? _regexEnds;

  /// Lexes code, at the top or interpolated in a template ([frame]), up to
  /// where a comment, a string or a template opens or the interpolation
  /// closes, and returns the frame lexing goes on in.
  LexStateNode? code(LexStateNode? frame) {
    var interpolation = frame;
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
        return interpolation;
      } else if (c == _slash && next == _star) {
        s.emitLength(TokenKind.comment, 2);
        return s.states.node(_comment, parent: interpolation);
      } else if (c == _slash && regex && (regexEnd = _regexEnd()) > 0) {
        s.emit(TokenKind.string, regexEnd);
        value = true;
      } else if (c == _quote || c == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        regex = false;
        return s.states.node(_string, flags: c, parent: interpolation);
      } else if (c == _backtick) {
        s.emitLength(TokenKind.string, 1);
        return s.states.node(_template, parent: interpolation);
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
      } else if (c == _openBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        interpolation = interpolation?.withFlags(interpolation.flags + 1);
      } else if (c == _closeBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        value = true;
        if (interpolation != null) {
          if (interpolation.flags == 0) {
            regex = false;
            return interpolation.parent;
          }
          interpolation = interpolation.withFlags(interpolation.flags - 1);
        }
      } else if ((c == _plus || c == _minus) && next == c) {
        // after a value, `++` and `--` end it
        s.emitLength(TokenKind.operator, 2);
        value = !regex;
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
    return interpolation;
  }

  /// Emits a name as what it is: a keyword, constant, type, call or other;
  /// whether a value ends with it.
  bool _name() {
    final line = s.line;
    final start = s.pos;
    final end = s.endWhile(_isNamePart);
    final name = line.substring(start, end);
    final member = s.peek(-1) == _dot && s.peek(-2) != _dot;
    final call =
        end < line.length &&
        (line.codeUnitAt(end) == _openParen ||
            line.codeUnitAt(end) == 0x3C && _hasGenericCall(line, end));
    final kind = switch (name) {
      _ when member => call ? TokenKind.function : _typeOrPlain(name),
      _ when typescript && _typescriptTypes.contains(name) => TokenKind.type,
      _ when _reserved.contains(name) => TokenKind.keyword,
      _ when _constants.contains(name) => TokenKind.constant,
      _ when !call && _contextual.contains(name) => TokenKind.keyword,
      _ when !call && typescript && _typescriptContextual.contains(name) =>
        TokenKind.keyword,
      _ when call && !_capitalized(name) => TokenKind.function,
      _ => _typeOrPlain(name),
    };
    s.emit(kind, end);
    return kind != TokenKind.keyword || name == 'this' || name == 'super';
  }

  /// The end of the regular expression at [s]'s position, its flags
  /// included; -1 when no `/` closes it on the line.
  ///
  /// A scan that finds no closing `/` builds, once, the table of where a
  /// scan from any position ends, so that a line of `/[` costs one pass,
  /// not one to its end at each `/`.
  int _regexEnd() {
    final line = s.line;
    final ends = _regexEnds;
    if (ends == null) {
      final close = _scanRegex(line, s.pos + 1);
      if (close >= 0) {
        return s.endWhile(TokenScanner.isIdentifierPart, close + 1);
      }
      _regexEnds = _regexTable(line);
      return -1;
    }
    final close = ends[s.pos + 1];
    return close < 0
        ? -1
        : s.endWhile(TokenScanner.isIdentifierPart, close + 1);
  }

  /// Where the `/` closing a regular expression whose body starts at
  /// [from] is; -1 when none does on the line.
  static int _scanRegex(String line, int from) {
    var inClass = false;
    for (var i = from; i < line.length; i++) {
      switch (line.codeUnitAt(i)) {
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

  /// For each index `i` of [line], `_scanRegex(line, i)` (-1 for none),
  /// filled from the end: a scan from `i` goes on as one from the next
  /// index, in the class or out of it.
  static Int32List _regexTable(String line) {
    final n = line.length;
    // the scan starting outside a class, and inside one, at each index;
    // beyond the end there is nothing to close
    final out = Int32List(n + 2)..fillRange(0, n + 2, -1);
    final inside = Int32List(n + 2)..fillRange(0, n + 2, -1);
    for (var i = n - 1; i >= 0; i--) {
      switch (line.codeUnitAt(i)) {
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
    s.emit(TokenKind.comment, close < 0 ? s.line.length : close + 2);
    return close < 0 ? frame : frame.parent;
  }

  /// The end of a name and the names after it, a dot before each, from
  /// [from]: `a.b.c`.
  int _dottedNameEnd(int from) {
    final line = s.line;
    var end = s.endWhile(_isNamePart, from);
    while (end + 1 < line.length &&
        line.codeUnitAt(end) == _dot &&
        _isNameStart(line.codeUnitAt(end + 1))) {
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
      final line = s.line;
      final digits = s.endWhile(TokenScanner.isHexDigit, start + 2);
      final count = digits - (start + 2);
      if (count >= 1 &&
          count <= 6 &&
          digits < line.length &&
          line.codeUnitAt(digits) == _closeBrace) {
        final value = int.parse(line.substring(start + 2, digits), radix: 16);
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

bool _hasGenericCall(String line, int open) {
  var depth = 0;
  final limit = open + _lookahead < line.length
      ? open + _lookahead
      : line.length;
  for (var i = open; i < limit; i++) {
    final u = line.codeUnitAt(i);
    if (u == 0x3C) {
      depth++;
    } else if (u == 0x3E) {
      if (--depth == 0) {
        var j = i + 1;
        while (j < line.length && TokenScanner.isBlank(line.codeUnitAt(j))) {
          j++;
        }
        return j < line.length && line.codeUnitAt(j) == _openParen;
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

TokenKind _typeOrPlain(String name) =>
    _capitalized(name) ? TokenKind.type : TokenKind.plain;

/// Whether [name] starts with a capital after its `_`s and `$`s.
bool _capitalized(String name) {
  for (var i = 0; i < name.length; i++) {
    final unit = name.codeUnitAt(i);
    if (unit != _underscore && unit != _dollar) {
      return unit >= 0x41 && unit <= 0x5A;
    }
  }
  return false;
}

bool _isNameStart(int unit) =>
    TokenScanner.isIdentifierStart(unit) || unit == _dollar;

bool _isNamePart(int unit) =>
    TokenScanner.isIdentifierPart(unit) || unit == _dollar;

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
const _openParen = 0x28;
const _closeParen = 0x29;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
const _underscore = 0x5F;
const _u = 0x75;
const _x = 0x78;

/// How far a name looks ahead for the close of its type arguments: a call
/// with generics is told from a comparison within this, so a line of
/// unclosed `<` is scanned once a name, not once a name and all the rest.
const _lookahead = 128;
