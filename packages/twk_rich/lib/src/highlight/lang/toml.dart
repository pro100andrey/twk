/// TOML.
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import '../word_set.dart';

/// TOML: keys (bare or quoted, dotted), `[table]` and `[[array.of.tables]]`
/// headers, basic and literal strings with their escapes, numbers, dates
/// and times, `true` and `false`, comments, arrays and inline tables. A
/// multi-line string and an array or inline table that runs over lines go
/// on across lines, and the arrays and tables nest as deep as a state may.
const tomlLanguage = Language(
  name: 'toml',
  extensions: ['toml'],
  fileNames: ['cargo.lock', 'poetry.lock', 'uv.lock', 'pipfile'],
  lexer: _TomlLexer(),
);

// The modes of the frames of the state: arrays and inline tables open, the
// flags a stack of them (a 1 below one bit per open array, 0, or table,
// 1); a multi-line basic string and a multi-line literal string, each
// above the arrays it is in.
const _open = 0;
const _basicBlock = 1;
const _literalBlock = 2;

// the stack of arrays and inline tables holds this many at most; deeper
// ones are lexed without being counted
const int _stackLimit = 1 << 29;

const _hash = 0x23;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _backslash = 0x5C;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
const _comma = 0x2C;
const _dot = 0x2E;
const _equals = 0x3D;
const _minus = 0x2D;
const _plus = 0x2B;
const _colon = 0x3A;
const _space = 0x20;

final _constants = WordSet.split('true false');

final class _TomlLexer extends Lexer {
  const _TomlLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    var stack = 1;
    switch (frame?.mode) {
      case _basicBlock || _literalBlock:
        final host = frame!;
        final quote = host.mode == _basicBlock ? _doubleQuote : _quote;
        frame = host.parent;
        stack = frame?.flags ?? 1;
        if (!_block(s, quote)) {
          return state;
        }
      case _open:
        stack = frame!.flags;
    }
    final line = _Line(s, stack);
    return line.run(s.states);
  }
}

/// Lexes the rest of a multi-line string, in [quote]s, from the start of the
/// line or after its opening quotes; false when it goes on past the line.
bool _block(TokenScanner s, int quote) {
  final line = s.line;
  var i = s.pos;
  while (i < line.length) {
    final c = line.codeUnitAt(i);
    if (c == _backslash && quote == _doubleQuote) {
      s.emit(TokenKind.string, i);
      i = _escapeEnd(s, i);
      s.emit(TokenKind.escape, i);
    } else if (c == quote &&
        line.startsWith(quote == _quote ? "'''" : '"""', i)) {
      // up to two more quotes are the string's own last characters
      var end = i + 3;
      for (var extra = 0; extra < 2 && _unit(line, end) == quote; extra++) {
        end++;
      }
      s.emit(TokenKind.string, end);
      return true;
    } else {
      i++;
    }
  }
  s.emit(TokenKind.string, line.length);
  return false;
}

int _unit(String line, int i) => i < line.length ? line.codeUnitAt(i) : -1;

/// The end of the escape whose `\` is at [i]: `\uXXXX`, `\UXXXXXXXX`, a `\`
/// that ends a line in a multi-line string (alone), or a `\` and the
/// character after it.
int _escapeEnd(TokenScanner s, int i) {
  final line = s.line;
  final next = _unit(line, i + 1);
  if (next == -1 || TokenScanner.isBlank(next)) {
    return i + 1;
  }
  if (next == 0x75 || next == 0x55) {
    final last = i + 2 + (next == 0x75 ? 4 : 8);
    var k = i + 2;
    while (k < last &&
        k < line.length &&
        TokenScanner.isHexDigit(line.codeUnitAt(k))) {
      k++;
    }
    return k;
  }
  return s.characterEnd(i + 1);
}

final class _Line {
  _Line(this.s, this.stack) : wantKey = stack & 1 == 1;

  final TokenScanner s;

  /// The arrays and inline tables open: 1, then a bit for each, 1 for a
  /// table, the innermost lowest.
  int stack;

  /// Whether a key comes next rather than a value.
  bool wantKey;

  StateId run(StateTable table) {
    while (!s.atEnd) {
      final c = s.current;
      if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
      } else if (c == _hash) {
        s.emitRest(TokenKind.comment);
      } else if (wantKey && stack == 1 && c == _openBracket) {
        _header();
      } else if (wantKey && _key()) {
        // the key and its `=` are emitted
      } else {
        final frame = _value(c);
        if (frame != null) {
          return table.idOf(frame);
        }
      }
    }
    return table.idOf(_stackFrame(table));
  }

  LexStateNode? _stackFrame(StateTable table) =>
      stack == 1 ? null : table.node(_open, flags: stack);

  /// `[a.b]` or `[[a.b]]`, brackets and all, to the closing bracket or the
  /// line's end; a `]` in a quoted part closes nothing.
  void _header() {
    final line = s.line;
    final double = s.peek(1) == _openBracket;
    var i = s.pos + (double ? 2 : 1);
    while (i < line.length) {
      final c = line.codeUnitAt(i);
      if (c == _hash) {
        break;
      }
      if (c == _doubleQuote || c == _quote) {
        i = _quotedEnd(i);
      } else if (c == _closeBracket) {
        i += double && _unit(line, i + 1) == _closeBracket ? 2 : 1;
        break;
      } else {
        i++;
      }
    }
    s.emit(TokenKind.heading, i);
    wantKey = false;
  }

  /// The end of the quoted part of a key that opens at [from]: past its
  /// closing quote, or the line's end.
  int _quotedEnd(int from) {
    final line = s.line;
    final quote = line.codeUnitAt(from);
    var i = from + 1;
    while (i < line.length) {
      final c = line.codeUnitAt(i);
      if (quote == _doubleQuote && c == _backslash) {
        i = s.characterEnd(i + 1);
      } else if (c == quote) {
        return i + 1;
      } else {
        i++;
      }
    }
    return line.length;
  }

  /// A key, its parts bare or quoted and joined by dots, and the `=` after
  /// it; false, having emitted nothing, where no key starts.
  bool _key() {
    final line = s.line;
    var read = false;
    while (!s.atEnd) {
      final c = s.current;
      final start = s.pos;
      final end = c == _doubleQuote || c == _quote
          ? _quotedEnd(start)
          : s.endWhile(_isBareKeyPart);
      if (end == start) {
        break;
      }
      s.emit(TokenKind.key, end);
      read = true;
      final blanks = s.endWhile(TokenScanner.isBlank);
      if (_unit(line, blanks) != _dot) {
        break;
      }
      s
        ..emit(TokenKind.plain, blanks)
        ..emitLength(TokenKind.punctuation, 1)
        ..emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
    }
    if (!read) {
      return false;
    }
    s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
    if (s.current == _equals) {
      s.emitLength(TokenKind.punctuation, 1);
    }
    wantKey = false;
    return true;
  }

  static bool _isBareKeyPart(int c) =>
      TokenScanner.isIdentifierPart(c) || c == _minus;

  /// What stands where a value does, at the code unit [c]; the frame the
  /// line ends in when a multi-line string opens and goes on past it.
  LexStateNode? _value(int c) {
    if (c == _doubleQuote || c == _quote) {
      final triple = s.startsWith(c == _quote ? "'''" : '"""');
      if (triple) {
        s.emitLength(TokenKind.string, 3);
        if (!_block(s, c)) {
          final below = _stackFrame(s.states);
          return s.states.node(
            c == _quote ? _literalBlock : _basicBlock,
            parent: below,
          );
        }
      } else if (c == _quote) {
        _literal();
      } else {
        _basic();
      }
    } else if (c == _openBracket || c == _openBrace) {
      if (stack < _stackLimit) {
        stack = (stack << 1) | (c == _openBrace ? 1 : 0);
      }
      wantKey = c == _openBrace;
      s.emitLength(TokenKind.punctuation, 1);
    } else if (c == _closeBracket || c == _closeBrace) {
      if (stack > 1) {
        stack >>= 1;
      }
      wantKey = false;
      s.emitLength(TokenKind.punctuation, 1);
    } else if (c == _comma) {
      wantKey = stack & 1 == 1 && stack > 1;
      s.emitLength(TokenKind.punctuation, 1);
    } else if (c == _equals) {
      wantKey = false;
      s.emitLength(TokenKind.punctuation, 1);
    } else {
      _word();
    }
    return null;
  }

  /// A one-line basic string, with its escapes.
  void _basic() {
    final line = s.line;
    s.emitLength(TokenKind.string, 1);
    var i = s.pos;
    while (i < line.length) {
      final c = line.codeUnitAt(i);
      if (c == _backslash) {
        s.emit(TokenKind.string, i);
        i = _escapeEnd(s, i);
        s.emit(TokenKind.escape, i);
      } else if (c == _doubleQuote) {
        s.emit(TokenKind.string, i + 1);
        return;
      } else {
        i++;
      }
    }
    s.emit(TokenKind.string, line.length);
  }

  /// A one-line literal string: no escapes.
  void _literal() {
    final close = s.line.indexOf("'", s.pos + 1);
    s.emit(TokenKind.string, close < 0 ? s.line.length : close + 1);
  }

  /// A bare value: `true`, `false`, a number or a date-time, else plain. A
  /// date and a time after a space are one value.
  void _word() {
    final line = s.line;
    final start = s.pos;
    var end = s.endWhile(_inWord);
    if (end - start == 10 &&
        _isDate(line, start) &&
        _unit(line, end) == _space &&
        TokenScanner.isDigit(_unit(line, end + 1)) &&
        TokenScanner.isDigit(_unit(line, end + 2)) &&
        _unit(line, end + 3) == _colon) {
      end = s.endWhile(_inWord, end + 1);
    }
    final kind = _constants.has(line, start, end)
        ? TokenKind.constant
        : _isNumber(line, start, end) || _isDateTime(line, start, end)
        ? TokenKind.number
        : TokenKind.plain;
    s.emit(kind, end);
  }

  static bool _inWord(int c) => !_endsWord(c);

  static bool _endsWord(int c) =>
      TokenScanner.isBlank(c) ||
      c == _comma ||
      c == _openBracket ||
      c == _closeBracket ||
      c == _openBrace ||
      c == _closeBrace ||
      c == _hash ||
      c == _equals ||
      c == _doubleQuote ||
      c == _quote;

  /// `YYYY-MM-DD` at [i].
  static bool _isDate(String line, int i) {
    for (var k = 0; k < 10; k++) {
      final c = _unit(line, i + k);
      if (k == 4 || k == 7 ? c != _minus : !TokenScanner.isDigit(c)) {
        return false;
      }
    }
    return true;
  }

  /// A date, a time or both, with a fraction and an offset: begun as
  /// `YYYY-MM-DD` or `HH:MM` and made of what those are written with.
  static bool _isDateTime(String line, int from, int to) {
    final time =
        to - from >= 5 &&
        TokenScanner.isDigit(_unit(line, from)) &&
        TokenScanner.isDigit(_unit(line, from + 1)) &&
        _unit(line, from + 2) == _colon;
    if (!(time || (to - from >= 10 && _isDate(line, from)))) {
      return false;
    }
    for (var i = from; i < to; i++) {
      final c = line.codeUnitAt(i);
      if (!(TokenScanner.isDigit(c) ||
          c == _minus ||
          c == _colon ||
          c == _dot ||
          c == _plus ||
          c == _space ||
          (c | 0x20) == 0x74 ||
          (c | 0x20) == 0x7A)) {
        return false;
      }
    }
    return true;
  }

  /// An integer (decimal with `_`, `0x`, `0o`, `0b`), a float, `inf` or
  /// `nan`, each with a sign where TOML has one.
  static bool _isNumber(String line, int from, int to) {
    var i = from;
    if (i < to &&
        (line.codeUnitAt(i) == _plus || line.codeUnitAt(i) == _minus)) {
      i++;
    }
    if (i == to) {
      return false;
    }
    if (to - i == 3 &&
        (line.startsWith('inf', i) || line.startsWith('nan', i))) {
      return true;
    }
    if (line.codeUnitAt(i) == 0x30 && to - i > 2) {
      final base = line.codeUnitAt(i + 1);
      final digit = _radixDigit(base);
      if (digit != null) {
        for (var k = i + 2; k < to; k++) {
          final c = line.codeUnitAt(k);
          if (!digit(c) && c != 0x5F) {
            return false;
          }
        }
        return true;
      }
    }
    var digits = 0;
    var dot = false;
    var exponent = false;
    for (var k = i; k < to; k++) {
      final c = line.codeUnitAt(k);
      if (TokenScanner.isDigit(c)) {
        digits++;
      } else if (c == 0x5F && digits > 0) {
        continue;
      } else if (c == _dot && !dot && !exponent && digits > 0) {
        dot = true;
      } else if ((c | 0x20) == 0x65 && digits > 0 && !exponent) {
        exponent = true;
        final sign = _unit(line, k + 1);
        if (k + 1 < to && (sign == _plus || sign == _minus)) {
          k++;
        }
      } else {
        return false;
      }
    }
    return digits > 0;
  }
}

/// Whether a unit is a digit of the number whose prefix letter is [base]
/// (`x`, `o`, `b`); null for any other letter.
bool Function(int)? _radixDigit(int base) => switch (base) {
  0x78 => TokenScanner.isHexDigit,
  0x6F => (c) => c >= 0x30 && c <= 0x37,
  0x62 => (c) => c == 0x30 || c == 0x31,
  _ => null,
};
