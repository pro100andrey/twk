/// Dart.
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import '../word_set.dart';

/// Dart: keywords, built-in and capitalized types, calls, annotations,
/// numbers, symbols, block comments that nest, and strings, raw or not,
/// one quote or three long, with escapes and interpolation (`$name`,
/// `${code}`). Comments in blocks, strings three quotes long and the code
/// interpolated in them go on across lines.
const dartLanguage = Language(
  name: 'dart',
  lexer: _DartLexer(),
  extensions: ['dart'],
);

// The modes of the frames of the state: a block comment as deep as the
// frame's flags, a string with the flags below, or code interpolated in a
// string: a guest, this language, that a `}` ends (`TokenScanner.embed`),
// with as many braces open in it as its flags.
const _comment = 0;
const _string = 1;
const _interpolation = 2;

const _double = 1;
const _triple = 2;
const _raw = 4;

final _reserved = WordSet.split(
  'assert break case catch class const continue default do else enum '
  'extends final finally for if in is new rethrow return super switch this '
  'throw try var while with',
);

/// Keywords that are also names, of a method for one: a keyword unless a
/// call or a member.
final _contextual = WordSet.split(
  'abstract as async await base covariant deferred export extension external '
  'factory get hide implements import interface late library mixin on '
  'operator part required sealed set show static sync typedef when yield',
);

final _constants = WordSet.split('true false null');

/// Built-in types not written with a capital.
final _types = WordSet.split('bool double dynamic int num void');

final class _DartLexer extends Lexer {
  const _DartLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) =>
      s.states.idOf(_lex(s, s.states[state]));

  LexStateNode? _lex(TokenScanner s, LexStateNode? start) {
    var frame = start;
    if (frame == null && s.pos == 0 && s.startsWith('#!')) {
      s.emitRest(TokenKind.comment);
      return null;
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => _blockComment(s, frame!),
        _string => _stringBody(s, frame!),
        _interpolation => _interpolate(s, frame!),
        _ => _code(s),
      };
    }
    // a string one quote long ends with the line, unless code interpolated
    // in it goes on: that is the frame, and the string is below it
    var carried = frame;
    while (carried != null &&
        carried.mode == _string &&
        carried.flags & _triple == 0) {
      carried = carried.parent;
    }
    return carried;
  }

  /// Lexes the code interpolated in the string whose `${` opened [frame],
  /// up to its closing `}`, and returns the frame lexing goes on in.
  LexStateNode? _interpolate(TokenScanner s, LexStateNode frame) {
    final next = s.embed(this, frame, _braces);
    if (identical(next, frame.parent)) {
      s.emitLength(TokenKind.punctuation, 1);
    }
    return next;
  }

  /// Lexes code, at the top or interpolated in a string, up to where a
  /// comment or a string opens, or the interpolation closes at a `}`, and
  /// returns the frame lexing goes on in.
  LexStateNode? _code(TokenScanner s) {
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
      } else if (c == _slash && next == _slash) {
        s.emitRest(TokenKind.comment);
      } else if (c == _slash && next == _star) {
        s.emitLength(TokenKind.comment, 2);
        return s.states.node(_comment, flags: 1);
      } else if (c == _quote || c == _doubleQuote) {
        return _openString(s, 0);
      } else if (c == _r && (next == _quote || next == _doubleQuote)) {
        return _openString(s, 1);
      } else if (TokenScanner.isDigit(c) ||
          c == _dot && TokenScanner.isDigit(next)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (_isNameStart(c)) {
        _name(s);
      } else if (c == _at) {
        s.emit(TokenKind.annotation, _dottedNameEnd(s, s.pos + 1));
      } else if (c == _hash) {
        final end = _isNameStart(next)
            ? _dottedNameEnd(s, s.pos + 1)
            : s.endWhile(_isOperator, s.pos + 1);
        s.emit(TokenKind.constant, end);
      } else if (c == _openBrace || c == _closeBrace) {
        if (s.balance()) {
          return null;
        }
        s.emitLength(TokenKind.punctuation, 1);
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

  /// Emits a name as what it is: a keyword, constant, type, call or other.
  void _name(TokenScanner s) {
    final line = s.line;
    final start = s.pos;
    final end = s.endWhile(_isNamePart);
    final member = s.peek(-1) == _dot && s.peek(-2) != _dot;
    final call =
        end < line.length &&
        (line.codeUnitAt(end) == _openParen ||
            line.codeUnitAt(end) == 0x3C && _hasGenericCall(line, end));
    final kind = switch (end - start) {
      _ when member =>
        call ? TokenKind.function : _typeOrPlain(line, start, end),
      _ when _reserved.has(line, start, end) => TokenKind.keyword,
      _ when _constants.has(line, start, end) => TokenKind.constant,
      _ when _types.has(line, start, end) => TokenKind.type,
      _ when !call && _contextual.has(line, start, end) => TokenKind.keyword,
      _ when call && !startsWithCapital(line, start, end) => TokenKind.function,
      _ => _typeOrPlain(line, start, end),
    };
    s.emit(kind, end);
  }

  /// Emits the opening of a string with [prefix] code units before its
  /// quotes (`r`) and returns its frame.
  LexStateNode _openString(TokenScanner s, int prefix) {
    final quote = s.peek(prefix);
    final triple = s.peek(prefix + 1) == quote && s.peek(prefix + 2) == quote;
    s.emitLength(TokenKind.string, prefix + (triple ? 3 : 1));
    return s.states.node(
      _string,
      flags:
          (quote == _doubleQuote ? _double : 0) |
          (triple ? _triple : 0) |
          (prefix > 0 ? _raw : 0),
    );
  }

  /// Lexes the inside of the string of [frame] up to where it ends or an
  /// interpolation opens, and returns the frame lexing goes on in.
  LexStateNode? _stringBody(TokenScanner s, LexStateNode frame) {
    final quote = frame.flags & _double != 0 ? _doubleQuote : _quote;
    final triple = frame.flags & _triple != 0;
    final raw = frame.flags & _raw != 0;
    while (!s.atEnd) {
      s.emit(
        TokenKind.string,
        s.endWhile(
          (unit) =>
              unit != quote && (raw || unit != _backslash && unit != _dollar),
        ),
      );
      final c = s.current;
      if (c == quote) {
        if (!triple) {
          s.emitLength(TokenKind.string, 1);
          return frame.parent;
        }
        if (s.peek(1) == quote && s.peek(2) == quote) {
          final run = s.endWhile((unit) => unit == quote) - s.pos;
          s.emitLength(TokenKind.string, run > 3 && run < 6 ? run : 3);
          return frame.parent;
        }
        s.emitLength(TokenKind.string, 1);
      } else if (c == _backslash) {
        s.emit(TokenKind.escape, _escapeEnd(s));
      } else if (c == _dollar) {
        final next = s.peek(1);
        if (next == _openBrace) {
          s.emitLength(TokenKind.punctuation, 2);
          return s.states.node(_interpolation, parent: frame);
        }
        if (_isAsciiNameStart(next)) {
          s.emit(TokenKind.variable, s.endWhile(_isAsciiNamePart, s.pos + 1));
        } else {
          s.emitLength(TokenKind.string, 1);
        }
      }
    }
    return frame;
  }

  /// Lexes the block comment of [frame], counting the comments nested in
  /// it, and returns the frame lexing goes on in.
  LexStateNode? _blockComment(TokenScanner s, LexStateNode frame) {
    final line = s.line;
    var depth = frame.flags;
    var i = s.pos;
    while (i < line.length) {
      if (line.startsWith('/*', i)) {
        depth++;
        i += 2;
      } else if (line.startsWith('*/', i)) {
        depth--;
        i += 2;
        if (depth == 0) {
          s.emit(TokenKind.comment, i);
          return frame.parent;
        }
      } else {
        i++;
      }
    }
    s.emit(TokenKind.comment, i);
    return frame.withFlags(depth);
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
      return _bracedUnicodeEnd(s, start);
    case _u:
      final digits = s.endWhile(TokenScanner.isHexDigit, start + 1);
      return digits - (start + 1) >= 4 ? start + 5 : start + 1;
  }
  return s.characterEnd(start);
}

int _bracedUnicodeEnd(TokenScanner s, int start) {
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

/// The end of a name and the names after it, a dot before each, from
/// [from]: `a.b.C`.
int _dottedNameEnd(TokenScanner s, int from) {
  var end = s.endWhile(_isNamePart, from);
  while (end > from &&
      end + 1 < s.line.length &&
      s.line.codeUnitAt(end) == _dot &&
      _isNameStart(s.line.codeUnitAt(end + 1))) {
    end = s.endWhile(_isNamePart, end + 1);
  }
  return end;
}

TokenKind _typeOrPlain(String line, int start, int end) =>
    startsWithCapital(line, start, end) ? TokenKind.type : TokenKind.plain;

/// Whether [unit] starts the name after a `$` in a string, which is ASCII
/// only: `'$width×$height'` has the variable `$width`.
bool _isAsciiNameStart(int unit) =>
    (unit | 0x20) >= 0x61 && (unit | 0x20) <= 0x7A || unit == 0x5F;

bool _isAsciiNamePart(int unit) =>
    _isAsciiNameStart(unit) || TokenScanner.isDigit(unit);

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

const _braces = BalancedEmbedExit(openChar: _openBrace, closeChar: _closeBrace);

const _slash = 0x2F;
const _star = 0x2A;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _backslash = 0x5C;
const _dollar = 0x24;
const _dot = 0x2E;
const _at = 0x40;
const _hash = 0x23;
const _openParen = 0x28;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
const _r = 0x72;
const _u = 0x75;
const _x = 0x78;

/// How far a name looks ahead for the close of its type arguments: a call
/// with generics is told from a comparison within this, so a line of
/// unclosed `<` is scanned once a name, not once a name and all the rest.
const _lookahead = 128;
