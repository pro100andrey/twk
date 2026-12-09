/// Assembly.
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import '../word_set.dart';

/// Assembly of GNU as, NASM and the ARM and RISC-V assemblers: labels
/// (`main:`, `.L1:`), directives (`.text`, `.globl`) as macros, the
/// mnemonic that starts a statement as a keyword, registers (`%rax`, `r0`,
/// `x30`, `a0`, `xmm1`), numbers (`$0x10`, `#-1`, `0FFh`, `1b`), strings and
/// characters, and comments: `;`, `//`, `@` after a blank, `#` where a
/// comment can start (at the start of a line or before a blank; an ARM
/// `#imm` is a number), and block comments `/* */`, which go on across
/// lines.
const assemblyLanguage = Language(
  name: 'assembly',
  aliases: ['asm', 's', 'gas', 'nasm', 'masm', 'armasm', 'x86asm', 'arm'],
  extensions: ['s', 'asm'],
  lexer: _AssemblyLexer(),
);

const _inComment = 1;

final _registers = WordSet.split(
  'rax rbx rcx rdx rsi rdi rbp rsp rip eax ebx ecx edx esi edi ebp esp eip '
  'ax bx cx dx si di bp sp ip al ah bl bh cl ch dl dh sil dil bpl spl cs ds '
  'es fs gs ss eflags rflags cr0 cr2 cr3 cr4 lr pc fp xzr wzr cpsr spsr '
  'zero ra gp tp',
);

final _constants = WordSet.split(
  'byte word dword qword tword ptr offset '
  'short near far rel',
);

final class _AssemblyLexer extends Lexer {
  const _AssemblyLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    if (!state.isRoot && !_closeComment(s)) {
      return state;
    }
    var statement = true; // a mnemonic may start here
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
      } else if (c == _semicolon ||
          c == _slash && next == _slash ||
          c == _at && _afterBlank(s) && _commentAt(next)) {
        s.emitRest(TokenKind.comment);
      } else if (c == _hash && _startsComment(s)) {
        s.emitRest(TokenKind.comment);
      } else if (c == _slash && next == _star) {
        s.emitLength(TokenKind.comment, 2);
        if (!_closeComment(s)) {
          return s.states.state(_inComment);
        }
      } else if (c == _doubleQuote || c == _quote) {
        _string(s, c);
      } else if (c == _dot && TokenScanner.isIdentifierStart(next)) {
        final end = s.endWhile(_isSymbolPart);
        if (s.startsWithAt(':', end)) {
          s.emit(TokenKind.function, end + 1); // `.L1:`
        } else {
          s.emit(TokenKind.macro, end);
          statement = false;
        }
      } else if (c == 0x25 && TokenScanner.isIdentifierStart(next)) {
        s.emit(
          TokenKind.variable,
          s.endWhile(TokenScanner.isIdentifierPart, s.pos + 1),
        );
        statement = false;
      } else if ((c == _dollar || c == _hash) && _startsNumber(s, s.pos + 1)) {
        s.emit(TokenKind.number, _immediateEnd(s));
        statement = false;
      } else if (TokenScanner.isDigit(c)) {
        final end = s.numberEnd();
        // `1:` is a label, `1b` and `1f` refer to one
        if (s.startsWithAt(':', end)) {
          s.emit(TokenKind.function, end + 1);
        } else {
          s.emit(TokenKind.number, end);
          statement = false;
        }
      } else if (_isSymbolStart(c)) {
        statement = _name(s, statement);
      } else if (c == _at) {
        // `@function`, `@PLT`: what a symbol is, not a comment
        s.emit(
          TokenKind.annotation,
          s.endWhile(TokenScanner.isIdentifierPart, s.pos + 1),
        );
      } else if (c == 0x2C) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == 0x28 ||
          c == 0x29 ||
          c == 0x5B ||
          c == 0x5D ||
          c == 0x7B ||
          c == 0x7D ||
          c == 0x3A) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == 0x2B ||
          c == 0x2D ||
          c == 0x2A ||
          c == 0x2F ||
          c == 0x3D ||
          c == 0x7C ||
          c == 0x26 ||
          c == 0x5E ||
          c == 0x7E ||
          c == 0x21 ||
          c == 0x3C ||
          c == 0x3E ||
          c == 0x25) {
        s.emitLength(TokenKind.operator, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return StateId.root;
  }

  /// Emits a name: a label before its colon, else a mnemonic where a
  /// statement starts, a register or a symbol. Returns whether a mnemonic
  /// may still start the statement (after a label).
  bool _name(TokenScanner s, bool statement) {
    final start = s.pos;
    final end = s.endWhile(_isSymbolPart);
    if (s.startsWithAt(':', end) && !s.startsWithAt('::', end)) {
      s.emit(TokenKind.function, end + 1);
      return true;
    }
    final TokenKind kind;
    if (statement) {
      kind = TokenKind.keyword;
    } else if (s.hasWord(_registers, start, end) ||
        _isNumbered(s, start, end)) {
      kind = TokenKind.variable;
    } else if (s.hasWord(_constants, start, end)) {
      kind = TokenKind.type;
    } else {
      kind = TokenKind.plain;
    }
    s.emit(kind, end);
    return false;
  }

  /// Emits the string or character at [s]'s position, which ends with its
  /// line.
  void _string(TokenScanner s, int quote) {
    s.emitLength(TokenKind.string, 1);
    while (!s.atEnd) {
      s.emit(
        TokenKind.string,
        s.endWhile((u) => u != quote && u != _backslash),
      );
      if (s.current == quote) {
        s.emitLength(TokenKind.string, 1);
        return;
      }
      if (!s.atEnd) {
        s.emit(TokenKind.escape, s.characterEnd(s.pos + 1));
      }
    }
  }

  /// Whether a `#` at [s]'s position starts a comment: at the start of the
  /// line, or before a blank or the end, never as an ARM immediate.
  bool _startsComment(TokenScanner s) {
    if (s.endWhile(TokenScanner.isBlank, 0) == s.pos) {
      return true;
    }
    final next = s.peek(1);
    return next == -1 || TokenScanner.isBlank(next) || next == _hash;
  }

  /// Whether the `@` before [next] starts a comment of an ARM assembler:
  /// a blank or the end follows.
  static bool _commentAt(int next) =>
      next == -1 || TokenScanner.isBlank(next) || next == _at;

  static bool _afterBlank(TokenScanner s) {
    final before = s.peek(-1);
    return before == -1 || TokenScanner.isBlank(before);
  }

  static bool _startsNumber(TokenScanner s, int at) {
    var i = at;
    if (i < s.length && (s.unitAt(i) == 0x2D || s.unitAt(i) == 0x2B)) {
      i++;
    }
    return i < s.length && TokenScanner.isDigit(s.unitAt(i));
  }

  /// The end of `$0x10`, `#-1`: the prefix, a sign, and a number.
  int _immediateEnd(TokenScanner s) {
    var i = s.pos + 1;
    if (s.unitAt(i) == 0x2D || s.unitAt(i) == 0x2B) {
      i++;
    }
    return s.endWhile(TokenScanner.isIdentifierPart, i);
  }

  /// Whether `[from, to)` is `r0` to `r31`, `x5`, `w1`, `xmm7`, `q2`, `a0`,
  /// `t3`: a letter or three and a number up to 31 (or 63).
  static bool _isNumbered(TokenScanner s, int from, int to) {
    var i = from;
    while (i < to && !TokenScanner.isDigit(s.unitAt(i))) {
      i++;
    }
    final letters = i - from;
    if (letters == 0 || letters > 3 || to - i > 2 || i == to) {
      return false;
    }
    final prefix = s.substring(from, i).toLowerCase();
    if (!const {
      'r', 'x', 'w', 'v', 'q', 'd', 's', 'b', 'h', 'a', 't', 'f', 'xmm', //
      'ymm', 'zmm', 'mm', 'st', 'k', 'cr',
    }.contains(prefix)) {
      return false;
    }
    for (var j = i; j < to; j++) {
      if (!TokenScanner.isDigit(s.unitAt(j))) {
        // `r8d`, `r8w`, `r8b` of x86-64
        return prefix == 'r' && j == to - 1 && _isDwb(s.unitAt(j));
      }
    }
    return true;
  }
}

bool _closeComment(TokenScanner s) {
  final close = s.indexOf('*/');
  s.emit(TokenKind.comment, close < 0 ? s.length : close + 2);
  return close >= 0;
}

bool _isSymbolStart(int u) => TokenScanner.isIdentifierStart(u);

bool _isSymbolPart(int u) =>
    TokenScanner.isIdentifierPart(u) || u == _dot || u == _dollar;

const _semicolon = 0x3B;
const _slash = 0x2F;
const _star = 0x2A;
const _at = 0x40;
const _hash = 0x23;
const _dollar = 0x24;
const _dot = 0x2E;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _backslash = 0x5C;

/// Whether [unit] is `d`, `w` or `b`, the size suffix of `r8d`.
bool _isDwb(int unit) => unit == 0x64 || unit == 0x77 || unit == 0x62;
