/// Bash and the shells like it.
///
/// @docImport '../registry.dart';
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import '../word_set.dart';

/// Bash: the command of each command line as a function, keywords where
/// a command starts, assignments, variables and parameter expansions,
/// comments, strings in single and double quotes and `$'…'`, escapes,
/// command substitution (`$(…)` and backquotes), arithmetic (`$((…))`,
/// `((…))`), operators and redirections, numbers standing alone, case
/// patterns, and heredocs, which hold the language they are named for when
/// their delimiter is in quotes and names one (`<<'JSON'`, `<<-'YAML'`; the
/// languages of the [LanguageRegistry] the lexer runs with). Strings,
/// substitutions, arithmetic and heredocs go on across lines.
const bashLanguage = Language(
  name: 'bash',
  aliases: ['sh', 'shell', 'zsh'],
  extensions: ['sh', 'bash', 'zsh'],
  fileNames: ['.bashrc', '.bash_profile', '.profile', '.zshrc', '.zshenv'],
  interpreters: ['sh', 'bash', 'zsh', 'dash', 'ash', 'ksh'],
  lexer: _BashLexer(),
);

// The modes of the frames of the state: code in `$(…)`, a guest (this
// language, which `TokenScanner.embed` hands the line to and a `)` ends),
// its flags the parentheses open in it; code in backquotes; arithmetic,
// its depth the parentheses open in it; strings in double quotes, single
// quotes and `$'…'`; the body of a heredoc, its text the delimiter, its
// flags those below, and its lang the language it holds, if any.
const _command = 0;
const _backquote = 1;
const _arithmetic = 2;
const _double = 3;
const _single = 4;
const _ansi = 5;
const _heredoc = 6;

/// A heredoc of `<<-`, whose lines lose their leading tabs.
const _stripTabs = 1;

/// A heredoc whose delimiter is quoted, with nothing expanded in it.
const _literal = 2;

const RawEmbedExit _heredocEnd = _HeredocEnd();

const _parentheses = BalancedEmbedExit(
  openChar: _openParen,
  closeChar: _closeParen,
);

/// The line of a heredoc's delimiter, which ends the language the heredoc
/// holds wherever the code of it is.
final class _HeredocEnd extends RawEmbedExit {
  const _HeredocEnd();

  @override
  int findExit(String line, int from, int limit, LexStateNode hostFrame) {
    var start = 0;
    if (hostFrame.flags & _stripTabs != 0) {
      while (start < line.length && line.codeUnitAt(start) == 0x09) {
        start++;
      }
    }
    return from == 0 &&
            line.length - start == hostFrame.text.length &&
            line.startsWith(hostFrame.text, start)
        ? 0
        : limit;
  }
}

final _keywords = WordSet.split(
  'if then else elif fi case esac for select while until do done function '
  'time coproc',
);

/// Keywords after which a command starts.
final _commandKeywords = WordSet.split(
  'if then else elif while until do time coproc',
);

/// What may follow `\$` as a parameter of its own: a digit or a special
/// parameter.
final _quoting = RegExp(r'''['"\\]''');

/// Whether `$` and [unit] make a special parameter: a digit or one of
/// `@*#?$!-_`.
bool _isSpecialParameter(int unit) =>
    unit >= 0x30 && unit <= 0x39 ||
    switch (unit) {
      0x40 || 0x2A || 0x23 || 0x3F || 0x24 || 0x21 || 0x2D || 0x5F => true,
      _ => false,
    };

/// Whether [unit] is one of the operators `+-*/%<>=!&|^~?:,` of `((…))`.
bool _isArithmeticOperator(int unit) => switch (unit) {
  0x2B || 0x2D || 0x2A || 0x2F || 0x25 || 0x3C || 0x3E || 0x3D => true,
  0x21 || 0x26 || 0x7C || 0x5E || 0x7E || 0x3F || 0x3A || 0x2C => true,
  _ => false,
};

/// Whether [unit] may be in a word of a case pattern.
bool _inPattern(int unit) =>
    !_isSpace(unit) &&
    unit != _openParen &&
    unit != _closeParen &&
    unit != _bar &&
    unit != _semicolon &&
    unit != _ampersand &&
    unit != _less &&
    unit != _greater;

/// Whether [unit] is white space as a regular expression's `\s` has it.
bool _isSpace(int unit) =>
    unit == 0x20 ||
    unit >= 0x09 && unit <= 0x0D ||
    unit > 0x7F &&
        (unit == 0xA0 ||
            unit == 0x1680 ||
            unit >= 0x2000 && unit <= 0x200A ||
            unit == 0x2028 ||
            unit == 0x2029 ||
            unit == 0x202F ||
            unit == 0x205F ||
            unit == 0x3000 ||
            unit == 0xFEFF);

final class _BashLexer extends Lexer {
  const _BashLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    // the code of a `$(…)` is lexed by this lexer again, on the same line,
    // and goes on with what the line has learned: where a command starts,
    // the heredocs it opened
    final outer = s.scratch;
    final shared = outer is _Line && outer.s == s;
    final line = shared ? outer : _Line(s, this);
    s.scratch = line;
    final end = _lex(s, line, s.states[state], !shared);
    s.scratch = outer;
    return s.states.idOf(end);
  }

  LexStateNode? _lex(
    TokenScanner s,
    _Line line,
    LexStateNode? start,
    bool outermost,
  ) {
    var frame = start;
    if (frame == null && s.pos == 0 && s.startsWith('#!')) {
      s.emitRest(TokenKind.comment);
      return null;
    }
    if (frame != null && frame.mode == _heredoc && frame.lang != 0) {
      // a heredoc of a language: its lines are the guest's, to the
      // delimiter's
      if (s.atEnd) {
        return frame;
      }
      final next = s.embed(
        s.registry.at(frame.lang - 1).lexer,
        frame,
        _heredocEnd,
      );
      if (identical(next, frame.parent)) {
        s.emitRest(TokenKind.string);
      }
      return next;
    }
    if (frame != null && frame.mode == _heredoc) {
      var end = 0;
      if (frame.flags & _stripTabs != 0) {
        end = s.endWhile((unit) => unit == 0x09);
      }
      if (s.line.length - end == frame.text.length &&
          s.line.startsWith(frame.text, end)) {
        s.emitRest(TokenKind.string);
        return frame.parent;
      }
      if (frame.flags & _literal != 0) {
        s.emitRest(TokenKind.string);
        return frame;
      }
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _command => line.substitution(frame!),
        _double || _heredoc => line.expanding(frame!),
        _single => line.single(frame!),
        _ansi => line.ansi(frame!),
        _arithmetic => line.arithmetic(frame!),
        _ => line.code(frame),
      };
    }
    for (var i = outermost ? line.heredocs.length - 1 : -1; i >= 0; i--) {
      final (delimiter, flags, lang) = line.heredocs[i];
      frame = s.states.node(
        _heredoc,
        flags: flags,
        text: delimiter,
        parent: frame,
        lang: lang,
      );
    }
    return frame;
  }
}

/// A line being lexed and what lexing it has found so far.
final class _Line {
  _Line(this.s, this.lexer);

  final TokenScanner s;
  final _BashLexer lexer;

  /// How many `$(…)` the code being lexed is in, which a frame counts for
  /// in [_depthOf].
  var _nested = 0;

  /// Whether a command starts at the next word.
  var commandStarts = true;

  /// How many frames deep an assignment where a command starts is, whose
  /// value ends at the next blank, where a command starts again; -1 for
  /// none.
  var assignedAt = -1;

  /// Whether the next word names a function (after `function`).
  var nameNext = false;

  LexStateNode? _depthFrame;
  var _depthKnown = 0;
  var _depthNested = 0;

  /// How many frames [frame] is: 0 for none. The frame asked about is
  /// mostly the one asked about before, its outer, or one that opens above
  /// it or replaces it (`withDepth`), so the answer follows from the last
  /// one instead of a walk down the whole stack on every blank.
  int _depthOf(LexStateNode? frame) {
    final known = _depthFrame;
    if (_depthNested != _nested) {
      _depthNested = _nested;
      return _depthKnown = _countFrames(frame) + _nested;
    }
    var depth = -1;
    if (identical(frame, known)) {
      depth = _depthKnown;
    } else if (frame != null && known != null) {
      if (identical(frame.parent, known)) {
        depth = _depthKnown + 1;
      } else if (identical(frame, known.parent)) {
        depth = _depthKnown - 1;
      } else if (identical(frame.parent, known.parent)) {
        depth = _depthKnown;
      }
    }
    if (depth < 0) {
      depth = _countFrames(frame) + _nested;
    }
    _depthFrame = frame;
    return _depthKnown = depth;
  }

  int _countFrames(LexStateNode? frame) {
    var depth = 0;
    for (var f = frame; f != null; f = f.parent) {
      depth++;
    }
    _depthFrame = frame;
    return depth;
  }

  /// Whether lexing is inside `[[ … ]]`, where `&&` and `||` start no
  /// command.
  var inTest = false;

  /// Whether an `in` is a keyword (after `for`, `select` or `case`).
  var expectIn = false;

  /// The delimiters of the heredocs the line opens, in order, their flags
  /// and the languages they hold (as the registry numbers them, plus one;
  /// 0 for none).
  final heredocs = <(String, int, int)>[];

  /// Lexes the code of the `$(…)` that [frame] opened up to its `)`, and
  /// returns the frame lexing goes on in.
  LexStateNode? substitution(LexStateNode frame) {
    _nested++;
    final next = s.embed(lexer, frame, _parentheses);
    _nested--;
    if (identical(next, frame.parent)) {
      s.emitLength(TokenKind.punctuation, 1);
      commandStarts = false;
    }
    return next;
  }

  /// Lexes code, at the top or in backquotes ([frame]) or a `$(…)`, up to
  /// where another frame opens or this one closes, and returns the frame
  /// lexing goes on in.
  LexStateNode? code(LexStateNode? frame) {
    final current = frame;
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
        if (assignedAt == _depthOf(current)) {
          commandStarts = true;
          assignedAt = -1;
        }
      } else if (c == _hash && _wordStarts(s.peek(-1))) {
        s.emitRest(TokenKind.comment);
      } else if (c == _backslash) {
        _escape();
        commandStarts = false;
      } else if (c == _quote || c == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        commandStarts = false;
        return s.states.node(c == _quote ? _single : _double, parent: current);
      } else if (c == _backtick) {
        s.emitLength(TokenKind.punctuation, 1);
        if (current?.mode == _backquote) {
          commandStarts = false;
          return current!.parent;
        }
        commandStarts = true;
        return s.states.node(_backquote, parent: current);
      } else if (c == _dollar) {
        final opened = _dollarFrame(current);
        if (opened != null) {
          return opened;
        }
        commandStarts = false;
      } else if (c == _openParen) {
        if (commandStarts && next == _openParen) {
          s.emitLength(TokenKind.punctuation, 2);
          return s.states.node(_arithmetic, parent: current);
        }
        if (s.balance()) {
          return current;
        }
        s.emitLength(TokenKind.punctuation, 1);
        commandStarts = true;
      } else if (c == _closeParen) {
        if (s.balance()) {
          return current;
        }
        s.emitLength(TokenKind.punctuation, 1);
        commandStarts = false;
      } else if (c == _less && next == _less && s.peek(2) != _less) {
        _heredocStart();
      } else if (c == _less ||
          c == _greater ||
          c == _ampersand && next == _greater) {
        s.emit(TokenKind.operator, s.endWhile(_isRedirection));
      } else if (c == _semicolon || c == _ampersand || c == _bar) {
        s.emit(TokenKind.operator, s.endWhile(_isControl));
        commandStarts = !inTest;
        assignedAt = -1;
      } else if (commandStarts &&
          current == null &&
          _nested == 0 &&
          _casePattern()) {
        commandStarts = true;
      } else {
        _word(current);
      }
    }
    return current;
  }

  /// Lexes a word: a number, an assignment, a keyword, a command, or
  /// text.
  void _word(LexStateNode? frame) {
    final line = s.line;
    final start = s.pos;
    final c = s.current;
    if (TokenScanner.isDigit(c) && _numberStarts(s.peek(-1))) {
      final end = s.endWhile(TokenScanner.isDigit);
      if (end == line.length || _endsWord(line.codeUnitAt(end))) {
        s.emit(TokenKind.number, end);
        commandStarts = false;
        return;
      }
    }
    final nameEnd = s.endWhile(TokenScanner.isIdentifierPart);
    if (nameEnd > start && !TokenScanner.isDigit(c)) {
      final assigns = line.startsWith('=', nameEnd)
          ? 1
          : line.startsWith('+=', nameEnd)
          ? 2
          : 0;
      if (assigns > 0) {
        s
          ..emit(TokenKind.variable, nameEnd)
          ..emitLength(TokenKind.operator, assigns);
        if (commandStarts) {
          assignedAt = _depthOf(frame);
          commandStarts = false;
        }
        return;
      }
    }
    final end = s.endWhile(_inWord);
    bool word(String w) => wordIs(line, start, end, w);
    final whole = end == line.length || _endsWord(line.codeUnitAt(end));
    if (nameNext) {
      nameNext = false;
      s.emit(TokenKind.function, end);
    } else if (expectIn && word('in') && whole) {
      expectIn = false;
      s.emit(TokenKind.keyword, end);
    } else if ((word('{') || word('}')) && whole) {
      s.emit(TokenKind.punctuation, end);
      commandStarts = word('{');
    } else if ((word(']') || word(']]')) && whole) {
      s.emit(TokenKind.punctuation, end);
      inTest = false;
    } else if (word('!') && whole) {
      s.emit(TokenKind.operator, end);
    } else if (!commandStarts) {
      s.emit(TokenKind.plain, end);
    } else if (_keywords.has(line, start, end) && whole) {
      s.emit(TokenKind.keyword, end);
      commandStarts = _commandKeywords.has(line, start, end);
      nameNext = word('function');
      expectIn = word('for') || word('select') || word('case');
    } else if ((word('[') || word('[[')) && whole) {
      s.emit(TokenKind.punctuation, end);
      commandStarts = false;
      inTest = word('[[');
    } else {
      s.emit(TokenKind.function, end);
      commandStarts = false;
    }
  }

  /// Up to where no case pattern starts, once one that began before it was
  /// found to be none: a pattern is a chain of words and `|`, so one that
  /// starts inside it fails at the same place.
  var _noPatternBefore = 0;

  /// The end of the case pattern at [s]'s position (`a|b)`, `*)`, `(x)`),
  /// its `)` included; -1 when none starts there. Sets [_noPatternBefore]
  /// when none does.
  int _patternEnd() {
    final line = s.line;
    final n = line.length;
    var i = s.pos;
    if (i < n && line.codeUnitAt(i) == _openParen) {
      i++;
    }
    while (true) {
      i = s.endWhile(_inPattern, i);
      final j = s.endWhile(_isSpace, i);
      if (j < n && line.codeUnitAt(j) == _bar) {
        i = s.endWhile(_isSpace, j + 1);
        continue;
      }
      if (i < n && line.codeUnitAt(i) == _closeParen) {
        return i + 1;
      }
      _noPatternBefore = i;
      return -1;
    }
  }

  /// Emits a case pattern where a command would start and returns whether
  /// there is one.
  bool _casePattern() {
    if (s.pos < _noPatternBefore) {
      return false;
    }
    final end = _patternEnd();
    if (end < 0) {
      return false;
    }
    while (s.pos < end - 1) {
      final c = s.current;
      if (c == _bar || c == _openParen) {
        s.emitLength(c == _bar ? TokenKind.operator : TokenKind.punctuation, 1);
      } else {
        s.emit(
          TokenKind.plain,
          s.endWhile((unit) => unit != _bar).clamp(s.pos, end - 1),
        );
      }
    }
    s.emitLength(TokenKind.punctuation, 1);
    return true;
  }

  /// Lexes `<<` or `<<-` and the delimiter of the heredoc it opens.
  void _heredocStart() {
    final strip = s.peek(2) == _dash;
    s.emitLength(TokenKind.operator, strip ? 3 : 2);
    s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
    final start = s.pos;
    final end = s.endWhile(
      (unit) =>
          !TokenScanner.isBlank(unit) &&
          !_isControl(unit) &&
          unit != _less &&
          unit != _greater &&
          unit != _openParen &&
          unit != _closeParen,
    );
    if (end == start) {
      return;
    }
    final word = s.line.substring(start, end);
    final delimiter = word.replaceAll(_quoting, '');
    s.emit(TokenKind.string, end);
    if (delimiter.isNotEmpty) {
      // a delimiter in quotes that names a language (`<<'JSON'`) holds it
      var lang = 0;
      if (word != delimiter) {
        final language = s.registry.byName(delimiter);
        if (language != null && language != Language.plain) {
          lang = s.registry.idOf(language) + 1;
        }
      }
      heredocs.add((
        delimiter,
        (strip ? _stripTabs : 0) | (word != delimiter ? _literal : 0),
        lang,
      ));
    }
  }

  /// Lexes what starts with `$` at the position: a substitution or
  /// arithmetic that opens a frame above [outer], which it returns, or a
  /// variable, an ANSI-C string or a `$` alone, for which it returns null.
  LexStateNode? _dollarFrame(LexStateNode? outer) {
    final next = s.peek(1);
    if (next == _openParen && s.peek(2) == _openParen) {
      s.emitLength(TokenKind.punctuation, 3);
      return s.states.node(_arithmetic, parent: outer);
    }
    if (next == _openParen) {
      s.emitLength(TokenKind.punctuation, 2);
      commandStarts = true;
      return s.states.node(_command, parent: outer);
    }
    if (next == _quote && outer?.mode != _double && outer?.mode != _heredoc) {
      s.emitLength(TokenKind.string, 2);
      return s.states.node(_ansi, parent: outer);
    }
    _variable();
    return null;
  }

  /// Emits the variable or parameter expansion at the position, or a `$`
  /// alone as plain.
  void _variable() {
    final line = s.line;
    final next = s.peek(1);
    if (next == _openBrace) {
      var depth = 0;
      var inSingle = false;
      var inDouble = false;
      var i = s.pos + 1;
      for (; i < line.length; i++) {
        final unit = line.codeUnitAt(i);
        if (!inSingle && unit == _backslash) {
          i++;
          continue;
        }
        if (!inDouble && unit == _quote) {
          inSingle = !inSingle;
          continue;
        }
        if (!inSingle && unit == _doubleQuote) {
          inDouble = !inDouble;
          continue;
        }
        if (!inSingle && !inDouble) {
          if (unit == _openBrace) {
            depth++;
          } else if (unit == _closeBrace && --depth == 0) {
            break;
          }
        }
      }
      s.emit(TokenKind.variable, i < line.length ? i + 1 : line.length);
    } else if (TokenScanner.isIdentifierStart(next)) {
      s.emit(
        TokenKind.variable,
        s.endWhile(TokenScanner.isIdentifierPart, s.pos + 1),
      );
    } else if (_isSpecialParameter(next)) {
      s.emitLength(TokenKind.variable, 2);
    } else {
      s.emitLength(TokenKind.plain, 1);
    }
  }

  /// Emits a backslash and the character it escapes, or the backslash
  /// alone at the end of the line.
  void _escape() => s.emit(TokenKind.escape, s.characterEnd(s.pos + 1));

  /// Lexes a string in double quotes or the body of a heredoc ([frame]),
  /// with what expands in it, up to where it ends or a substitution opens,
  /// and returns the frame lexing goes on in.
  LexStateNode? expanding(LexStateNode frame) {
    final quoted = frame.mode == _double;
    while (!s.atEnd) {
      s.emit(
        TokenKind.string,
        s.endWhile(
          (unit) =>
              unit != _backslash &&
              unit != _dollar &&
              unit != _backtick &&
              (!quoted || unit != _doubleQuote),
        ),
      );
      final c = s.current;
      if (c == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return frame.parent;
      } else if (c == _backslash) {
        final next = s.peek(1);
        if (next < 0 ||
            next == _dollar ||
            next == _backtick ||
            next == _backslash ||
            quoted && next == _doubleQuote) {
          _escape();
        } else {
          s.emit(TokenKind.string, s.characterEnd(s.pos + 1));
        }
      } else if (c == _backtick) {
        s.emitLength(TokenKind.punctuation, 1);
        commandStarts = true;
        return s.states.node(_backquote, parent: frame);
      } else if (c == _dollar) {
        final opened = _dollarFrame(frame);
        if (opened != null) {
          return opened;
        }
      }
    }
    return frame;
  }

  /// Lexes a string in single quotes ([frame]) up to where it ends.
  LexStateNode? single(LexStateNode frame) {
    final close = s.indexOf("'");
    s.emit(TokenKind.string, close < 0 ? s.line.length : close + 1);
    return close < 0 ? frame : frame.parent;
  }

  /// Lexes a string of `$'…'` ([frame]), with its escapes, up to where it
  /// ends.
  LexStateNode? ansi(LexStateNode frame) {
    while (!s.atEnd) {
      s.emit(
        TokenKind.string,
        s.endWhile((unit) => unit != _quote && unit != _backslash),
      );
      if (s.current == _quote) {
        s.emitLength(TokenKind.string, 1);
        return frame.parent;
      }
      if (s.current == _backslash) {
        _escape();
      }
    }
    return frame;
  }

  /// Lexes arithmetic ([frame]) up to where it closes or a frame opens in
  /// it, and returns the frame lexing goes on in.
  LexStateNode? arithmetic(LexStateNode frame) {
    var current = frame;
    while (!s.atEnd) {
      final c = s.current;
      if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
      } else if (TokenScanner.isDigit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (TokenScanner.isIdentifierStart(c)) {
        s.emit(TokenKind.variable, s.endWhile(TokenScanner.isIdentifierPart));
      } else if (c == _dollar) {
        final opened = _dollarFrame(current);
        if (opened != null) {
          return opened;
        }
      } else if (c == _openParen) {
        s.emitLength(TokenKind.punctuation, 1);
        current = current.withFlags(current.flags + 1);
      } else if (c == _closeParen) {
        if (current.flags == 0 && s.peek(1) == _closeParen) {
          s.emitLength(TokenKind.punctuation, 2);
          commandStarts = false;
          return current.parent;
        }
        s.emitLength(TokenKind.punctuation, 1);
        if (current.flags > 0) {
          current = current.withFlags(current.flags - 1);
        }
      } else if (_isArithmeticOperator(c)) {
        s.emitLength(TokenKind.operator, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return current;
  }
}

/// Whether a word starts after [unit], for a `#` to start a comment.
bool _wordStarts(int unit) =>
    unit < 0 ||
    TokenScanner.isBlank(unit) ||
    _isControl(unit) ||
    unit == _openParen ||
    unit == _closeParen ||
    unit == _backtick;

/// Whether a number may start after [unit].
bool _numberStarts(int unit) =>
    _wordStarts(unit) || unit == _less || unit == _greater || unit == 0x3D;

/// Whether [unit] ends a word.
bool _endsWord(int unit) =>
    TokenScanner.isBlank(unit) ||
    _isControl(unit) ||
    unit == _less ||
    unit == _greater ||
    unit == _openParen ||
    unit == _closeParen ||
    unit == _backtick;

/// Whether [unit] goes on a word lexed as one token.
bool _inWord(int unit) =>
    !_endsWord(unit) &&
    unit != _quote &&
    unit != _doubleQuote &&
    unit != _backslash &&
    unit != _dollar;

bool _isControl(int unit) =>
    unit == _semicolon || unit == _ampersand || unit == _bar;

bool _isRedirection(int unit) =>
    unit == _less || unit == _greater || unit == _ampersand;

const _hash = 0x23;
const _backslash = 0x5C;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _backtick = 0x60;
const _dollar = 0x24;
const _openParen = 0x28;
const _closeParen = 0x29;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
const _less = 0x3C;
const _greater = 0x3E;
const _ampersand = 0x26;
const _semicolon = 0x3B;
const _bar = 0x7C;
const _dash = 0x2D;
