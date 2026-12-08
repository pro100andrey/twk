/// Go's module files.
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import '../word_set.dart';

/// `go.mod`, `go.work` and `go.sum`: directives (`module`, `require`,
/// `replace` …) at the start of a line, module paths, versions (`v1.2.3`,
/// `go1.22.1`, `1.21`) as numbers, strings, `=>` and comments. A `(` opens a
/// block of lines whose first word is a path, not a directive, to its `)`;
/// the block goes on across lines. In a `go.sum` line, a path, a version
/// and a hash, the versions are drawn and the hash is plain.
const gomodLanguage = Language(
  name: 'gomod',
  aliases: ['go.mod', 'go.work', 'go.sum'],
  fileNames: ['go.mod', 'go.work', 'go.sum'],
  lexer: _GomodLexer(),
);

// The one mode of the frames of the state: a block of lines in parentheses.
const _block = 0;

const _slash = 0x2F;
const _openParen = 0x28;
const _closeParen = 0x29;
const _comma = 0x2C;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
const _equals = 0x3D;
const _greater = 0x3E;
const _doubleQuote = 0x22;
const _backtick = 0x60;
const _backslash = 0x5C;
const _v = 0x76;
const _g = 0x67;
const _o = 0x6F;

final _directives = WordSet.split(
  'exclude go godebug ignore module replace require retract toolchain use',
);

final class _GomodLexer extends Lexer {
  const _GomodLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    final line = s.line;
    var block = s.states[state]?.mode == _block;
    var first = true;
    while (!s.atEnd) {
      final c = s.current;
      if (TokenScanner.isBlank(c) ||
          c == _comma ||
          c == _openBracket ||
          c == _closeBracket) {
        s.emitLength(TokenKind.plain, 1);
      } else if (c == _openParen) {
        block = true;
        first = false;
        s.emitLength(TokenKind.plain, 1);
      } else if (c == _closeParen) {
        block = false;
        s.emitLength(TokenKind.plain, 1);
      } else if (c == _slash && s.peek(1) == _slash) {
        s.emitRest(TokenKind.comment);
      } else if (c == _doubleQuote || c == _backtick) {
        var i = s.pos + 1;
        while (i < line.length && line.codeUnitAt(i) != c) {
          i += c == _doubleQuote && line.codeUnitAt(i) == _backslash ? 2 : 1;
        }
        s.emit(TokenKind.string, i < line.length ? i + 1 : line.length);
        first = false;
      } else if (c == _equals && s.peek(1) == _greater) {
        s.emitLength(TokenKind.punctuation, 2);
        first = false;
      } else {
        final start = s.pos;
        final end = s.endWhile(_inWord);
        final length = end - start;
        if (first &&
            !block &&
            length <= 9 &&
            _directives.has(line, start, end)) {
          s.emit(TokenKind.keyword, end);
        } else if (_isVersion(line, start, end)) {
          s.emit(TokenKind.number, end);
        } else {
          s.emit(TokenKind.plain, end);
        }
        first = false;
      }
    }
    return block ? s.states.state(_block) : StateId.root;
  }

  static bool _inWord(int c) =>
      !(TokenScanner.isBlank(c) ||
          c == _openParen ||
          c == _closeParen ||
          c == _comma ||
          c == _doubleQuote ||
          c == _backtick ||
          c == _openBracket ||
          c == _closeBracket);

  /// `1.21`, `v1.2.3-pre`, and the `go1.22.1` of a `toolchain` line.
  static bool _isVersion(String line, int from, int to) {
    final head = line.codeUnitAt(from);
    final length = to - from;
    final second = from + 1 < to ? line.codeUnitAt(from + 1) : -1;
    return TokenScanner.isDigit(head) ||
        head == _v && length > 1 && TokenScanner.isDigit(second) ||
        head == _g &&
            length > 2 &&
            second == _o &&
            TokenScanner.isDigit(line.codeUnitAt(from + 2));
  }
}
