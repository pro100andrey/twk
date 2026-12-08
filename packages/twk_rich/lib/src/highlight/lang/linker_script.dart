/// GNU ld linker scripts.
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import '../word_set.dart';

/// GNU ld linker scripts: the commands, section and program header
/// keywords and built-in functions of the language, the names `MEMORY` and
/// `SECTIONS` define at the start of a statement as keys, `ORIGIN` and
/// `LENGTH` and their short forms in a `MEMORY` entry, numbers, strings,
/// operators, and `/* */` comments, which go on across lines.
const linkerScriptLanguage = Language(
  name: 'ld',
  aliases: ['lds', 'linker-script', 'linkerscript'],
  extensions: ['ld', 'lds'],
  lexer: _LinkerScriptLexer(),
);

// The one mode of the frames of the state: a comment that goes on.
const _comment = 0;

const _slash = 0x2F;
const _star = 0x2A;
const _quote = 0x22;
const _dollar = 0x24;
const _dot = 0x2E;
const _colon = 0x3A;
const _comma = 0x2C;
const _equals = 0x3D;
const _semicolon = 0x3B;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;

const _discard = '/DISCARD/';

final _keywords = WordSet([
  'ENTRY',
  'INCLUDE',
  'INPUT',
  'GROUP',
  'AS_NEEDED',
  'OUTPUT',
  'SEARCH_DIR',
  'STARTUP',
  'OUTPUT_FORMAT',
  'OUTPUT_ARCH',
  'TARGET',
  'REGION_ALIAS',
  'ASSERT',
  'EXTERN',
  'FORCE_COMMON_ALLOCATION',
  'INHIBIT_COMMON_ALLOCATION',
  'FORCE_GROUP_ALLOCATION',
  'INSERT',
  'AFTER',
  'BEFORE',
  'NOCROSSREFS',
  'NOCROSSREFS_TO',
  'LD_FEATURE',
  'MEMORY',
  'SECTIONS',
  'PHDRS',
  'VERSION',
  'OVERLAY',
  'HIDDEN',
  'PROVIDE',
  'PROVIDE_HIDDEN',
  'KEEP',
  'SORT',
  'SORT_BY_NAME',
  'SORT_BY_ALIGNMENT',
  'SORT_BY_INIT_PRIORITY',
  'SORT_NONE',
  'REVERSE',
  'EXCLUDE_FILE',
  'INPUT_SECTION_FLAGS',
  'COMMON',
  'CREATE_OBJECT_SYMBOLS',
  'CONSTRUCTORS',
  'FILL',
  'BYTE',
  'SHORT',
  'LONG',
  'QUAD',
  'SQUAD',
  'ASCII',
  'ASCIZ',
  'LINKER_VERSION',
  'SUBALIGN',
  'ONLY_IF_RO',
  'ONLY_IF_RW',
  'AT',
  'NOLOAD',
  'DSECT',
  'COPY',
  'INFO',
  'READONLY',
  'TYPE',
  'FILEHDR',
  'FLAGS',
  'PT_NULL',
  'PT_LOAD',
  'PT_DYNAMIC',
  'PT_INTERP',
  'PT_NOTE',
  'PT_SHLIB',
  'PT_PHDR',
  'PT_TLS',
  'ABSOLUTE',
  'ADDR',
  'ALIGN',
  'ALIGNOF',
  'BLOCK',
  'DATA_SEGMENT_ALIGN',
  'DATA_SEGMENT_END',
  'DATA_SEGMENT_RELRO_END',
  'DEFINED',
  'LENGTH',
  'LOADADDR',
  'LOG2CEIL',
  'MAX',
  'MIN',
  'NEXT',
  'ORIGIN',
  'SEGMENT_START',
  'SIZEOF',
  'SIZEOF_HEADERS',
  'CONSTANT',
  'MAXPAGESIZE',
  'COMMONPAGESIZE',
]);

final _memoryAttributes = WordSet.split('org o len l');

final class _LinkerScriptLexer extends Lexer {
  const _LinkerScriptLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    if (s.states[state]?.mode == _comment && !_closeComment(s)) {
      return state;
    }
    // whether the next token opens a statement: at the start of a line,
    // and after `{`, `}` and `;`; MEMORY and SECTIONS end theirs at a
    // line's end as often as at `;`
    var opens = true;
    // the last character of the token before, for MEMORY's attributes
    var before = -1;
    final line = s.line;
    while (!s.atEnd) {
      final c = s.current;
      if (c == _slash && s.peek(1) == _star) {
        s.emitLength(TokenKind.comment, 2);
        if (!_closeComment(s)) {
          return s.states.state(_comment);
        }
        continue;
      }
      if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
        continue;
      }
      final opened = opens;
      final after = before;
      opens = c == _openBrace || c == _closeBrace || c == _semicolon;
      before = c;
      if (c == _quote) {
        final close = line.indexOf('"', s.pos + 1);
        s.emit(TokenKind.string, close < 0 ? line.length : close + 1);
      } else if (TokenScanner.isDigit(c)) {
        s.emit(TokenKind.number, s.endWhile(TokenScanner.isIdentifierPart));
      } else if (c == _slash && s.startsWith(_discard)) {
        s.emitLength(TokenKind.keyword, _discard.length);
      } else if (TokenScanner.isIdentifierStart(c) ||
          c == _dot ||
          c == _dollar) {
        final start = s.pos;
        final end = s.endWhile(_isNameChar);
        if (_keywords.has(line, start, end) ||
            (after == _colon || after == _comma) &&
                _memoryAttributes.has(line, start, end) &&
                _assigned(line, end)) {
          s.emit(TokenKind.keyword, end);
        } else if (opened &&
            // `.`, the location counter, is assigned, never defined
            !(end - start == 1 && c == _dot) &&
            _defines(line, end)) {
          s.emit(TokenKind.key, end);
        } else {
          s.emit(TokenKind.plain, end);
        }
      } else if (_isOperator(c)) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return StateId.root;
  }

  /// Emits the rest of a comment that goes on, to its `*/`; whether it
  /// ends on the line.
  bool _closeComment(TokenScanner s) {
    final close = s.indexOf('*/');
    s.emit(TokenKind.comment, close < 0 ? s.line.length : close + 2);
    return close >= 0;
  }

  static bool _isNameChar(int c) =>
      TokenScanner.isIdentifierPart(c) || c == _dot || c == _dollar;

  static bool _isOperator(int c) => switch (c) {
    0x3D || 0x2B || 0x2D || 0x2A || 0x2F || 0x25 || 0x3C || 0x3E => true,
    0x21 || 0x26 || 0x7C || 0x5E || 0x7E || 0x3F || 0x3A => true,
    _ => false,
  };

  /// Whether a `:` comes on the line before an `=`, `;` or brace: the name
  /// before [from] is a section or a symbol the statement defines.
  static bool _defines(String line, int from) {
    for (var j = from; j < line.length; j++) {
      final c = line.codeUnitAt(j);
      if (c == _colon) {
        return true;
      }
      if (c == _equals ||
          c == _semicolon ||
          c == _openBrace ||
          c == _closeBrace) {
        return false;
      }
    }
    return false;
  }

  /// Whether an `=` that is not `==` follows the blanks at [from].
  static bool _assigned(String line, int from) {
    var j = from;
    while (j < line.length && TokenScanner.isBlank(line.codeUnitAt(j))) {
      j++;
    }
    return j < line.length &&
        line.codeUnitAt(j) == _equals &&
        (j + 1 >= line.length || line.codeUnitAt(j + 1) != _equals);
  }
}
