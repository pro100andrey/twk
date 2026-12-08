/// INI files, Java properties and `.env` files.
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import '../word_set.dart';

/// INI and the files like it, `.cfg`, Java properties, `.xcconfig`,
/// `.editorconfig`, and the pattern lists of `.gitignore` and
/// `.gitattributes`, which have little but comments to draw: comments
/// (`#`, `;`, and `//` of an xcconfig), `[section]` headings, `#include`
/// of an xcconfig, keys (with an `export` before them, or a `[sdk=…]`
/// condition after) and their values, with quoted strings that close on
/// their line, `$(VAR)`, `${VAR}` and `$VAR` variables, numbers and the
/// words `true`, `false`, `yes`, `no`, `on` and `off`. A value goes on past
/// a line that ends in a backslash.
///
/// A comment begins at a `#`, `;` or `//` after a blank and after something
/// that is a value: `color = #ff0000` is a value, `a = b # c` has a
/// comment, and `url=http://x/#top` has none. See [dotenvLanguage] for
/// values that carry a string over lines.
const iniLanguage = Language(
  name: 'ini',
  aliases: ['cfg', 'properties', 'xcconfig', 'editorconfig'],
  extensions: [
    'ini',
    'cfg',
    'properties',
    'xcconfig',
    'editorconfig',
    'gitignore',
    'gitattributes',
  ],
  fileNames: [
    '.editorconfig',
    '.gitignore',
    '.gitattributes',
    '.gitmodules',
    '.dockerignore',
    '.npmignore',
  ],
  lexer: _IniLexer(multiline: false),
);

/// `.env` files: what [iniLanguage] draws, and a quoted value that does not
/// close on its line goes on over the next lines, to the quote that closes
/// it.
const dotenvLanguage = Language(
  name: 'dotenv',
  aliases: ['env'],
  extensions: ['env'],
  fileNames: ['.env'],
  lexer: _IniLexer(multiline: true),
);

// The modes of the frames of the state: a value that goes on past a line
// that ends in a backslash; a quoted value that goes on over lines, its
// flags the quote.
const _continued = 0;
const _quoted = 1;

const _hash = 0x23;
const _semicolon = 0x3B;
const _slash = 0x2F;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
const _equals = 0x3D;
const _colon = 0x3A;
const _bang = 0x21;
const _question = 0x3F;
const _minus = 0x2D;
const _dot = 0x2E;
const _dollar = 0x24;
const _backslash = 0x5C;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _openParen = 0x28;
const _closeParen = 0x29;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;

final _constants = WordSet.split(
  'true false yes no on off',
  caseless: true,
);

final class _IniLexer extends Lexer {
  const _IniLexer({required this.multiline});

  /// Whether a quoted value that does not close goes on over lines.
  final bool multiline;

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    final frame = s.states[state];
    final line = _Line(s, multiline);
    final next = switch (frame?.mode) {
      _quoted => line.quotedRest(frame!.flags),
      _continued => line.value(first: false),
      _ => line.statement(),
    };
    return s.states.idOf(next);
  }
}

final class _Line {
  _Line(this.s, this.multiline);

  final TokenScanner s;
  final bool multiline;

  LexStateNode? statement() {
    while (!s.atEnd) {
      final c = s.current;
      if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
      } else if (c == _hash || c == _semicolon) {
        if (c == _hash && s.startsWith('#include')) {
          return _include();
        }
        s.emitRest(TokenKind.comment);
      } else if (c == _slash && s.peek(1) == _slash) {
        s.emitRest(TokenKind.comment);
      } else if (c == _openBracket && _section()) {
        // a heading, emitted
      } else {
        final (found, frame) = _keyValue();
        if (found) {
          return frame;
        }
        if (c == _bang) {
          s.emitLength(TokenKind.punctuation, 1);
        }
        s.emitRest(TokenKind.plain);
      }
    }
    return null;
  }

  /// `#include "other.xcconfig"` and `#include? "x"`.
  LexStateNode? _include() {
    s.emitLength(TokenKind.keyword, 8);
    if (s.current == _question) {
      s.emitLength(TokenKind.keyword, 1);
    }
    return value(first: false);
  }

  /// `[name]` at `s.pos`, to the `]` that ends the line, or the first `]`
  /// where something else follows it: whether there was one.
  bool _section() {
    final line = s.line;
    var close = line.length;
    while (close > s.pos && TokenScanner.isBlank(line.codeUnitAt(close - 1))) {
      close--;
    }
    if (close - 1 > s.pos && line.codeUnitAt(close - 1) == _closeBracket) {
      close--;
    } else {
      close = s.indexOf(']');
      if (close < 0) {
        return false;
      }
    }
    s.emit(TokenKind.heading, close + 1);
    return true;
  }

  /// A key and its value at `s.pos`; whether there is a key, and the frame
  /// the line ends in.
  (bool, LexStateNode?) _keyValue() {
    final line = s.line;
    var k = s.pos;
    var exported = -1;
    if (line.startsWith('export', k) && TokenScanner.isBlank(s.peek(6))) {
      exported = k + 6;
      k = s.endWhile(TokenScanner.isBlank, exported);
    }
    final keyStart = k;
    while (k < line.length) {
      final c = line.codeUnitAt(k);
      if (c == _openBracket) {
        // `OTHER_LDFLAGS[sdk=iphoneos*]`: its `=` is not the separator
        final close = line.indexOf(']', k);
        if (close < 0) {
          return (false, null);
        }
        k = close + 1;
      } else if (TokenScanner.isBlank(c) || c == _equals || c == _colon) {
        break;
      } else {
        k++;
      }
    }
    if (k == keyStart) {
      return (false, null);
    }
    final j = s.endWhile(TokenScanner.isBlank, k);
    final separator = j < line.length ? line.codeUnitAt(j) : -1;
    if (separator == _colon) {
      // `key: value`, but `C:/dir` and `a:b` are not keys
      if (j + 1 < line.length &&
          !TokenScanner.isBlank(line.codeUnitAt(j + 1))) {
        return (false, null);
      }
    } else if (separator != _equals) {
      return (false, null);
    }
    if (exported >= 0) {
      s
        ..emit(TokenKind.keyword, exported)
        ..emit(TokenKind.plain, keyStart);
    }
    s
      ..emit(TokenKind.key, k)
      ..emit(TokenKind.plain, j)
      ..emitLength(TokenKind.punctuation, 1);
    return (true, value(first: true));
  }

  /// The rest of a quoted value that went on over lines: up to the closing
  /// `quote`, then what follows it.
  LexStateNode? quotedRest(int quote) {
    final close = _closing(quote, s.pos);
    if (close < 0) {
      _body(quote, s.line.length);
      return s.states.node(_quoted, flags: quote);
    }
    _body(quote, close + 1);
    return value(first: false);
  }

  /// A value from `s.pos` to the end of its line; `first`: nothing but the
  /// separator is before it, so a comment cannot begin it. The frame the
  /// line ends in: a quoted string that goes on, or a continued value.
  LexStateNode? value({required bool first}) {
    var opens = first;
    var wordStart = true;
    while (!s.atEnd) {
      final c = s.current;
      if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
        wordStart = true;
        continue;
      }
      if (wordStart &&
          !opens &&
          (c == _hash ||
              c == _semicolon ||
              c == _slash && s.peek(1) == _slash)) {
        s.emitRest(TokenKind.comment);
        return null;
      }
      if (c == _backslash) {
        if (s.pos + 1 >= s.line.length) {
          s.emitLength(TokenKind.escape, 1);
          return s.states.node(_continued);
        }
        s.emit(TokenKind.plain, s.characterEnd(s.pos + 1));
      } else if ((c == _doubleQuote || c == _quote) && wordStart) {
        final frame = _string(c, opens);
        if (frame != null) {
          return frame;
        }
      } else if (c == _dollar) {
        _variable();
      } else {
        _word();
      }
      wordStart = false;
      opens = false;
    }
    return null;
  }

  /// A quoted string at `s.pos`, when there is one: it closes on the line,
  /// or opens the value (`first`), where it goes to the end of the line and
  /// in a `.env` on over the lines after. A frame when it goes on; the
  /// quote is `_word`'s otherwise.
  LexStateNode? _string(int quote, bool first) {
    final close = _closing(quote, s.pos + 1);
    if (close < 0 && !first) {
      _word();
      return null;
    }
    s.emitLength(TokenKind.string, 1);
    _body(quote, close < 0 ? s.line.length : close + 1);
    return close < 0 && multiline ? s.states.node(_quoted, flags: quote) : null;
  }

  /// Where the `quote` that closes a string is, from [from]; -1 when it
  /// does not on this line; a backslash escapes in a double quoted string
  /// only.
  int _closing(int quote, int from) {
    final line = s.line;
    for (var i = from; i < line.length; i++) {
      final c = line.codeUnitAt(i);
      if (c == quote) {
        return i;
      }
      if (c == _backslash && quote == _doubleQuote) {
        i++;
      }
    }
    return -1;
  }

  /// The inside of a string of `quote` from `s.pos` to `end`: its escapes
  /// and, in a double quoted one, its variables.
  void _body(int quote, int end) {
    final line = s.line;
    final double = quote == _doubleQuote;
    var j = s.pos;
    while (j < end) {
      final c = line.codeUnitAt(j);
      if (double && c == _backslash && j + 1 < end) {
        s.emit(TokenKind.string, j);
        j = s.characterEnd(j + 1);
        s.emit(TokenKind.escape, j);
      } else if (double && c == _dollar && _variableEnd(j, end) != j + 1) {
        s.emit(TokenKind.string, j);
        j = _variableEnd(j, end);
        s.emit(TokenKind.variable, j);
      } else {
        j++;
      }
    }
    s.emit(TokenKind.string, end);
  }

  void _variable() {
    final stop = _variableEnd(s.pos, s.line.length);
    s.emit(stop == s.pos + 1 ? TokenKind.plain : TokenKind.variable, stop);
  }

  /// Where the variable whose `$` is at [at] ends, before [limit]: `$(X)`
  /// and `${X}` to their closing bracket, nested ones counted, and `$X`;
  /// `at + 1` where none begins there.
  int _variableEnd(int at, int limit) {
    final line = s.line;
    final open = at + 1 < limit ? line.codeUnitAt(at + 1) : -1;
    if (open == _openParen || open == _openBrace) {
      final close = open == _openParen ? _closeParen : _closeBrace;
      var depth = 1;
      var j = at + 2;
      while (j < limit && depth > 0) {
        final c = line.codeUnitAt(j);
        if (c == open) {
          depth++;
        } else if (c == close) {
          depth--;
        }
        j++;
      }
      return j;
    }
    if (TokenScanner.isIdentifierStart(open)) {
      return s.endWhile(TokenScanner.isIdentifierPart, at + 2).clamp(0, limit);
    }
    return at + 1;
  }

  /// A run of a value that is no quote and no variable: a number and a
  /// boolean are drawn, the rest is plain.
  void _word() {
    final line = s.line;
    final start = s.pos;
    var end = s.endWhile(_inWord);
    if (end == start) {
      // a quote or a `$` that begins nothing: plain
      end = start + 1;
      s.emit(TokenKind.plain, end);
      return;
    }
    s.emit(_wordKind(line, start, end), end);
  }

  static bool _inWord(int c) =>
      !(TokenScanner.isBlank(c) ||
          c == _dollar ||
          c == _backslash ||
          c == _doubleQuote ||
          c == _quote);

  static TokenKind _wordKind(String line, int from, int to) {
    final c = line.codeUnitAt(from);
    if (TokenScanner.isDigit(c) || c == _minus && to - from > 1) {
      var j = c == _minus ? from + 1 : from;
      if (!TokenScanner.isDigit(line.codeUnitAt(j))) {
        return TokenKind.plain;
      }
      while (j < to &&
          (TokenScanner.isDigit(line.codeUnitAt(j)) ||
              line.codeUnitAt(j) == _dot)) {
        j++;
      }
      return j == to ? TokenKind.number : TokenKind.plain;
    }
    return _constants.has(line, from, to)
        ? TokenKind.constant
        : TokenKind.plain;
  }
}
