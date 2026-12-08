/// Makefiles.
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import '../word_set.dart';
import 'put.dart';

/// GNU make: comments, directives (`include`, `ifeq`, `define` …), the names
/// of assignments (`NAME := value`, with `export` or `override` before),
/// rules with their targets as keys (`.PHONY` and its kin keywords) and
/// prerequisites, `$(X)`, `${X}` and `$@` variables and `$$` escapes, and
/// recipes: a recipe line is handed to the Bash lexer (as the registry has
/// it), after its `@`, `-` and `+`.
///
/// A backslash at the end of a line carries the line on, a comment's too;
/// the lines of a recipe that are carried on are the shell's. The body of a
/// `define`, which nests, is text to its `endef`.
const makefileLanguage = Language(
  name: 'makefile',
  aliases: ['make', 'mk'],
  extensions: ['mk', 'mak'],
  fileNames: ['makefile', 'gnumakefile'],
  lexer: _MakeLexer(),
);

// The modes of the frames of the state: the rest of a line carried on, its
// flags what the line was (text, a comment, prerequisites); a recipe
// carried on, which holds the shell lexer; the body of a `define`, its
// flags how many are open.
const _continued = 0;
const _recipe = 1;
const _define = 2;

const _text = 0;
const _commentKind = 1;
const _prerequisites = 2;

const _tab = 0x09;
const _hash = 0x23;
const _dollar = 0x24;
const _backslash = 0x5C;
const _colon = 0x3A;
const _semicolon = 0x3B;
const _equals = 0x3D;
const _plus = 0x2B;
const _minus = 0x2D;
const _question = 0x3F;
const _bang = 0x21;
const _at = 0x40;
const _pipe = 0x7C;
const _dot = 0x2E;
const _underscore = 0x5F;
const _openParen = 0x28;
const _closeParen = 0x29;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;

/// The end of a guest that is never the host's: the shell of a recipe goes
/// on to the end of its lines.
const RawEmbedExit _recipeEnd = _RecipeEnd();

final class _RecipeEnd extends RawEmbedExit {
  const _RecipeEnd();

  @override
  int findExit(String line, int from, int limit, LexStateNode hostFrame) =>
      limit;
}

/// The directives of GNU make that stand at the start of a line.
final _directives = WordSet.split(
  'include -include sinclude ifeq ifneq ifdef ifndef else endif define endef '
  'undefine vpath unexport export override private',
);

/// The directives that may stand before an assignment: `export CC := gcc`.
final _modifiers = WordSet.split('export override private');

final class _MakeLexer extends Lexer {
  const _MakeLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    final frame = s.states[state];
    final line = _Line(s);
    final next = switch (frame?.mode) {
      _define => line.defineBody(frame!),
      _recipe => line.shell(frame),
      _continued => line.continued(frame!.flags),
      _ => line.start(),
    };
    return s.states.idOf(next);
  }
}

final class _Line {
  _Line(this.s);

  final TokenScanner s;

  /// Whether a comment was met: a line carried on after it is a comment.
  var _commented = false;

  /// The frame after a line of [kind], which a backslash at its end carries
  /// on; null where it does not.
  LexStateNode? _more(int kind) => _carriedOn()
      ? s.states.node(_continued, flags: _commented ? _commentKind : kind)
      : null;

  /// Whether the line ends in a backslash no other backslash escapes.
  bool _carriedOn() {
    final line = s.line;
    var i = line.length;
    while (i > 0 && line.codeUnitAt(i - 1) == _backslash) {
      i--;
    }
    return (line.length - i).isOdd;
  }

  /// The first line of a logical line.
  LexStateNode? start() {
    final line = s.line;
    if (line.isNotEmpty && line.codeUnitAt(0) == _tab) {
      return recipe(1);
    }
    var p = s.endWhile(TokenScanner.isBlank);
    if (p >= line.length) {
      return null;
    }
    if (line.codeUnitAt(p) == _hash) {
      s.put(TokenKind.comment, p, line.length);
      _commented = true;
      return _more(_commentKind);
    }
    // `export`, `override` and `private` before an assignment
    while (true) {
      final word = _wordEnd(p);
      if (word > p &&
          word < line.length &&
          TokenScanner.isBlank(line.codeUnitAt(word)) &&
          _modifiers.has(line, p, word)) {
        final next = s.endWhile(TokenScanner.isBlank, word);
        if (next < line.length && line.codeUnitAt(next) != _hash) {
          s.put(TokenKind.keyword, p, word);
          p = next;
          continue;
        }
      }
      break;
    }
    if (_assignment(p)) {
      return _more(_text);
    }
    final word = _wordEnd(p);
    if (word > p &&
        (word == line.length || TokenScanner.isBlank(line.codeUnitAt(word))) &&
        _directives.has(line, p, word)) {
      return _directive(p, word);
    }
    final colon = _colonAt(p);
    if (colon >= 0) {
      return _rule(p, colon);
    }
    _textTo(p, line.length);
    return _more(_text);
  }

  /// A line of a logical line carried on, of a [kind].
  LexStateNode? continued(int kind) {
    final line = s.line;
    if (kind == _commentKind) {
      s.emitRest(TokenKind.comment);
      _commented = true;
      return _more(_commentKind);
    }
    final semicolon = _textTo(
      0,
      line.length,
      prerequisites: kind == _prerequisites,
    );
    if (semicolon < line.length) {
      return _afterSemicolon(semicolon);
    }
    return _more(kind);
  }

  /// A line of the body of the `define` of [frame].
  LexStateNode? defineBody(LexStateNode frame) {
    final line = s.line;
    final p = s.endWhile(TokenScanner.isBlank);
    if (p >= line.length) {
      return frame;
    }
    final word = _wordEnd(p);
    var depth = frame.flags;
    if (_is(line, p, word, 'endef')) {
      depth--;
      s.put(TokenKind.keyword, p, word);
      return depth == 0 ? null : frame.withFlags(depth);
    }
    if (_is(line, p, word, 'define')) {
      depth++;
    }
    _textTo(p, line.length);
    return frame.withFlags(depth);
  }

  static bool _is(String line, int from, int to, String word) =>
      to - from == word.length && line.startsWith(word, from);

  /// The end of the word at [from]: letters and `-`, which a directive is
  /// written in.
  int _wordEnd(int from) {
    final line = s.line;
    var j = from;
    if (j < line.length && line.codeUnitAt(j) == _minus) {
      j++;
    }
    return s.endWhile((c) => (c | 0x20) >= 0x61 && (c | 0x20) <= 0x7A, j);
  }

  /// A directive's word, which ends at [wordEnd], and the text after it.
  /// After `else` there may be a condition (`else ifeq …`), which is a
  /// directive too; after `define` the name defined is a key.
  LexStateNode? _directive(int from, int wordEnd) {
    final line = s.line;
    s.put(TokenKind.keyword, from, wordEnd);
    final p = s.endWhile(TokenScanner.isBlank, wordEnd);
    if (_is(line, from, wordEnd, 'else')) {
      final next = _wordEnd(p);
      if (next > p &&
          (next == line.length ||
              TokenScanner.isBlank(line.codeUnitAt(next))) &&
          _directives.has(line, p, next)) {
        return _directive(p, next);
      }
      _textTo(p, line.length);
    } else if (_is(line, from, wordEnd, 'define')) {
      final nameEnd = s.endWhile((c) => !TokenScanner.isBlank(c), p);
      s.put(TokenKind.key, p, nameEnd);
      _textTo(nameEnd, line.length);
      return s.states.node(_define, flags: 1);
    } else {
      _textTo(p, line.length);
    }
    return _more(_text);
  }

  /// The `:` of a rule from [from]: the first outside a reference, or -1.
  int _colonAt(int from) {
    final line = s.line;
    var j = from;
    while (j < line.length) {
      final c = line.codeUnitAt(j);
      if (c == _dollar) {
        j = _refEnd(j, line.length);
      } else if (c == _colon) {
        return j;
      } else if (c == _hash || c == _semicolon) {
        return -1;
      } else {
        j++;
      }
    }
    return -1;
  }

  /// Where the reference whose `$` is at [at] ends: `$(…)` and `${…}` to
  /// their closing bracket, the same kind nested counted, and a `$` with
  /// one character.
  int _refEnd(int at, int to) {
    final line = s.line;
    final open = at + 1 < to ? line.codeUnitAt(at + 1) : -1;
    if (open == _openParen || open == _openBrace) {
      final close = open == _openParen ? _closeParen : _closeBrace;
      var depth = 1;
      var j = at + 2;
      while (j < to && depth > 0) {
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
    return open == -1 ? at + 1 : s.characterEnd(at + 1);
  }

  /// An assignment at [from], and whether there is one: a name, an operator
  /// and a value, the name to the first `=` that no colon of a rule comes
  /// before.
  bool _assignment(int from) {
    final line = s.line;
    final to = line.length;
    var j = from;
    var operator = -1;
    var operatorEnd = -1;
    while (j < to && operator == -1) {
      final c = line.codeUnitAt(j);
      if (c == _dollar) {
        j = _refEnd(j, to);
      } else if (c == _equals) {
        operator = j;
        operatorEnd = j + 1;
      } else if ((c == _plus || c == _question || c == _bang) &&
          j + 1 < to &&
          line.codeUnitAt(j + 1) == _equals) {
        operator = j;
        operatorEnd = j + 2;
      } else if (c == _colon) {
        var k = j;
        while (k < to && line.codeUnitAt(k) == _colon) {
          k++;
        }
        if (k < to && line.codeUnitAt(k) == _equals && k - j <= 3) {
          operator = j;
          operatorEnd = k + 1;
        } else {
          return false;
        }
      } else if (c == _hash || c == _semicolon) {
        return false;
      } else {
        j++;
      }
    }
    if (operator == -1) {
      return false;
    }
    var nameEnd = operator;
    while (nameEnd > from &&
        TokenScanner.isBlank(line.codeUnitAt(nameEnd - 1))) {
      nameEnd--;
    }
    if (nameEnd == from) {
      return false;
    }
    _names(from, nameEnd, TokenKind.key);
    s.put(TokenKind.punctuation, operator, operatorEnd);
    _textTo(operatorEnd, to);
    return true;
  }

  /// `[from, to)` as names: each word's own characters of [kind], and its
  /// references variables.
  void _names(int from, int to, TokenKind kind) {
    final line = s.line;
    var j = from;
    var run = -1;
    while (j < to) {
      final c = line.codeUnitAt(j);
      if (c == _dollar) {
        if (run >= 0) {
          s.put(kind, run, j);
          run = -1;
        }
        final stop = _refEnd(j, to);
        _reference(j, stop);
        j = stop;
      } else if (TokenScanner.isBlank(c)) {
        if (run >= 0) {
          s.put(kind, run, j);
          run = -1;
        }
        j++;
      } else {
        if (run < 0) {
          run = j;
        }
        j++;
      }
    }
    if (run >= 0) {
      s.put(kind, run, j);
    }
  }

  /// The reference `[from, to)`: `$$` is an escape, anything else a
  /// variable.
  void _reference(int from, int to) {
    if (to - from == 2 && s.line.codeUnitAt(from + 1) == _dollar) {
      s.put(TokenKind.escape, from, to);
    } else if (to - from > 1) {
      s.put(TokenKind.variable, from, to);
    }
  }

  /// `targets: prerequisites ; recipe` with the first colon at [colon].
  LexStateNode? _rule(int from, int colon) {
    final line = s.line;
    _targets(from, colon);
    var after = colon + 1;
    if (after < line.length && line.codeUnitAt(after) == _colon) {
      after++;
    }
    s.put(TokenKind.punctuation, colon, after);
    final p = s.endWhile(TokenScanner.isBlank, after);
    if (_assignment(p)) {
      return _more(_text);
    }
    final semicolon = _textTo(p, line.length, prerequisites: true);
    if (semicolon < line.length) {
      return _afterSemicolon(semicolon);
    }
    return _more(_prerequisites);
  }

  /// The recipe after the `;` at [semicolon] of a rule's line.
  LexStateNode? _afterSemicolon(int semicolon) {
    s.put(TokenKind.punctuation, semicolon, semicolon + 1);
    return recipe(s.endWhile(TokenScanner.isBlank, semicolon + 1));
  }

  /// The targets of a rule, up to [to]: keys, the special ones keywords.
  void _targets(int from, int to) {
    final line = s.line;
    var j = from;
    while (j < to) {
      if (TokenScanner.isBlank(line.codeUnitAt(j))) {
        j++;
        continue;
      }
      var stop = j;
      while (stop < to && !TokenScanner.isBlank(line.codeUnitAt(stop))) {
        stop = line.codeUnitAt(stop) == _dollar ? _refEnd(stop, to) : stop + 1;
      }
      if (_isSpecialTarget(j, stop)) {
        s.put(TokenKind.keyword, j, stop);
      } else {
        _names(j, stop, TokenKind.key);
      }
      j = stop;
    }
  }

  /// `.PHONY`, `.DEFAULT`, `.SUFFIXES`: a dot, and upper case.
  bool _isSpecialTarget(int from, int to) {
    final line = s.line;
    if (to - from < 2 || line.codeUnitAt(from) != _dot) {
      return false;
    }
    for (var j = from + 1; j < to; j++) {
      final c = line.codeUnitAt(j);
      if ((c < 0x41 || c > 0x5A) && c != _underscore) {
        return false;
      }
    }
    return true;
  }

  /// A recipe line's text from [from]: its `@`, `-` and `+`, then the
  /// shell's. The frame the line ends in: the shell's, when a backslash
  /// carries the recipe on.
  LexStateNode? recipe(int from) {
    final line = s.line;
    var p = from;
    while (p < line.length) {
      final c = line.codeUnitAt(p);
      if (c == _at || c == _minus || c == _plus) {
        s.put(TokenKind.punctuation, p, p + 1);
      } else if (!TokenScanner.isBlank(c)) {
        break;
      }
      p++;
    }
    s.emit(TokenKind.plain, p);
    return shell(null);
  }

  /// The rest of the line as the shell's, in the [frame] of a recipe carried
  /// on, none for the first line of one.
  LexStateNode? shell(LexStateNode? frame) {
    final carried = _carriedOn();
    final bash = s.registry.byName('bash');
    if (bash == null || bash == Language.plain || s.atEnd) {
      s.emitRest(TokenKind.plain);
      return carried ? frame ?? s.states.node(_continued) : null;
    }
    final host =
        frame ?? s.states.node(_recipe, lang: s.registry.idOf(bash) + 1);
    final next = s.embed(bash.lexer, host, _recipeEnd);
    return carried ? next : null;
  }

  /// `[from, to)` as text: references are variables, `$$` an escape, and a
  /// `#` that no backslash precedes a comment to the end. With
  /// [prerequisites] a `|` is punctuation and a `;` ends the text: the
  /// result is where it stopped, the `;`, or [to].
  int _textTo(int from, int to, {bool prerequisites = false}) {
    final line = s.line;
    var j = from;
    while (j < to) {
      final c = line.codeUnitAt(j);
      if (c == _dollar) {
        final stop = _refEnd(j, to);
        _reference(j, stop);
        j = stop;
      } else if (c == _backslash) {
        j += 2;
      } else if (c == _hash) {
        s.put(TokenKind.comment, j, to);
        _commented = true;
        return to;
      } else if (prerequisites && c == _semicolon) {
        return j;
      } else if (prerequisites && c == _pipe) {
        s.put(TokenKind.punctuation, j, j + 1);
        j++;
      } else {
        j++;
      }
    }
    return to;
  }
}
