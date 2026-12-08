/// Rust.
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import '../word_set.dart';

/// Rust: keywords, primitive and capitalized types, functions where `fn`
/// declares them and where they are called, macros (`println!`),
/// attributes (`#[derive`), lifetimes and labels as types (`'a`), macro
/// variables (`$x`), numbers with their suffixes, `true` and `false`,
/// comments, block comments that nest, characters and byte characters,
/// and strings (`"…"`, `b"…"`, `c"…"`) with escapes, and raw ones
/// (`r#"…"#`) without. Block comments and strings go on across lines.
const rustLanguage = Language(
  name: 'rust',
  aliases: ['rs'],
  extensions: ['rs'],
  lexer: _RustLexer(),
);

// The modes of the frames of the state: a block comment as deep as the
// frame's depth, a string, or a raw string with as many hashes around it
// as the frame's depth.
const _comment = 0;
const _string = 1;
const _raw = 2;

final _keywords = WordSet.split(
  'as async await break const continue crate dyn else enum extern fn for '
  'if impl in let loop match mod move mut pub ref return self static '
  'struct super trait type unsafe use where while abstract become box do '
  'final gen macro override priv try typeof unsized virtual yield',
);

final _declaresType = WordSet.split('enum struct trait type union');

final _types = WordSet.split(
  'bool char str i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 '
  'f64',
);

final class _RustLexer extends Lexer {
  const _RustLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) =>
      s.states.idOf(_lex(s, s.states[state]));

  LexStateNode? _lex(TokenScanner s, LexStateNode? start) {
    var frame = start;
    if (frame == null && s.startsWith('#!') && !s.startsWith('#![')) {
      s.emitRest(TokenKind.comment);
      return null;
    }
    final line = _Line(s);
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => line.blockComment(frame!),
        _string => line.string(frame!),
        _raw => line.raw(frame!),
        _ => line.code(),
      };
    }
    return frame;
  }
}

/// A line being lexed and what lexing it has found so far.
final class _Line {
  _Line(this.s);

  final TokenScanner s;

  /// What `fn`, `struct` and the like declare, if the next token is a
  /// name.
  TokenKind? declared;

  /// Lexes code up to where a comment or a string opens, and returns the
  /// frame lexing goes on in.
  LexStateNode? code() {
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
        continue;
      }
      final declares = declared;
      declared = null;
      if (c == _slash && next == _slash) {
        s.emitRest(TokenKind.comment);
      } else if (c == _slash && next == _star) {
        s.emitLength(TokenKind.comment, 2);
        return s.states.node(_comment, flags: 1);
      } else if (c == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return s.states.node(_string);
      } else if (c == _quote) {
        _character(0);
      } else if (TokenScanner.isDigit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (TokenScanner.isIdentifierStart(c)) {
        final opened = _name(declares);
        if (opened != null) {
          return opened;
        }
      } else if (c == _hash &&
          (next == _openBracket ||
              next == _bang && s.peek(2) == _openBracket)) {
        s.emit(
          TokenKind.annotation,
          s.endWhile(
            (unit) => TokenScanner.isIdentifierPart(unit) || unit == _colon,
            s.pos + (next == _bang ? 3 : 2),
          ),
        );
      } else if (c == _dollar && TokenScanner.isIdentifierStart(next)) {
        s.emit(
          TokenKind.variable,
          s.endWhile(TokenScanner.isIdentifierPart, s.pos + 1),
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

  /// Emits a name as what it is, as [declares] says when `fn` or the like
  /// is before it; or, when it prefixes a string, opens the string and
  /// returns its frame.
  LexStateNode? _name(TokenKind? declares) {
    final start = s.pos;
    final end = s.endWhile(TokenScanner.isIdentifierPart);
    final after = end < s.length ? s.unitAt(end) : -1;
    if (s.isWord(start, end, 'r') ||
        s.isWord(start, end, 'br') ||
        s.isWord(start, end, 'cr')) {
      final hashes = s.endWhile((unit) => unit == _hash, end) - end;
      if (s.peek(end - start + hashes) == _doubleQuote) {
        s.emitLength(TokenKind.string, end - start + hashes + 1);
        return s.states.node(_raw, flags: hashes);
      }
      if (s.isWord(start, end, 'r') &&
          hashes == 1 &&
          TokenScanner.isIdentifierStart(s.peek(2))) {
        // a raw identifier: r#type
        s.emit(
          TokenKind.plain,
          s.endWhile(TokenScanner.isIdentifierPart, end + 1),
        );
        return null;
      }
    }
    if ((s.isWord(start, end, 'b') || s.isWord(start, end, 'c')) &&
        after == _doubleQuote) {
      s.emitLength(TokenKind.string, 2);
      return s.states.node(_string);
    }
    if (s.isWord(start, end, 'b') && after == _quote) {
      _character(1);
      return null;
    }
    if (after == _bang && s.peek(end - start + 1) != _equals) {
      s.emit(TokenKind.function, end + 1);
      return null;
    }
    final member = s.peek(-1) == _dot && s.peek(-2) != _dot;
    final call = after == _openParen || _hasTurbofishCall(s, end);
    s.emit(switch (end - start) {
      _ when member => call ? TokenKind.function : _typeOrPlain(s, start, end),
      _ when s.hasWord(_keywords, start, end) => TokenKind.keyword,
      _ when declares != null => declares,
      _ when s.isWord(start, end, 'true') || s.isWord(start, end, 'false') =>
        TokenKind.constant,
      _ when s.hasWord(_types, start, end) => TokenKind.type,
      _ when call && !s.startsWithCapitalAt(start, end) => TokenKind.function,
      _ => _typeOrPlain(s, start, end),
    }, end);
    if (!member) {
      declared = s.isWord(start, end, 'fn')
          ? TokenKind.function
          : s.hasWord(_declaresType, start, end)
          ? TokenKind.type
          : null;
    }
    return null;
  }

  /// Emits what a quote [prefix] code units on starts: a character, its
  /// prefix (`b`) included, a lifetime or a label, or the quote alone.
  void _character(int prefix) {
    final open = s.pos + prefix;
    if (s.peek(prefix + 1) == _backslash) {
      s.emitLength(TokenKind.string, prefix + 1);
      final end = _escapeEnd(s);
      if (end < s.length && s.unitAt(end) == _quote) {
        s
          ..emit(TokenKind.escape, end)
          ..emitLength(TokenKind.string, 1);
      }
      return;
    }
    final length = _characterLength(s, open + 1);
    final close = open + 1 + length;
    if (length > 0 && close < s.length && s.unitAt(close) == _quote) {
      s.emit(TokenKind.string, close + 1);
    } else if (prefix == 0 && TokenScanner.isIdentifierStart(s.peek(1))) {
      s.emit(
        TokenKind.type,
        s.endWhile(TokenScanner.isIdentifierPart, open + 1),
      );
    } else {
      s.emitLength(TokenKind.plain, prefix + 1);
    }
  }

  /// Lexes the inside of the string of [frame] up to where it ends, and
  /// returns the frame lexing goes on in.
  LexStateNode? string(LexStateNode frame) {
    while (!s.atEnd) {
      s.emit(
        TokenKind.string,
        s.endWhile((unit) => unit != _doubleQuote && unit != _backslash),
      );
      if (s.current == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return null;
      }
      if (!s.atEnd) {
        s.emit(TokenKind.escape, _escapeEnd(s));
      }
    }
    return frame;
  }

  /// Lexes the inside of the raw string of [frame] up to a quote and as
  /// many hashes as opened it, and returns the frame lexing goes on in.
  LexStateNode? raw(LexStateNode frame) {
    for (var i = s.indexOf('"'); i >= 0; i = s.indexFrom('"', i + 1)) {
      final end = i + 1 + frame.flags;
      if (s.endWhile((unit) => unit == _hash, i + 1) >= end) {
        s.emit(TokenKind.string, end);
        return null;
      }
    }
    s.emitRest(TokenKind.string);
    return frame;
  }

  /// Lexes the block comment of [frame], counting the comments nested in
  /// it, and returns the frame lexing goes on in.
  LexStateNode? blockComment(LexStateNode frame) {
    var depth = frame.flags;
    var i = s.pos;
    while (i < s.length) {
      if (s.startsWithAt('/*', i)) {
        depth++;
        i += 2;
      } else if (s.startsWithAt('*/', i)) {
        depth--;
        i += 2;
        if (depth == 0) {
          s.emit(TokenKind.comment, i);
          return null;
        }
      } else {
        i++;
      }
    }
    s.emit(TokenKind.comment, i);
    return frame.withFlags(depth);
  }
}

/// The length of the character at [i] of the line: 2 for a surrogate pair,
/// 0 at the end of the line or at a quote.
int _characterLength(TokenScanner s, int i) {
  if (i >= s.length || s.unitAt(i) == _quote) {
    return 0;
  }
  final unit = s.unitAt(i);
  return unit >= 0xD800 && unit < 0xDC00 && i + 1 < s.length ? 2 : 1;
}

/// The end of the escape sequence at [s]'s position: `\xHH`, `\u{H…}`, or
/// a backslash and the character after it.
int _escapeEnd(TokenScanner s) {
  final start = s.pos + 1;
  switch (s.peek(1)) {
    case -1:
      return start;
    case 0x78: // x
      final end = s.endWhile(TokenScanner.isHexDigit, start + 1);
      return end - start - 1 > 2 ? start + 3 : end;
    case 0x75 when s.peek(2) == _openBrace: // u{
      var count = 0;
      var value = 0;
      var i = start + 2;
      while (i < s.length) {
        final u = s.unitAt(i);
        if (u == 0x5F) {
          i++;
        } else if (TokenScanner.isHexDigit(u)) {
          count++;
          if (count > 6) {
            break;
          }
          final d = u <= 0x39 ? u - 0x30 : (u & 0xDF) - 0x37;
          value = (value << 4) | d;
          i++;
        } else {
          break;
        }
      }
      if (count >= 1 &&
          count <= 6 &&
          value <= 0x10FFFF &&
          i < s.length &&
          s.unitAt(i) == 0x7D) {
        return i + 1;
      }
      return start + 1;
  }
  return s.characterEnd(start);
}

bool _hasTurbofishCall(TokenScanner s, int end) {
  if (!s.startsWithAt('::<', end)) {
    return false;
  }
  var depth = 0;
  final limit = end + _lookahead < s.length ? end + _lookahead : s.length;
  for (var i = end + 2; i < limit; i++) {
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

TokenKind _typeOrPlain(TokenScanner s, int start, int end) =>
    s.startsWithCapitalAt(start, end) ? TokenKind.type : TokenKind.plain;

bool _isOperator(int unit) => switch (unit) {
  0x21 || 0x25 || 0x26 || 0x2A || 0x2B || 0x2D || 0x2F => true, // ! % & * + - /
  0x3C || 0x3D || 0x3E || 0x3F || 0x40 || 0x5E || 0x7C => true, // < = > ? @ ^ |
  0x7E => true, // ~
  _ => false,
};

bool _isPunctuation(int unit) => switch (unit) {
  0x28 || 0x29 || 0x2C || 0x2E || 0x3A || 0x3B => true, // ( ) , . : ;
  0x5B || 0x5D || 0x7B || 0x7D => true, // [ ] { }
  _ => false,
};

const _slash = 0x2F;
const _star = 0x2A;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _backslash = 0x5C;
const _dollar = 0x24;
const _dot = 0x2E;
const _hash = 0x23;
const _bang = 0x21;
const _colon = 0x3A;
const _equals = 0x3D;
const _openParen = 0x28;
const _openBracket = 0x5B;
const _openBrace = 0x7B;

/// How far a name looks ahead for the close of its type arguments: a call
/// with generics is told from a comparison within this, so a line of
/// unclosed `<` is scanned once a name, not once a name and all the rest.
const _lookahead = 128;
