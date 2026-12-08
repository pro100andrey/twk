/// Lua.
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import '../word_set.dart';

/// Lua: keywords, `nil`, `true` and `false`, the standard library's
/// globals, functions where `function` declares them and where they are
/// called (with parentheses, a string or a table), `::labels::`, numbers
/// (hexadecimal with a binary exponent included), comments and strings with
/// escapes. A long bracket, `[[ ]]` with as many `=` between the brackets
/// as it opened with, holds a string, or a comment after `--`, across lines
/// and whatever it holds, `]]` inside `[==[` included; a quoted string goes
/// on to the next line after a backslash at the end of its line.
const luaLanguage = Language(
  name: 'lua',
  extensions: ['lua', 'rockspec'],
  lexer: _LuaLexer(),
);

// the modes of the state: what a long bracket holds, and the level (the
// `=`s) in its flags; a quoted string a backslash carries, its quote
const _longString = 1;
const _longComment = 2;
const _quoted = 3;

final _keywords = WordSet.split(
  'and break do else elseif end for function goto if in local not or repeat '
  'return then until while',
);

final _constants = WordSet.split('nil true false self');

final _builtins = WordSet.split(
  'assert collectgarbage dofile error getmetatable ipairs load loadfile next '
  'pairs pcall print rawequal rawget rawlen rawset require select '
  'setmetatable tonumber tostring type xpcall unpack string table math io os '
  'coroutine debug utf8 package _G _ENV _VERSION',
);

final class _LuaLexer extends Lexer {
  const _LuaLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    final start = s.states[state];
    final frame = start;
    if (frame == null && s.startsWith('#!')) {
      s.emitRest(TokenKind.comment);
      return StateId.root;
    }
    if (frame != null) {
      switch (frame.mode) {
        case _longString || _longComment:
          if (!_closeLong(s, frame.flags, frame.mode == _longComment)) {
            return state;
          }
        case _quoted:
          if (!_stringBody(s, frame.flags)) {
            return state;
          }
      }
    }
    var declares = false;
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      final declaring = declares;
      if (!TokenScanner.isBlank(c)) {
        declares = false;
      }
      if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
      } else if (c == _minus && next == _minus) {
        final level = _longLevel(s, s.pos + 2);
        if (level >= 0) {
          s.emitLength(TokenKind.comment, 4 + level);
          if (!_closeLong(s, level, true)) {
            return s.states.state(_longComment, flags: level);
          }
        } else {
          s.emitRest(TokenKind.comment);
        }
      } else if (c == _openBracket && _longLevel(s, s.pos) >= 0) {
        final level = _longLevel(s, s.pos);
        s.emitLength(TokenKind.string, 2 + level);
        if (!_closeLong(s, level, false)) {
          return s.states.state(_longString, flags: level);
        }
      } else if (c == _doubleQuote || c == _quote) {
        s.emitLength(TokenKind.string, 1);
        if (!_stringBody(s, c)) {
          return s.states.state(_quoted, flags: c);
        }
      } else if (TokenScanner.isDigit(c) ||
          c == _dot && TokenScanner.isDigit(next)) {
        s.emit(TokenKind.number, _numberEnd(s));
      } else if (TokenScanner.isIdentifierStart(c)) {
        declares = _name(s, declaring);
      } else if (c == _colon && next == _colon) {
        // a label: `::name::`
        final end = s.endWhile(TokenScanner.isIdentifierPart, s.pos + 2);
        if (end > s.pos + 2 && s.line.startsWith('::', end)) {
          s.emit(TokenKind.constant, end + 2);
        } else {
          s.emitLength(TokenKind.punctuation, 2);
        }
      } else if (_isOperator(c) || c == _dot && next == _dot) {
        s.emit(TokenKind.operator, _operatorEnd(s));
      } else if (_isPunctuation(c)) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return StateId.root;
  }

  /// Emits a name; true when the name after it is declared (`function`).
  bool _name(TokenScanner s, bool declared) {
    final line = s.line;
    final start = s.pos;
    final end = s.endWhile(TokenScanner.isIdentifierPart);
    final after = end < line.length ? line.codeUnitAt(end) : -1;
    final member =
        s.peek(-1) == _dot || s.peek(-1) == _colon && s.peek(-2) != _colon;
    final call =
        after == _openParen ||
        after == _doubleQuote ||
        after == _quote ||
        after == _openBrace ||
        after == 0x20 && _callsWithBlank(line, end);
    final TokenKind kind;
    if (member) {
      kind = call ? TokenKind.function : TokenKind.property;
    } else if (_keywords.has(line, start, end)) {
      kind = TokenKind.keyword;
    } else if (_constants.has(line, start, end)) {
      kind = TokenKind.constant;
    } else if (declared) {
      // `function a.b:c()` declares the last of its dotted name
      kind = TokenKind.function;
    } else if (_builtins.has(line, start, end)) {
      kind = call ? TokenKind.function : TokenKind.type;
    } else if (call) {
      kind = TokenKind.function;
    } else {
      kind = TokenKind.plain;
    }
    s.emit(kind, end);
    if (!member && wordIs(line, start, end, 'function')) {
      return true;
    }
    // a declared name goes on through `.` and `:`
    if (declared && end < line.length) {
      final u = line.codeUnitAt(end);
      return u == _dot || u == _colon;
    }
    return false;
  }

  /// Whether a string or a table follows the blanks from [from]: a call
  /// without parentheses, `print "x"`.
  static bool _callsWithBlank(String line, int from) {
    var i = from;
    while (i < line.length && TokenScanner.isBlank(line.codeUnitAt(i))) {
      i++;
    }
    if (i >= line.length) {
      return false;
    }
    final u = line.codeUnitAt(i);
    return u == _doubleQuote || u == _quote || u == _openBrace;
  }

  static int _numberEnd(TokenScanner s) {
    final line = s.line;
    if (s.current == 0x30 && (s.peek(1) | 0x20) == 0x78) {
      var i = s.endWhile(
        (u) => TokenScanner.isHexDigit(u) || u == _dot || u == 0x5F,
        s.pos + 2,
      );
      if (i < line.length && (line.codeUnitAt(i) | 0x20) == 0x70) {
        i++;
        if (i < line.length &&
            (line.codeUnitAt(i) == 0x2B || line.codeUnitAt(i) == _minus)) {
          i++;
        }
        i = s.endWhile(TokenScanner.isDigit, i);
      }
      return s.endWhile(TokenScanner.isIdentifierPart, i);
    }
    return s.numberEnd();
  }

  static int _operatorEnd(TokenScanner s) {
    final c = s.current;
    final next = s.peek(1);
    if (c == _dot && next == _dot) {
      return s.peek(2) == _dot ? s.pos + 3 : s.pos + 2;
    }
    if (next == 0x3D && (c == 0x3D || c == 0x7E || c == 0x3C || c == 0x3E)) {
      return s.pos + 2;
    }
    if (c == 0x2F && next == 0x2F ||
        c == 0x3C && next == 0x3C ||
        c == 0x3E && next == 0x3E) {
      return s.pos + 2;
    }
    return s.pos + 1;
  }
}

/// The level of the long bracket that opens at [at]: the number of `=`
/// between its brackets; -1 where none opens.
int _longLevel(TokenScanner s, int at) {
  final line = s.line;
  if (at >= line.length || line.codeUnitAt(at) != _openBracket) {
    return -1;
  }
  final end = s.endWhile((u) => u == 0x3D, at + 1);
  // a level the state holds and a search is not slowed by
  return end < line.length &&
          line.codeUnitAt(end) == _openBracket &&
          end - at - 1 <= _maxLevel
      ? end - at - 1
      : -1;
}

/// Emits a long bracket's text from [s]'s position up to the closing
/// bracket of [level] or the end of the line; whether it closed.
bool _closeLong(TokenScanner s, int level, bool comment) {
  final close = s.indexOf(']${'=' * level}]');
  s.emit(
    comment ? TokenKind.comment : TokenKind.string,
    close < 0 ? s.line.length : close + level + 2,
  );
  return close >= 0;
}

/// Emits a quoted string's text from [s]'s position up to its closing
/// [quote] or the end of the line; whether it closed, false for a line that
/// ends in an escaped line break.
bool _stringBody(TokenScanner s, int quote) {
  while (!s.atEnd) {
    s.emit(
      TokenKind.string,
      s.endWhile((u) => u != quote && u != _backslash),
    );
    if (s.current == quote) {
      s.emitLength(TokenKind.string, 1);
      return true;
    }
    if (s.current == _backslash) {
      if (s.pos + 1 >= s.line.length) {
        s.emitLength(TokenKind.escape, 1);
        return false;
      }
      final end = _escapeEnd(s);
      // `\z` skips the blanks that follow, a line break included
      final skips = s.line.startsWith('z', s.pos + 1) && end >= s.line.length;
      s.emit(TokenKind.escape, end);
      if (skips) {
        return false;
      }
    }
  }
  return true;
}

/// The end of the escape at [s]'s position: `\xHH`, `\ddd`, `\u{H...}`,
/// `\z`, or the character after the backslash.
int _escapeEnd(TokenScanner s) {
  final from = s.pos + 1;
  final line = s.line;
  final u = line.codeUnitAt(from);
  if (u == 0x78) {
    final end = s.endWhile(TokenScanner.isHexDigit, from + 1);
    return end - from > 2 ? from + 3 : end;
  }
  if (u == 0x75 &&
      from + 1 < line.length &&
      line.codeUnitAt(from + 1) == _openBrace) {
    final end = s.endWhile(TokenScanner.isHexDigit, from + 2);
    return end < line.length && line.codeUnitAt(end) == _closeBrace
        ? end + 1
        : from + 1;
  }
  if (TokenScanner.isDigit(u)) {
    final end = s.endWhile(TokenScanner.isDigit, from);
    return end - from > 3 ? from + 3 : end;
  }
  return s.characterEnd(from);
}

bool _isOperator(int unit) => switch (unit) {
  0x23 || 0x25 || 0x26 || 0x2A || 0x2B || 0x2D || 0x2F => true, // # % & * + - /
  0x3C || 0x3D || 0x3E || 0x5E || 0x7C || 0x7E => true, // < = > ^ | ~
  _ => false,
};

bool _isPunctuation(int unit) => switch (unit) {
  0x28 || 0x29 || 0x2C || 0x2E || 0x3A || 0x3B => true, // ( ) , . : ;
  0x5B || 0x5D || 0x7B || 0x7D => true, // [ ] { }
  _ => false,
};

/// The most `=` a long bracket may have for this lexer to know it as one.
const _maxLevel = 255;

const _minus = 0x2D;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _backslash = 0x5C;
const _dot = 0x2E;
const _colon = 0x3A;
const _openParen = 0x28;
const _openBracket = 0x5B;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
