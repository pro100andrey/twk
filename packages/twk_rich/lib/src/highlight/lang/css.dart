/// CSS.
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import '../word_set.dart';

/// CSS: selectors, at-rules, properties and their values (numbers with
/// their units, colors, strings, `url(…)`, functions, `!important`),
/// custom properties and comments. Blocks nest as deep as the source
/// does, and rules inside rules (`@media`, nesting) are told from
/// declarations; comments and blocks go on across lines, and so does a
/// value that goes on past its line.
///
/// A name in a block is a property when a `:` follows it and what follows
/// that is not a selector (a `{` before the next `;` or `}`).
const cssLanguage = Language(
  name: 'css',
  extensions: ['css'],
  lexer: CssLexer(),
);

/// The lexer of [cssLanguage], and of the declarations of a `style`
/// attribute when [declarations]: what a block holds, with no block
/// around it.
final class CssLexer extends Lexer {
  /// A lexer of style sheets, or of a block's declarations when
  /// [declarations] is true.
  const CssLexer({this.declarations = false});

  /// Whether the source is the inside of a block, a `style` attribute.
  final bool declarations;

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    final line = _Line(s, declarations ? 1 : 0);
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => line.comment(frame!),
        _value => line.value(frame!),
        _ => line.statement(frame),
      };
    }
    return s.states.idOf(frame);
  }
}

// The modes of the frames of the state: a block comment; a block, its
// flags how deep it nests; the value of a declaration, which a `;` or
// the `}` of its block ends.
const _comment = 0;
const _block = 1;
const _value = 2;

/// A line being lexed.
final class _Line {
  _Line(this.s, this.base);

  final TokenScanner s;

  /// How deep a block is where the source starts: 1 for declarations.
  final int base;

  // where the first `{`, `;` or `}` was last looked for from (-1 before
  // the first look) and where it was found (-1 for none)
  var _stopFrom = -1;
  var _stop = -1;

  /// Lexes the comment of [frame] up to its end or the end of the line.
  LexStateNode? comment(LexStateNode frame) {
    final close = s.indexOf('*/');
    s.emit(TokenKind.comment, close < 0 ? s.line.length : close + 2);
    return close < 0 ? frame : frame.parent;
  }

  int _depth(LexStateNode? frame) => frame?.flags ?? base;

  LexStateNode? _blockAt(int depth) =>
      depth <= base ? null : s.states.node(_block, flags: depth);

  /// The position of the first `{`, `;` or `}` from [from]; -1 when there
  /// is none. [from] only increases, so a scan that found a stop (or none)
  /// serves the positions up to it, and each part of the line is scanned
  /// once.
  int _nextStop(int from) {
    if (_stopFrom >= 0 && from >= _stopFrom && (_stop < 0 || from <= _stop)) {
      return _stop;
    }
    final line = s.line;
    var i = from;
    while (i < line.length) {
      final c = line.codeUnitAt(i);
      if (c == _openBrace || c == _semicolon || c == _closeBrace) {
        break;
      }
      i++;
    }
    _stopFrom = from;
    return _stop = i < line.length ? i : -1;
  }

  /// Lexes where a statement starts, in the block of [frame] (the top of
  /// the source when null): selectors, at-rules and declarations, up to
  /// where a comment or a value opens, and returns the frame lexing goes
  /// on in.
  LexStateNode? statement(LexStateNode? frame) {
    var current = frame;
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      final depth = _depth(current);
      if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
      } else if (c == _slash && next == _star) {
        s.emitLength(TokenKind.comment, 2);
        return s.states.node(_comment, parent: current);
      } else if (c == _openBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        current = _blockAt(depth + 1);
      } else if (c == _closeBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        if (depth > base) {
          current = _blockAt(depth - 1);
        }
      } else if (c == _semicolon || c == _comma) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == _at) {
        s.emit(
          TokenKind.keyword,
          s.endWhile(
            (unit) => TokenScanner.isIdentifierPart(unit) || unit == _minus,
            s.pos + 1,
          ),
        );
      } else if (depth > 0) {
        final property = _property();
        if (property > 0) {
          s.emit(TokenKind.property, property);
          _skipBlanks();
          s.emitLength(TokenKind.punctuation, 1); // the colon
          return s.states.node(_value, parent: current);
        }
        _selector();
      } else {
        _selector();
      }
    }
    return current;
  }

  void _skipBlanks() {
    final end = s.endWhile(TokenScanner.isBlank);
    s.emit(TokenKind.plain, end);
  }

  /// The end of the property name at [s]'s position when a declaration
  /// starts here: a name, then a `:` that a selector does not make; 0
  /// when it does not.
  int _property() {
    final start = s.pos;
    final line = s.line;
    final nameEnd = s.endWhile(_isNamePart);
    if (nameEnd == start) {
      return 0;
    }
    var i = nameEnd;
    while (i < line.length && TokenScanner.isBlank(line.codeUnitAt(i))) {
      i++;
    }
    if (i >= line.length || line.codeUnitAt(i) != _colon) {
      return 0;
    }
    // `a::before`, `a:hover {`: a selector
    final after = i + 1 < line.length ? line.codeUnitAt(i + 1) : -1;
    if (after == _colon) {
      return 0;
    }
    final stop = _nextStop(i + 1);
    if (stop >= 0) {
      return line.codeUnitAt(stop) == _openBrace ? 0 : nameEnd;
    }
    // the line ends first: a declaration if it is written as one
    final custom = line.startsWith('--', start);
    return custom || after == -1 || TokenScanner.isBlank(after) ? nameEnd : 0;
  }

  /// Lexes selector text from [s]'s position to the next blank, bracket
  /// or other mark, one piece.
  void _selector() {
    final c = s.current;
    if (c == _quote || c == _doubleQuote) {
      _string();
    } else if (c == _openBracket) {
      s.emitLength(TokenKind.punctuation, 1);
      final name = s.endWhile(_isNamePart);
      s.emit(TokenKind.attribute, name);
      final end = s.endWhile((u) => u != _closeBracket && u != _quote);
      s.emit(TokenKind.operator, end);
      if (!s.atEnd && s.current != _closeBracket) {
        _string();
      }
    } else if (c == _closeBracket || c == _openParen || c == _closeParen) {
      s.emitLength(TokenKind.punctuation, 1);
    } else if (c == _gt || c == _plus || c == _tilde) {
      s.emitLength(TokenKind.operator, 1);
    } else {
      var end = s.endWhile(_isSelectorPart);
      if (end == s.pos) {
        end = s.pos + 1;
      }
      s.emit(TokenKind.selector, end);
    }
  }

  /// Emits the string at [s]'s position: to its closing quote, or the
  /// end of the line.
  void _string() {
    final quote = s.current;
    final line = s.line;
    var i = s.pos + 1;
    while (i < line.length) {
      final c = line.codeUnitAt(i);
      if (c == _backslash) {
        i = s.characterEnd(i + 1);
      } else if (c == quote) {
        i++;
        break;
      } else {
        i++;
      }
    }
    s.emit(TokenKind.string, i > line.length ? line.length : i);
  }

  /// Lexes the value of the declaration [frame] opened, up to its `;`
  /// (which ends it), the `}` of its block (which does not) or the end of
  /// the line, and returns the frame lexing goes on in.
  LexStateNode? value(LexStateNode frame) {
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
      } else if (c == _slash && next == _star) {
        s.emitLength(TokenKind.comment, 2);
        return s.states.node(_comment, parent: frame);
      } else if (c == _semicolon) {
        s.emitLength(TokenKind.punctuation, 1);
        return frame.parent;
      } else if (c == _closeBrace || c == _openBrace) {
        return frame.parent;
      } else if (c == _quote || c == _doubleQuote) {
        _string();
      } else if (c == _hash && _isHexDigitRun()) {
        s.emit(TokenKind.constant, s.endWhile(_isNamePart, s.pos + 1));
      } else if (TokenScanner.isDigit(c) ||
          (c == _dot || c == _minus || c == _plus) &&
              (TokenScanner.isDigit(next) ||
                  next == _dot && TokenScanner.isDigit(s.peek(2)))) {
        _number();
      } else if (c == _bang) {
        final end = s.endWhile(_isNamePart, s.pos + 1);
        s.emit(TokenKind.keyword, end);
      } else if (_isNameStart(c)) {
        _name();
      } else if (c == _slash ||
          c == _comma ||
          c == _star ||
          c == _plus ||
          c == _minus) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c == _openParen ||
          c == _closeParen ||
          c == _colon ||
          c == _openBracket ||
          c == _closeBracket) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return frame;
  }

  bool _isHexDigitRun() => TokenScanner.isHexDigit(s.peek(1));

  /// Emits the number at [s]'s position with its unit (`10px`, `50%`).
  void _number() {
    final start = s.pos;
    var i = start;
    final line = s.line;
    if (line.codeUnitAt(i) == _plus || line.codeUnitAt(i) == _minus) {
      i++;
    }
    final digits = s.endWhile(
      (u) => TokenScanner.isDigit(u) || u == _dot,
      i,
    );
    i = digits;
    if (i < line.length &&
        (line.codeUnitAt(i) | 0x20) == 0x65 &&
        i + 1 < line.length &&
        (TokenScanner.isDigit(line.codeUnitAt(i + 1)) ||
            (line.codeUnitAt(i + 1) == _minus ||
                    line.codeUnitAt(i + 1) == _plus) &&
                i + 2 < line.length &&
                TokenScanner.isDigit(line.codeUnitAt(i + 2)))) {
      i = s.endWhile(TokenScanner.isDigit, i + 2);
    }
    i = s.endWhile(TokenScanner.isIdentifierPart, i);
    if (i < line.length && line.codeUnitAt(i) == _percent) {
      i++;
    }
    s.emit(TokenKind.number, i);
  }

  /// Emits the name at [s]'s position: a function when a `(` follows, a
  /// custom property reference (`--x`), `url(` and what it holds
  /// included, else plain.
  void _name() {
    final line = s.line;
    final start = s.pos;
    final end = s.endWhile(_isNamePart);
    final isCall = end < line.length && line.codeUnitAt(end) == _openParen;
    if (isCall && wordIs(line, start, end, 'url')) {
      _url(end);
    } else if (isCall) {
      s.emit(TokenKind.function, end);
    } else if (end - start > 2 && line.startsWith('--', start)) {
      s.emit(TokenKind.variable, end);
    } else {
      s.emit(TokenKind.plain, end);
    }
  }

  /// Emits `url(`, then, when what is in it is not quoted, it as a
  /// string up to the `)`.
  void _url(int nameEnd) {
    final line = s.line;
    s
      ..emit(TokenKind.function, nameEnd)
      ..emitLength(TokenKind.punctuation, 1);
    var i = s.endWhile(TokenScanner.isBlank);
    s.emit(TokenKind.plain, i);
    if (i >= line.length) {
      return;
    }
    final c = line.codeUnitAt(i);
    if (c == _quote || c == _doubleQuote) {
      return;
    }
    i = s.endWhile((u) => u != _closeParen && !TokenScanner.isBlank(u));
    s.emit(TokenKind.string, i);
  }
}

bool _isNameStart(int unit) =>
    TokenScanner.isIdentifierStart(unit) || unit == _minus;

bool _isNamePart(int unit) =>
    TokenScanner.isIdentifierPart(unit) || unit == _minus;

/// Whether [unit] goes on a piece of a selector: names and the marks that
/// make them classes, ids, pseudo-classes and the like.
bool _isSelectorPart(int unit) =>
    _isNamePart(unit) ||
    unit == _dot ||
    unit == _hash ||
    unit == _colon ||
    unit == _star ||
    unit == _percent ||
    unit == _backslash ||
    unit == _amp;

const _slash = 0x2F;
const _star = 0x2A;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _backslash = 0x5C;
const _dot = 0x2E;
const _at = 0x40;
const _hash = 0x23;
const _openParen = 0x28;
const _closeParen = 0x29;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
const _semicolon = 0x3B;
const _colon = 0x3A;
const _comma = 0x2C;
const _minus = 0x2D;
const _plus = 0x2B;
const _gt = 0x3E;
const _tilde = 0x7E;
const _bang = 0x21;
const _percent = 0x25;
const _amp = 0x26;
