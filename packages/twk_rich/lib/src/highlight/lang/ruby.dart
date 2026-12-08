/// Ruby.
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import '../word_set.dart';

/// Ruby: keywords, `nil`, `true`, `false` and `self`, classes and constants,
/// calls, the names `def`, `class` and `module` declare, symbols (`:name`,
/// `:"quoted"`), hash keys (`name:`), instance, class and global variables,
/// numbers, comments and strings with escapes and `#{code}` interpolation
/// (the code is Ruby again). Strings go on across lines, single quoted ones
/// and percent literals (`%w[a b]`, `%i(x y)`, `%q{..}`, `%r|..|`, whose
/// brackets nest) too, and regular expressions (`/../` where a value is
/// expected), `=begin`/`=end` comments and heredocs (`<<~EOS`, `<<-EOS`,
/// `<<EOS`, with a quoted label raw), any number on one line; a line of
/// `__END__` ends the code.
const rubyLanguage = Language(
  name: 'ruby',
  aliases: ['rb', 'gemfile', 'rakefile'],
  extensions: ['rb', 'rake', 'gemspec', 'podspec', 'ru', 'jbuilder'],
  fileNames: [
    'gemfile', 'rakefile', 'podfile', 'fastfile', 'appfile', 'brewfile', //
    'guardfile', 'vagrantfile', 'capfile', 'dangerfile', 'berksfile',
    'thorfile',
  ],
  interpreters: ['ruby'],
  lexer: _RubyLexer(),
);

const _comment = 1; // `=begin`
const _string = 2; // flags below; the text is its opening and closing marks
const _interpolation = 3; // code in `#{}`, a guest
const _heredoc = 4; // the text is the label
const _data = 5; // after `__END__`

const _interpolates = 1;
const _regex = 2;
const _singleQuoted = 4; // only `\\` and `\<delimiter>` are escapes
const _indented = 16; // heredoc: the label may be indented
const _raw = 32; // heredoc: no escapes, no interpolation
const _depthShift = 8;

final _keywords = WordSet.split(
  'BEGIN END alias and begin break case class def defined? do else elsif end '
  'ensure for if in module next not or redo rescue retry return super then '
  'undef unless until when while yield __method__',
);

final _constants = WordSet.split(
  'nil true false self __FILE__ __LINE__ __dir__ __ENCODING__',
);

final _builtins = WordSet.split(
  'puts print p pp require require_relative load include extend prepend '
  'attr_reader attr_writer attr_accessor private public protected '
  'module_function raise loop lambda proc gets format sprintf printf catch '
  'throw fail block_given? binding freeze using',
);

/// Words a value may follow without an operator.
final _valueAfter = WordSet.split(
  'if unless while until and or not return when case in elsif puts p print '
  'yield then do else begin rescue',
);

const _braces = BalancedEmbedExit(openChar: _openBrace, closeChar: _closeBrace);

/// The heredocs a line opens, kept in [TokenScanner.scratch], whose bodies
/// follow it.
final class _Heredocs {
  final labels = <(String, int)>[];
}

final class _RubyLexer extends Lexer {
  const _RubyLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) =>
      s.states.idOf(_lex(s, s.states[state]));

  LexStateNode? _lex(TokenScanner s, LexStateNode? start) {
    var frame = start;
    if (frame == null && s.pos == 0) {
      if (s.startsWith('=begin') &&
          (s.line.length == 6 || TokenScanner.isBlank(s.peek(6)))) {
        s.emitRest(TokenKind.comment);
        return s.states.node(_comment);
      }
      if (s.line == '__END__') {
        s.emitRest(TokenKind.comment);
        return s.states.node(_data);
      }
      if (s.startsWith('#!')) {
        s.emitRest(TokenKind.comment);
        return null;
      }
    }
    if (frame?.mode == _data) {
      return frame;
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => _blockComment(s, frame!),
        _string => _stringBody(s, frame!),
        _interpolation => _interpolate(s, frame!),
        _heredoc => _heredocBody(s, frame!),
        _ => _code(s, frame),
      };
    }
    final opened = s.scratch;
    if (opened is _Heredocs) {
      for (var i = opened.labels.length - 1; i >= 0; i--) {
        final (label, flags) = opened.labels[i];
        frame = s.states.node(
          _heredoc,
          flags: flags,
          text: label,
          parent: frame,
        );
      }
    }
    return frame;
  }

  LexStateNode? _blockComment(TokenScanner s, LexStateNode frame) {
    final ends = s.startsWith('=end');
    s.emitRest(TokenKind.comment);
    return ends ? frame.parent : frame;
  }

  LexStateNode? _interpolate(TokenScanner s, LexStateNode frame) {
    final next = s.embed(this, frame, _braces);
    if (identical(next, frame.parent)) {
      s.emitLength(TokenKind.punctuation, 1);
    }
    return next;
  }

  LexStateNode? _heredocBody(TokenScanner s, LexStateNode frame) {
    final line = s.line;
    final label = frame.text;
    if (s.pos == 0) {
      final lead = frame.flags & _indented != 0
          ? s.endWhile(TokenScanner.isBlank, 0)
          : 0;
      if (line.startsWith(label, lead) &&
          s.endWhile(TokenScanner.isBlank, lead + label.length) ==
              line.length) {
        s.emitRest(TokenKind.string);
        return frame.parent;
      }
    }
    if (frame.flags & _raw != 0) {
      s.emitRest(TokenKind.string);
      return frame;
    }
    return _text(s, frame, -1, -1, true, false);
  }

  LexStateNode? _stringBody(TokenScanner s, LexStateNode frame) {
    final marks = frame.text;
    final open = marks.codeUnitAt(0);
    final close = marks.codeUnitAt(marks.length - 1);
    final flags = frame.flags;
    return _text(
      s,
      frame,
      open == close ? -1 : open,
      close,
      flags & _interpolates != 0,
      flags & _singleQuoted != 0,
    );
  }

  /// Lexes the text of the string or heredoc of [frame] up to where it ends
  /// at [close] or code is interpolated in it; [open] (-1 for none) is a
  /// bracket that nests.
  LexStateNode? _text(
    TokenScanner s,
    LexStateNode frame,
    int open,
    int close,
    bool interpolates,
    bool single,
  ) {
    var current = frame;
    final isRegex = frame.flags & _regex != 0;
    final kind = isRegex ? TokenKind.regex : TokenKind.string;
    while (!s.atEnd) {
      s.emit(
        kind,
        s.endWhile(
          (u) =>
              u != close &&
              u != _backslash &&
              u != open &&
              !(interpolates && u == _hash),
        ),
      );
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      if (c == close) {
        final depth = current.flags >> _depthShift;
        if (depth > 0) {
          current = current.withFlags(current.flags - (1 << _depthShift));
          s.emitLength(kind, 1);
        } else {
          s.emitLength(kind, 1);
          if (isRegex) {
            s.emit(kind, s.endWhile(_isRegexFlag));
          }
          return frame.parent;
        }
      } else if (c == open) {
        current = current.withFlags(current.flags + (1 << _depthShift));
        s.emitLength(kind, 1);
      } else if (c == _backslash) {
        final next = s.peek(1);
        if (single && next != _backslash && next != close && next != open) {
          s.emitLength(kind, 1);
        } else {
          s.emit(TokenKind.escape, _escapeEnd(s));
        }
      } else if (s.peek(1) == _openBrace) {
        s.emitLength(TokenKind.punctuation, 2);
        return s.states.node(_interpolation, parent: current);
      } else {
        s.emitLength(kind, 1);
      }
    }
    return current;
  }

  /// Lexes code up to where a string or comment that goes on opens, and
  /// returns the frame lexing goes on in. [frame] is the frame code is in.
  LexStateNode? _code(TokenScanner s, LexStateNode? frame) {
    var declaring = false;
    var typeNext = false;
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      final declares = declaring;
      final isType = typeNext;
      if (!TokenScanner.isBlank(c)) {
        declaring = false;
        typeNext = false;
      }
      if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
      } else if (c == _hash) {
        s.emitRest(TokenKind.comment);
      } else if (c == _doubleQuote || c == _backtick) {
        s.emitLength(TokenKind.string, 1);
        return _open(s, frame, String.fromCharCode(c), _interpolates);
      } else if (c == _quote) {
        s.emitLength(TokenKind.string, 1);
        return _open(s, frame, "'", _singleQuoted);
      } else if (c == _slash && _valueExpected(s)) {
        s.emitLength(TokenKind.regex, 1);
        return _open(s, frame, '/', _interpolates | _regex);
      } else if (c == _percent) {
        final literal = _percentLiteral(s);
        if (literal != null) {
          return _percentOpen(s, frame, literal);
        }
        s.emitLength(TokenKind.operator, 1);
      } else if (c == _less && next == _less && _heredocStart(s)) {
        // emitted
      } else if (c == _colon && next == _doubleQuote) {
        s.emitLength(TokenKind.constant, 2);
        return _open(s, frame, '"', _interpolates);
      } else if (c == _colon && next == _colon) {
        s.emitLength(TokenKind.punctuation, 2);
        if (TokenScanner.isIdentifierStart(s.current)) {
          final end = s.endWhile(TokenScanner.isIdentifierPart);
          s.emit(
            s.line.startsWith('(', end) ? TokenKind.function : TokenKind.type,
            end,
          );
        }
      } else if (c == _colon && _isSymbolStart(next)) {
        s.emit(TokenKind.constant, _nameEnd(s, s.pos + 1));
      } else if (TokenScanner.isDigit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (c == _at || c == _dollar && next != -1) {
        var from = s.pos + 1;
        if (c == _at && next == _at) {
          from++;
        }
        final end =
            from < s.line.length && _isNameStart(s.line.codeUnitAt(from))
            ? s.endWhile(TokenScanner.isIdentifierPart, from)
            : from + (c == _dollar ? 1 : 0);
        s.emit(TokenKind.variable, end);
      } else if (TokenScanner.isIdentifierStart(c)) {
        final r = _name(s, declares, isType);
        declaring = r == 1 || r == 3;
        typeNext = r == 2;
      } else if (c == _openBrace || c == _closeBrace) {
        if (s.balance()) {
          return null;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (_isOperator(c)) {
        var end = s.pos + 1;
        while (end < s.pos + 3 &&
            end < s.line.length &&
            _isOperator(s.line.codeUnitAt(end))) {
          end++;
        }
        s.emit(TokenKind.operator, end);
      } else if (_isPunctuation(c)) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return frame;
  }

  LexStateNode _open(
    TokenScanner s,
    LexStateNode? frame,
    String marks,
    int flags,
  ) => s.states.node(_string, flags: flags, text: marks, parent: frame);

  /// The percent literal at [s]'s position: its delimiters, its flags and
  /// the length of its opening; null where none opens there.
  (int, int, int, int)? _percentLiteral(TokenScanner s) {
    final letter = s.peek(1);
    var delimiter = letter;
    var length = 2;
    var flags = _interpolates;
    switch (letter) {
      case 0x77 || 0x69 || 0x71 || 0x73 || 0x78: // w i q s x
        flags = letter == 0x78 ? _interpolates : _singleQuoted;
        delimiter = s.peek(2);
        length = 3;
      case 0x57 || 0x49 || 0x51: // W I Q
        delimiter = s.peek(2);
        length = 3;
      case 0x72 || 0x52: // r R
        flags = _interpolates | _regex;
        delimiter = s.peek(2);
        length = 3;
    }
    if (delimiter < 0 ||
        TokenScanner.isIdentifierPart(delimiter) ||
        TokenScanner.isBlank(delimiter) ||
        delimiter == 0x3D && length == 2 ||
        !_valueExpected(s)) {
      return null;
    }
    final close = switch (delimiter) {
      0x28 => 0x29,
      0x5B => 0x5D,
      0x7B => 0x7D,
      0x3C => 0x3E,
      _ => delimiter,
    };
    return (delimiter, close, flags, length);
  }

  LexStateNode _percentOpen(
    TokenScanner s,
    LexStateNode? frame,
    (int, int, int, int) literal,
  ) {
    final (open, close, flags, length) = literal;
    s.emitLength(
      flags & _regex != 0 ? TokenKind.regex : TokenKind.string,
      length,
    );
    return s.states.node(
      _string,
      flags: flags,
      text: open == close
          ? String.fromCharCode(open)
          : String.fromCharCodes([open, close]),
      parent: frame,
    );
  }

  /// Emits the heredoc opening at [s]'s position and notes it, if one
  /// starts there.
  bool _heredocStart(TokenScanner s) {
    final line = s.line;
    var i = s.pos + 2;
    var flags = 0;
    final marked =
        i < line.length &&
        (line.codeUnitAt(i) == 0x7E || line.codeUnitAt(i) == 0x2D);
    if (marked) {
      flags |= _indented;
      i++;
    }
    var quote = 0;
    if (i < line.length &&
        (line.codeUnitAt(i) == _quote ||
            line.codeUnitAt(i) == _doubleQuote ||
            line.codeUnitAt(i) == _backtick)) {
      quote = line.codeUnitAt(i);
      i++;
    }
    if (i >= line.length ||
        !TokenScanner.isIdentifierStart(line.codeUnitAt(i))) {
      return false;
    }
    if (quote == 0 && !marked) {
      // a bare label: only where a value is expected, and in capitals
      final u = line.codeUnitAt(i);
      if (!(u >= 0x41 && u <= 0x5A) || !_valueExpected(s)) {
        return false;
      }
    }
    final from = i;
    i = s.endWhile(TokenScanner.isIdentifierPart, i);
    final label = line.substring(from, i);
    if (quote != 0) {
      if (i >= line.length || line.codeUnitAt(i) != quote) {
        return false;
      }
      i++;
      if (quote == _quote) {
        flags |= _raw;
      }
    }
    s.emit(TokenKind.string, i);
    final kept = s.scratch;
    final opened = kept is _Heredocs ? kept : _Heredocs();
    if (kept == null) {
      s.scratch = opened;
    }
    opened.labels.add((label, flags));
    return true;
  }

  /// Whether a value, not an operator, is expected at [s]'s position, which
  /// tells a regular expression from a division and a percent literal
  /// from a remainder.
  bool _valueExpected(TokenScanner s) {
    final line = s.line;
    var i = s.pos - 1;
    var blank = false;
    while (i >= 0 &&
        TokenScanner.isBlank(line.codeUnitAt(i)) &&
        s.pos - i < 64) {
      i--;
      blank = true;
    }
    if (i < 0) {
      return true;
    }
    final u = line.codeUnitAt(i);
    if (TokenScanner.isBlank(u)) {
      return false;
    }
    if (TokenScanner.isIdentifierPart(u) || u == 0x3F || u == 0x21) {
      var from = i;
      while (from > 0 &&
          i - from < 40 &&
          TokenScanner.isIdentifierPart(line.codeUnitAt(from - 1))) {
        from--;
      }
      if (_valueAfter.has(line, from, i + 1)) {
        return true;
      }
      if (TokenScanner.isDigit(line.codeUnitAt(from))) {
        return false;
      }
      // `puts /x/`: a blank before and none after
      final after = s.peek(1);
      return blank &&
          after != -1 &&
          !TokenScanner.isBlank(after) &&
          after != 0x3D;
    }
    return u != 0x29 &&
        u != 0x5D &&
        u != 0x7D &&
        u != _quote &&
        u != _doubleQuote;
  }

  /// Emits the name at [s]'s position. Returns 0 for a plain one, 1 for
  /// `def` (a function is declared next), 2 where a type name is next, and 3
  /// for the receiver of a method declaration, whose method comes after its
  /// dot.
  int _name(TokenScanner s, bool declares, bool typeNext) {
    final line = s.line;
    final start = s.pos;
    var end = s.endWhile(TokenScanner.isIdentifierPart);
    if (end < line.length) {
      final u = line.codeUnitAt(end);
      if ((u == 0x3F || u == 0x21) &&
          !(end + 1 < line.length &&
              line.codeUnitAt(end + 1) == 0x3D &&
              !(end + 2 < line.length &&
                  (line.codeUnitAt(end + 2) == 0x3D ||
                      line.codeUnitAt(end + 2) == 0x7E ||
                      line.codeUnitAt(end + 2) == 0x3E)))) {
        end++;
      } else if (declares &&
          u == 0x3D &&
          end + 1 < line.length &&
          line.codeUnitAt(end + 1) == 0x28) {
        end++;
      }
    }
    final after = end < line.length ? line.codeUnitAt(end) : -1;
    final member = s.peek(-1) == _dot;
    final scoped = s.peek(-1) == _colon && s.peek(-2) == _colon;
    final call = after == _openParen;
    // `key:` of a hash or a keyword argument
    final label =
        after == _colon &&
        s.peek(end - start + 1) != _colon &&
        !member &&
        !scoped &&
        (end + 1 >= line.length ||
            TokenScanner.isBlank(line.codeUnitAt(end + 1)));
    final TokenKind kind;
    var result = 0;
    if (label) {
      s
        ..emit(TokenKind.key, end)
        ..emitLength(TokenKind.punctuation, 1);
      return 0;
    } else if (member) {
      kind = call ? TokenKind.function : TokenKind.plain;
    } else if (declares) {
      kind = after == _dot && wordIs(line, start, end, 'self')
          ? TokenKind.keyword
          : TokenKind.function;
      if (after == _dot) {
        result = 3;
      }
    } else if (typeNext) {
      kind = TokenKind.type;
    } else if (_keywords.has(line, start, end)) {
      kind = TokenKind.keyword;
      if (wordIs(line, start, end, 'def')) {
        result = 1;
      } else if (wordIs(line, start, end, 'class') ||
          wordIs(line, start, end, 'module')) {
        result = 2;
      }
    } else if (_constants.has(line, start, end)) {
      kind = TokenKind.constant;
    } else if (_builtins.has(line, start, end)) {
      kind = TokenKind.function;
    } else if (call) {
      kind = TokenKind.function;
    } else if (startsWithCapital(line, start, end)) {
      kind = _hasLower(line, start, end) ? TokenKind.type : TokenKind.constant;
    } else {
      kind = TokenKind.plain;
    }
    s.emit(kind, end);
    return result;
  }

  /// The end of a symbol's or method's name from [from], with the `?`, `!`
  /// or `=` that ends one.
  static int _nameEnd(TokenScanner s, int from) {
    var end = s.endWhile(TokenScanner.isIdentifierPart, from);
    if (end < s.line.length) {
      final u = s.line.codeUnitAt(end);
      if (u == 0x3F ||
          u == 0x21 ||
          u == 0x3D &&
              !s.line.startsWith('=>', end) &&
              !s.line.startsWith('==', end) &&
              !s.line.startsWith('=~', end)) {
        end++;
      }
    }
    return end;
  }
}

bool _hasLower(String line, int from, int to) {
  for (var i = from; i < to; i++) {
    final u = line.codeUnitAt(i);
    if (u >= 0x61 && u <= 0x7A) {
      return true;
    }
  }
  return false;
}

bool _isNameStart(int u) => TokenScanner.isIdentifierStart(u);

bool _isSymbolStart(int u) => TokenScanner.isIdentifierStart(u);

bool _isRegexFlag(int u) =>
    u == 0x69 ||
    u == 0x6D ||
    u == 0x78 ||
    u == 0x6F ||
    u == 0x75 ||
    u == 0x6E ||
    u == 0x73 ||
    u == 0x65;

/// The end of the escape at [s]'s position: `\uHHHH`, `\u{H...}`, `\xHH`,
/// octal digits, or the character after the backslash.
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
  if (u == 0x75) {
    if (from + 1 < line.length && line.codeUnitAt(from + 1) == _openBrace) {
      final end = s.endWhile(
        (x) => TokenScanner.isHexDigit(x) || x == 0x20,
        from + 2,
      );
      return end < line.length && line.codeUnitAt(end) == _closeBrace
          ? end + 1
          : from + 1;
    }
    final end = s.endWhile(TokenScanner.isHexDigit, from + 1);
    return end - from > 4 ? from + 5 : end;
  }
  if (u >= 0x30 && u <= 0x37) {
    final end = s.endWhile((x) => x >= 0x30 && x <= 0x37, from);
    return end - from > 3 ? from + 3 : end;
  }
  return s.characterEnd(from);
}

bool _isOperator(int unit) => switch (unit) {
  0x21 || 0x25 || 0x26 || 0x2A || 0x2B || 0x2D || 0x2F => true, // ! % & * + - /
  0x3C || 0x3D || 0x3E || 0x3F || 0x5E || 0x7C || 0x7E => true, // < = > ? ^ | ~
  _ => false,
};

bool _isPunctuation(int unit) => switch (unit) {
  0x28 || 0x29 || 0x2C || 0x2E || 0x3A || 0x3B || 0x5B || 0x5D => true,
  _ => false,
};

const _hash = 0x23;
const _slash = 0x2F;
const _percent = 0x25;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _backtick = 0x60;
const _backslash = 0x5C;
const _dollar = 0x24;
const _at = 0x40;
const _dot = 0x2E;
const _colon = 0x3A;
const _less = 0x3C;
const _openParen = 0x28;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
