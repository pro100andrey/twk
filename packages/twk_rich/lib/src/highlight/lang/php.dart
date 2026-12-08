/// PHP, with the text around its code.
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import '../word_set.dart';
import 'html.dart';

/// PHP, in the HTML (or any text) a file starts with: what is outside
/// `<?php ... ?>`, `<?= ... ?>` and `<?`, is HTML, handed to the HTML
/// lexer, which goes on where it was when the code ends, so a PHP block
/// may stand in a tag or an attribute. In the code: keywords (in any case),
/// built-in types, constants, variables (`$name`, `$$name`), calls, names
/// with namespaces, attributes (`#[Attr]`), numbers, comments (a `//` or
/// `#` one ends at a `?>`), and strings. Block comments, strings of single
/// and double quotes, backticks and heredocs (`<<<EOT`, `<<<"EOT"`,
/// nowdocs `<<<'EOT'`, the closing label indented or not) go on across
/// lines; the double quoted ones and heredocs interpolate `$name`,
/// `$name[0]`, `$name->prop`, `{$expr}` and `${name}`, the code in braces
/// being PHP again.
const phpLanguage = Language(
  name: 'php',
  aliases: ['phtml'],
  extensions: ['php', 'phtml'],
  lexer: _PhpLexer(),
);

// The modes of the frames. Where there is none the text is HTML.
const _html = 1; // the HTML guest, which the open tag ends
const _code = 2; // between the tags
const _comment = 3; // flags: 1 for a doc comment
const _string = 4; // flags: the quote bits below
const _heredoc = 5; // the label is the text; flags: _nowdoc, _indented
const _interpolation = 6; // code in `{$...}`, a guest, in braces
const _quoted = 1; // double quotes or backticks: interpolates
const _backtick = 2;
const _nowdoc = 1;

final _keywords = WordSet(
  [
    '__halt_compiler', 'abstract', 'and', 'as', 'break', 'callable', 'case', //
    'catch', 'class', 'clone', 'const', 'continue', 'declare', 'default',
    'do', 'echo', 'else', 'elseif', 'empty', 'enddeclare', 'endfor',
    'endforeach', 'endif', 'endswitch', 'endwhile', 'enum', 'eval', 'exit',
    'die', 'extends', 'final', 'finally', 'fn', 'for', 'foreach', 'function',
    'global', 'goto', 'if', 'implements', 'include', 'include_once',
    'instanceof', 'insteadof', 'interface', 'isset', 'list', 'match',
    'namespace', 'new', 'or', 'print', 'private', 'protected', 'public',
    'readonly', 'require', 'require_once', 'return', 'static', 'switch',
    'throw', 'trait', 'try', 'unset', 'use', 'var', 'while', 'xor', 'yield',
  ],
  caseless: true,
);

final _types = WordSet(
  [
    'int', 'float', 'bool', 'string', 'array', 'object', 'iterable', 'mixed', //
    'void', 'never', 'self', 'parent', 'null',
  ],
  caseless: true,
);

final _constantsCaseless = WordSet(['true', 'false', 'null'], caseless: true);

final _introducers = WordSet(
  [
    'class',
    'interface',
    'trait',
    'enum',
    'extends',
    'implements',
    'new',
    'instanceof',
    'namespace',
    'use',
  ],
  caseless: true,
);

const _braces = BalancedEmbedExit(openChar: _openBrace, closeChar: _closeBrace);

/// Where the HTML ends: at an open tag of PHP.
final class _OpenTag extends RawEmbedExit {
  const _OpenTag();

  @override
  int findExit(String line, int from, int limit, LexStateNode hostFrame) {
    var i = line.indexOf('<?', from);
    while (i >= 0 && i < limit) {
      if (_tagLength(line, i) > 0) {
        return i;
      }
      i = line.indexOf('<?', i + 2);
    }
    return limit;
  }
}

/// The HTML [frame], a frame that is no frame (null) where the HTML is at
/// its root, so that equal states are the same state.
LexStateNode? _below(LexStateNode? frame, TokenScanner s) =>
    identical(frame, s.states.node(_html)) ? null : frame;

/// The length of the open tag at [at]: `<?php` before a blank or the end,
/// `<?=`, or a bare `<?` before a blank or the end; 0 where it is none
/// (`<?xml`).
int _tagLength(String line, int at) {
  if (line.startsWith('<?=', at)) {
    return 3;
  }
  if (line.length >= at + 5 &&
      line.substring(at + 2, at + 5).toLowerCase() == 'php') {
    final after = at + 5 < line.length ? line.codeUnitAt(at + 5) : 0x20;
    return after == 0x20 || after == 0x09 || after == 0x0A || after == 0x0D
        ? 5
        : 0;
  }
  final after = at + 2 < line.length ? line.codeUnitAt(at + 2) : 0x20;
  return after == 0x20 || after == 0x09 ? 2 : 0;
}

final class _PhpLexer extends Lexer {
  const _PhpLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) =>
      s.states.idOf(_lex(s, s.states[state]));

  LexStateNode? _lex(TokenScanner s, LexStateNode? start) {
    var frame = start;
    if (s.atEnd) {
      return frame;
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        null || _html => _text(s, frame),
        _comment => _blockComment(s, frame!),
        _string => _stringBody(s, frame!),
        _heredoc => _heredocBody(s, frame!),
        _interpolation => _interpolate(s, frame!),
        _ => _php(s, frame!),
      };
    }
    return frame;
  }

  /// The text outside the tags: HTML up to an open tag, then the tag.
  LexStateNode? _text(TokenScanner s, LexStateNode? frame) {
    final host = frame ?? s.states.node(_html);
    final next = s.embed(htmlLanguage.lexer, host, const _OpenTag());
    if (next != null) {
      // the HTML goes on past the line; at its root it is no frame
      return identical(next, s.states.node(_html)) ? null : next;
    }
    final length = _tagLength(s.line, s.pos);
    s.emit(TokenKind.macro, s.pos + length);
    // the HTML the tag interrupted waits under the code, to go on after it
    return s.states.node(_code, parent: _below(s.suspended, s));
  }

  /// Lexes code up to where something that goes on over lines opens, or the
  /// tag closes, and returns the frame lexing goes on in.
  LexStateNode? _php(TokenScanner s, LexStateNode frame) {
    var typeNext = false;
    final line = s.line;
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      final afterIntroducer = typeNext;
      if (!TokenScanner.isBlank(c)) {
        typeNext = false;
      }
      if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
      } else if (c == _question && next == _greater) {
        s.emitLength(TokenKind.macro, 2);
        return _below(frame.parent, s);
      } else if (c == _slash && next == _slash ||
          c == _hash && next != _openBracket) {
        _lineComment(s);
      } else if (c == _hash) {
        final close = s.indexOf(']');
        s.emit(TokenKind.annotation, close < 0 ? line.length : close + 1);
      } else if (c == _slash && next == _star) {
        final doc = s.peek(2) == _star && s.peek(3) != _slash;
        s.emitLength(doc ? TokenKind.docComment : TokenKind.comment, 2);
        return s.states.node(_comment, flags: doc ? 1 : 0, parent: frame);
      } else if (c == _singleQuote) {
        s.emitLength(TokenKind.string, 1);
        return s.states.node(_string, parent: frame);
      } else if (c == _doubleQuote || c == _backtickUnit) {
        s.emitLength(TokenKind.string, 1);
        return s.states.node(
          _string,
          flags: _quoted | (c == _backtickUnit ? _backtick : 0),
          parent: frame,
        );
      } else if (c == _less && next == _less && s.peek(2) == _less) {
        final opened = _openHeredoc(s, frame);
        if (opened != null) {
          return opened;
        }
        s.emitLength(TokenKind.operator, 1);
      } else if (c == _dollar) {
        var end = s.pos + 1;
        while (end < line.length && line.codeUnitAt(end) == _dollar) {
          end++;
        }
        s.emit(
          TokenKind.variable,
          s.endWhile(TokenScanner.isIdentifierPart, end),
        );
      } else if (TokenScanner.isDigit(c) ||
          c == _dot && TokenScanner.isDigit(next)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (TokenScanner.isIdentifierStart(c) || c == _backslash) {
        typeNext = _name(s, afterIntroducer);
      } else if (c == _openBrace || c == _closeBrace) {
        if (s.balance()) {
          return null;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (_isOperator(c)) {
        s.emit(TokenKind.operator, _operatorEnd(s));
      } else if (_isPunctuation(c)) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return frame;
  }

  /// Emits the comment up to the end of the line or a `?>`.
  void _lineComment(TokenScanner s) {
    final close = s.indexOf('?>');
    s.emit(TokenKind.comment, close < 0 ? s.line.length : close);
  }

  /// Emits a name, with its namespace: true when a type name is next.
  bool _name(TokenScanner s, bool declaresType) {
    final line = s.line;
    final start = s.pos;
    final end = s.endWhile(
      (u) => TokenScanner.isIdentifierPart(u) || u == _backslash,
    );
    if (end == start) {
      s.emitLength(TokenKind.operator, 1);
      return false;
    }
    final after = end < line.length ? line.codeUnitAt(end) : -1;
    final qualified = _hasBackslash(line, start, end);
    final member =
        s.peek(-1) == _greater && s.peek(-2) == 0x2D ||
        s.peek(-1) == _colon && s.peek(-2) == _colon;
    final call = after == _openParen;
    final TokenKind kind;
    if (member) {
      kind = call
          ? TokenKind.function
          : startsWithCapital(line, start, end)
          ? TokenKind.constant
          : TokenKind.property;
    } else if (qualified) {
      kind = TokenKind.type;
    } else if (_keywords.has(line, start, end)) {
      kind = TokenKind.keyword;
    } else if (_constantsCaseless.has(line, start, end)) {
      kind = TokenKind.constant;
    } else if (_types.has(line, start, end)) {
      kind = TokenKind.type;
    } else if (declaresType) {
      kind = TokenKind.type;
    } else if (call) {
      kind = TokenKind.function;
    } else if (after == _colon && s.peek(end - start + 1) == _colon) {
      kind = TokenKind.type;
    } else if (startsWithCapital(line, start, end)) {
      kind = TokenKind.type;
    } else {
      kind = TokenKind.plain;
    }
    s.emit(kind, end);
    return !member && _introducers.has(line, start, end);
  }

  /// Emits the opening of a heredoc at `<<<` if one starts there, and returns
  /// its frame; null for anything else.
  LexStateNode? _openHeredoc(TokenScanner s, LexStateNode frame) {
    final line = s.line;
    var i = s.pos + 3;
    while (i < line.length && TokenScanner.isBlank(line.codeUnitAt(i))) {
      i++;
    }
    var quote = 0;
    if (i < line.length &&
        (line.codeUnitAt(i) == _singleQuote ||
            line.codeUnitAt(i) == _doubleQuote)) {
      quote = line.codeUnitAt(i);
      i++;
    }
    final from = i;
    if (i >= line.length ||
        !TokenScanner.isIdentifierStart(line.codeUnitAt(i))) {
      return null;
    }
    i = s.endWhile(TokenScanner.isIdentifierPart, i);
    final label = line.substring(from, i);
    if (quote != 0) {
      if (i >= line.length || line.codeUnitAt(i) != quote) {
        return null;
      }
      i++;
    }
    s.emit(TokenKind.string, i);
    return s.states.node(
      _heredoc,
      flags: quote == _singleQuote ? _nowdoc : 0,
      text: label,
      parent: frame,
    );
  }

  LexStateNode? _heredocBody(TokenScanner s, LexStateNode frame) {
    final line = s.line;
    final label = frame.text;
    if (s.pos == 0) {
      final lead = s.endWhile(TokenScanner.isBlank, 0);
      if (line.startsWith(label, lead) &&
          (lead + label.length >= line.length ||
              !TokenScanner.isIdentifierPart(
                line.codeUnitAt(lead + label.length),
              ))) {
        s.emit(TokenKind.string, lead + label.length);
        return frame.parent;
      }
    }
    if (frame.flags & _nowdoc != 0) {
      s.emitRest(TokenKind.string);
      return frame;
    }
    return _interpolating(s, frame, -1);
  }

  LexStateNode? _blockComment(TokenScanner s, LexStateNode frame) {
    final close = s.indexOf('*/');
    s.emit(
      frame.flags == 1 ? TokenKind.docComment : TokenKind.comment,
      close < 0 ? s.line.length : close + 2,
    );
    return close < 0 ? frame : frame.parent;
  }

  LexStateNode? _stringBody(TokenScanner s, LexStateNode frame) {
    final quote = frame.flags & _quoted == 0
        ? _singleQuote
        : frame.flags & _backtick != 0
        ? _backtickUnit
        : _doubleQuote;
    if (quote == _singleQuote) {
      while (!s.atEnd) {
        s.emit(
          TokenKind.string,
          s.endWhile((u) => u != _singleQuote && u != _backslash),
        );
        if (s.current == _singleQuote) {
          s.emitLength(TokenKind.string, 1);
          return frame.parent;
        }
        if (s.current == _backslash) {
          s.emit(
            s.peek(1) == _singleQuote || s.peek(1) == _backslash
                ? TokenKind.escape
                : TokenKind.string,
            s.pos +
                (s.peek(1) == _singleQuote || s.peek(1) == _backslash ? 2 : 1),
          );
        }
      }
      return frame;
    }
    return _interpolating(s, frame, quote);
  }

  /// Lexes the text of a double quoted string or a heredoc up to where it
  /// ends ([quote], -1 for none: a heredoc ends with its label line), or
  /// code interpolated in it opens.
  LexStateNode? _interpolating(
    TokenScanner s,
    LexStateNode frame,
    int quote,
  ) {
    final line = s.line;
    while (!s.atEnd) {
      s.emit(
        TokenKind.string,
        s.endWhile(
          (u) =>
              u != quote && u != _backslash && u != _dollar && u != _openBrace,
        ),
      );
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      final next = s.peek(1);
      if (c == quote) {
        s.emitLength(TokenKind.string, 1);
        return frame.parent;
      } else if (c == _backslash) {
        s.emit(TokenKind.escape, _escapeEnd(s));
      } else if (c == _openBrace) {
        if (next == _dollar) {
          s.emitLength(TokenKind.punctuation, 1);
          return s.states.node(
            _interpolation,
            parent: frame,
            inner: s.states.node(_code),
          );
        }
        s.emitLength(TokenKind.string, 1);
      } else if (next == _openBrace) {
        // `${name}`
        s.emitLength(TokenKind.punctuation, 2);
        return s.states.node(
          _interpolation,
          parent: frame,
          inner: s.states.node(_code),
        );
      } else if (TokenScanner.isIdentifierStart(next)) {
        final end = s.endWhile(TokenScanner.isIdentifierPart, s.pos + 1);
        s.emit(TokenKind.variable, end);
        if (s.current == 0x5B) {
          // `$a[0]`, `$a[b]`, `$a[$b]`
          final close = _closeBracket(line, end);
          if (close > end + 1) {
            s
              ..emitLength(TokenKind.punctuation, 1)
              ..emit(TokenKind.string, close)
              ..emitLength(TokenKind.punctuation, 1);
          }
        } else if (line.startsWith('->', end) &&
            end + 2 < line.length &&
            TokenScanner.isIdentifierStart(line.codeUnitAt(end + 2))) {
          s.emitLength(TokenKind.operator, 2);
          s.emit(TokenKind.property, s.endWhile(TokenScanner.isIdentifierPart));
        }
      } else {
        s.emitLength(TokenKind.string, 1);
      }
    }
    return frame;
  }

  LexStateNode? _interpolate(TokenScanner s, LexStateNode frame) {
    final next = s.embed(this, frame, _braces);
    if (identical(next, frame.parent)) {
      s.emitLength(TokenKind.punctuation, 1);
    }
    return next;
  }
}

/// The `]` within a few units of [from]; -1 where there is none.
int _closeBracket(String line, int from) {
  final limit = from + 40 < line.length ? from + 40 : line.length;
  for (var i = from; i < limit; i++) {
    if (line.codeUnitAt(i) == 0x5D) {
      return i;
    }
  }
  return -1;
}

bool _hasBackslash(String line, int from, int to) {
  for (var i = from; i < to; i++) {
    if (line.codeUnitAt(i) == _backslash) {
      return true;
    }
  }
  return false;
}

/// The end of the escape at [s]'s position.
int _escapeEnd(TokenScanner s) {
  final from = s.pos + 1;
  final line = s.line;
  if (from >= line.length) {
    return line.length;
  }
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
  if (u >= 0x30 && u <= 0x37) {
    final end = s.endWhile((x) => x >= 0x30 && x <= 0x37, from);
    return end - from > 3 ? from + 3 : end;
  }
  return s.characterEnd(from);
}

int _operatorEnd(TokenScanner s) {
  final line = s.line;
  final c = s.current;
  // `?->`, `->`, `=>`, `::` is punctuation, the rest by one
  if (c == _question && line.startsWith('->', s.pos + 1)) {
    return s.pos + 3;
  }
  if (c == 0x2D && s.peek(1) == _greater ||
      c == 0x3D && s.peek(1) == _greater) {
    return s.pos + 2;
  }
  return s.pos + 1;
}

bool _isOperator(int unit) => switch (unit) {
  0x21 || 0x25 || 0x26 || 0x2A || 0x2B || 0x2D || 0x2F => true, // ! % & * + - /
  0x3C || 0x3D || 0x3E || 0x3F || 0x5E || 0x7C || 0x7E || 0x2E => true,
  _ => false,
};

bool _isPunctuation(int unit) => switch (unit) {
  0x28 || 0x29 || 0x2C || 0x3A || 0x3B || 0x5B || 0x5D => true, // ( ) , : ; [ ]
  _ => false,
};

const _slash = 0x2F;
const _star = 0x2A;
const _hash = 0x23;
const _dollar = 0x24;
const _dot = 0x2E;
const _less = 0x3C;
const _greater = 0x3E;
const _question = 0x3F;
const _colon = 0x3A;
const _singleQuote = 0x27;
const _doubleQuote = 0x22;
const _backtickUnit = 0x60;
const _backslash = 0x5C;
const _openParen = 0x28;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
const _openBracket = 0x5B;
