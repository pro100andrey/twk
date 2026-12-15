/// JSON.
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import '../word_set.dart';

/// JSON: keys apart from other strings, escapes, numbers, `true`, `false`
/// and `null`, and the comments of JSON with comments (`//`, and `/* */`
/// across lines). A string ends with its line; a key is a string a `:`
/// follows on its line.
const jsonLanguage = Language(
  name: 'json',
  aliases: ['jsonc'],
  extensions: ['json', 'jsonc', 'geojson'],
  fileNames: ['.babelrc'],
  lexer: _JsonLexer(),
);

/// The state of a line that ends inside a block comment.
const _inComment = 1;

final _constants = WordSet.split('true false null');

final _number = RegExp(r'-?\d+(\.\d+)?([eE][+-]?\d+)?');

final class _JsonLexer extends Lexer {
  const _JsonLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var inComment = !state.isRoot;
    while (!s.atEnd) {
      final c = s.current;
      if (inComment) {
        final close = s.indexOf('*/');
        s.emit(TokenKind.comment, close < 0 ? s.length : close + 2);
        inComment = close < 0;
      } else if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
      } else if (c == _quote) {
        _string(s);
      } else if (c == _minus || TokenScanner.isDigit(c)) {
        final end = s.match(_number);
        s.emit(TokenKind.number, end < 0 ? s.pos : end);
        s.emitLength(TokenKind.plain, end < 0 ? 1 : 0);
      } else if (TokenScanner.isIdentifierStart(c)) {
        final end = s.endWhile(TokenScanner.isIdentifierPart);
        s.emit(
          s.hasWord(_constants, s.pos, end)
              ? TokenKind.constant
              : TokenKind.plain,
          end,
        );
      } else if (c == _slash && s.peek(1) == _slash) {
        s.emitRest(TokenKind.comment);
      } else if (c == _slash && s.peek(1) == _star) {
        s.emitLength(TokenKind.comment, 2);
        inComment = true;
      } else if (_isPunctuation(c)) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return inComment ? s.states.state(_inComment) : StateId.root;
  }

  /// Emits the string at [s]'s position, as a key when a `:` follows it.
  void _string(TokenScanner s) {
    var end = s.pos + 1;
    while (end < s.length && s.unitAt(end) != _quote) {
      end += s.unitAt(end) == _backslash ? 2 : 1;
    }
    end = end < s.length ? end + 1 : s.length;
    final after = s.endWhile(TokenScanner.isBlank, end);
    final kind = after < s.length && s.unitAt(after) == _colon
        ? TokenKind.key
        : TokenKind.string;
    while (s.pos < end) {
      // the next backslash within the string only: a search of the line
      // would run to its end for each string that has none
      var escape = s.pos;
      while (escape < end && s.unitAt(escape) != _backslash) {
        escape++;
      }
      if (escape >= end) {
        s.emit(kind, end);
      } else {
        s.emit(kind, escape);
        final after =
            s.peek(1) == _u && escape + 6 <= end && _isHex4(s, escape + 2)
            ? escape + 6
            : s.characterEnd(escape + 1);
        s.emit(TokenKind.escape, after > end ? end : after);
      }
    }
  }
}

bool _isHex4(TokenScanner s, int from) =>
    TokenScanner.isHexDigit(s.unitAt(from)) &&
    TokenScanner.isHexDigit(s.unitAt(from + 1)) &&
    TokenScanner.isHexDigit(s.unitAt(from + 2)) &&
    TokenScanner.isHexDigit(s.unitAt(from + 3));

const _quote = 0x22;
const _backslash = 0x5C;
const _slash = 0x2F;
const _star = 0x2A;
const _minus = 0x2D;
const _colon = 0x3A;
const _u = 0x75;

/// Whether [unit] is one of `{}[],:`.
bool _isPunctuation(int unit) => switch (unit) {
  0x7B || 0x7D || 0x5B || 0x5D || 0x2C || 0x3A => true,
  _ => false,
};
