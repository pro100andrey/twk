/// Dockerfiles and Containerfiles.
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import '../word_set.dart';
import 'put.dart';

/// A Dockerfile or Containerfile: the instructions (in any case), their
/// `--flag=value` flags, the names `ENV`, `ARG` and `LABEL` define as keys,
/// `FROM image AS name`, words, quoted strings with their escapes and
/// `$VAR` and `${VAR}` variables, comments, and the parser directives
/// (`# syntax=…`, `# escape=…`, `# check=…`) as annotations.
///
/// An instruction goes on past a line that ends in the escape character (a
/// backslash, or a backtick after `# escape=\``), and comment and blank
/// lines among its lines are left out of it. What follows `RUN`, `CMD`,
/// `ENTRYPOINT` and `SHELL` is the shell's, handed to the `bash` language
/// of the registry, and JSON's, `json`, in the exec form (`["a", "b"]`);
/// the line of `ONBUILD` and `HEALTHCHECK … CMD` is an instruction of its
/// own.
///
/// A heredoc of `RUN`, `COPY` or `ADD` (`<<EOF`) is a string, to its
/// delimiter's line; where the `RUN` is the heredoc alone (`RUN <<EOF`) the
/// body is a shell script, again `bash`'s.
const dockerfileLanguage = Language(
  name: 'dockerfile',
  aliases: ['docker', 'containerfile'],
  extensions: ['dockerfile', 'containerfile'],
  fileNames: ['dockerfile', 'containerfile'],
  lexer: _DockerLexer(),
);

// The modes of the frames of the state: an instruction that goes on, its
// flags what its lines are (a kind below) and the bits below; the body of a
// heredoc, its text the delimiter, its lang the language it holds if any
// (as the registry numbers them, plus one); the state of a file whose
// escape character is a backtick, which nothing else is open above.
const _continued = 0;
const _heredoc = 1;
const _ticks = 2;

// What the lines of a continued instruction are.
const _arguments = 0;
const _names = 1;
const _stage = 2;
const _shell = 3;
const _json = 4;
const _kinds = 0xF;

/// Flag: the escape character is a backtick.
const _tick = 0x10;

/// Flag: the instruction may open heredocs (`RUN`, `COPY`, `ADD`).
const _heredocs = 0x20;

/// Flag of a heredoc: `<<-`, its lines lose their leading tabs.
const _stripTabs = 0x40;

const _hash = 0x23;
const _dollar = 0x24;
const _backslash = 0x5C;
const _backtick = 0x60;
const _equals = 0x3D;
const _minus = 0x2D;
const _less = 0x3C;
const _tab = 0x09;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _openBracket = 0x5B;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
const _dot = 0x2E;

/// The end of a heredoc's guest: the line of the delimiter, wherever the
/// guest is.
const RawEmbedExit _heredocEnd = _HeredocEnd();

/// The end of an instruction's guest, which is never the host's: it ends
/// when the host says so.
const RawEmbedExit _never = _Never();

final class _HeredocEnd extends RawEmbedExit {
  const _HeredocEnd();

  @override
  int findExit(String line, int from, int limit, LexStateNode hostFrame) {
    var start = 0;
    if (hostFrame.flags & _stripTabs != 0) {
      while (start < line.length && line.codeUnitAt(start) == _tab) {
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

final class _Never extends RawEmbedExit {
  const _Never();

  @override
  int findExit(String line, int from, int limit, LexStateNode hostFrame) =>
      limit;
}

final _instructions = WordSet.split(
  'from run cmd label maintainer expose env add copy entrypoint volume user '
  'workdir arg onbuild stopsignal healthcheck shell',
  caseless: true,
);
final _shellForm = WordSet.split('run cmd entrypoint shell', caseless: true);
final _named = WordSet.split('env label arg', caseless: true);
final _copy = WordSet.split('copy add', caseless: true);

final class _DockerLexer extends Lexer {
  const _DockerLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    final frame = s.states[state];
    final line = _Line(s, frame);
    final next = switch (frame?.mode) {
      _heredoc => line.body(frame!),
      _continued => line.continued(frame!),
      _ => line.start(),
    };
    return s.states.idOf(next);
  }
}

final class _Line {
  _Line(this.s, LexStateNode? frame)
    : tick = switch (frame?.mode) {
        _ticks => true,
        _continued || _heredoc => frame!.flags & _tick != 0,
        _ => false,
      };

  final TokenScanner s;

  /// Whether the escape character is a backtick.
  bool tick;

  int get _escape => tick ? _backtick : _backslash;

  /// The state of nothing open.
  LexStateNode? get _idle => tick ? s.states.node(_ticks) : null;

  /// Whether the line ends in the escape character, blanks aside.
  bool _carriedOn() {
    final line = s.line;
    var j = line.length;
    while (j > 0 && TokenScanner.isBlank(line.codeUnitAt(j - 1))) {
      j--;
    }
    return j > 0 && line.codeUnitAt(j - 1) == _escape;
  }

  /// The first line of an instruction, or a comment or blank line between.
  LexStateNode? start() {
    final p = s.endWhile(TokenScanner.isBlank);
    if (p >= s.line.length) {
      return _idle;
    }
    if (s.line.codeUnitAt(p) == _hash) {
      _comment(p);
      return _idle;
    }
    return _instruction(p);
  }

  /// A comment line, or a parser directive.
  void _comment(int from) {
    final line = s.line;
    var j = s.endWhile(TokenScanner.isBlank, from + 1);
    final nameStart = j;
    j = s.endWhile(_isLetter, j);
    final name = line.substring(nameStart, j);
    j = s.endWhile(TokenScanner.isBlank, j);
    if (j < line.length &&
        line.codeUnitAt(j) == _equals &&
        (name == 'syntax' || name == 'escape' || name == 'check')) {
      if (name == 'escape') {
        j = s.endWhile(TokenScanner.isBlank, j + 1);
        if (j < line.length && line.codeUnitAt(j) == _backtick) {
          tick = true;
        }
      }
      s.put(TokenKind.annotation, from, line.length);
    } else {
      s.put(TokenKind.comment, from, line.length);
    }
  }

  static bool _isLetter(int c) => (c | 0x20) >= 0x61 && (c | 0x20) <= 0x7A;

  /// The instruction at [from], the rest of the line; the frame the line
  /// ends in.
  LexStateNode? _instruction(int from) {
    final line = s.line;
    final end = s.endWhile(_isLetter, from);
    if (!_instructions.has(line, from, end) ||
        end < line.length && !TokenScanner.isBlank(line.codeUnitAt(end))) {
      // not an instruction: plain, and carried on as it is
      return _end(_arguments);
    }
    s.put(TokenKind.keyword, from, end);
    final j = _flags(end);
    if (_shellForm.has(line, from, end)) {
      final run = _isWord(from, end, 'run');
      return _command(j, heredocs: run, script: run);
    }
    if (_isWord(from, end, 'onbuild')) {
      return _instruction(s.endWhile(TokenScanner.isBlank, j));
    }
    if (_isWord(from, end, 'healthcheck')) {
      final p = s.endWhile(TokenScanner.isBlank, j);
      final stop = s.endWhile(_isLetter, p);
      if (stop - p == 4 && _isNone(p)) {
        s.put(TokenKind.keyword, p, stop);
        return _end(_arguments);
      }
      return _instruction(p);
    }
    if (_isWord(from, end, 'from')) {
      _from(j);
      return _end(_stage);
    }
    final kind = _named.has(line, from, end) ? _names : _arguments;
    _words(j, kind == _names);
    return _end(kind, heredocs: _copy.has(line, from, end));
  }

  bool _isWord(int from, int to, String word) =>
      to - from == word.length &&
      s.line.substring(from, to).toLowerCase() == word;

  bool _isNone(int at) => s.line.substring(at, at + 4).toLowerCase() == 'none';

  /// The `--name=value` flags from [from], emitted; where they end, after
  /// the blanks.
  int _flags(int from) {
    final line = s.line;
    var j = from;
    while (true) {
      j = s.endWhile(TokenScanner.isBlank, j);
      if (j + 2 < line.length &&
          line.codeUnitAt(j) == _minus &&
          line.codeUnitAt(j + 1) == _minus &&
          TokenScanner.isIdentifierStart(line.codeUnitAt(j + 2))) {
        var k = s.endWhile(
          (c) => TokenScanner.isIdentifierPart(c) || c == _minus,
          j + 2,
        );
        s.put(TokenKind.key, j, k);
        if (k < line.length && line.codeUnitAt(k) == _equals) {
          s.put(TokenKind.punctuation, k, k + 1);
          k++;
          // the value to the next blank, which may hold variables
          final stop = s.endWhile((c) => !TokenScanner.isBlank(c), k);
          _words(k, false, to: stop);
          k = stop;
        }
        j = k;
      } else {
        return j;
      }
    }
  }

  /// `FROM image[:tag] [AS name]`.
  void _from(int from) {
    final line = s.line;
    var j = from;
    var stage = false;
    while (j < line.length) {
      j = s.endWhile(TokenScanner.isBlank, j);
      if (j >= line.length) {
        return;
      }
      if (line.codeUnitAt(j) == _escape) {
        j++;
        continue;
      }
      final k = s.endWhile((c) => !TokenScanner.isBlank(c), j);
      if (k - j == 2 &&
          (line.codeUnitAt(j) | 0x20) == 0x61 &&
          (line.codeUnitAt(j + 1) | 0x20) == 0x73) {
        s.put(TokenKind.keyword, j, k);
        stage = true;
      } else if (stage) {
        s.put(TokenKind.key, j, k);
        stage = false;
      } else {
        _words(j, false, to: k);
      }
      j = k;
    }
  }

  /// The shell form or exec form from [from]; where it is the heredoc alone
  /// ([script]) its body is a script.
  LexStateNode? _command(
    int from, {
    required bool heredocs,
    required bool script,
  }) {
    final line = s.line;
    final j = s.endWhile(TokenScanner.isBlank, from);
    if (j >= line.length) {
      return _end(_shell, heredocs: heredocs);
    }
    final isJson = line.codeUnitAt(j) == _openBracket;
    final guest = s.registry.byName(isJson ? 'json' : 'bash');
    if (guest == null || guest == Language.plain) {
      _words(j, false);
      return _end(_arguments, heredocs: heredocs);
    }
    s.emit(TokenKind.plain, j);
    final kind = isJson ? _json : _shell;
    final host = s.states.node(
      _continued,
      flags: _flagsOf(kind, heredocs: heredocs),
      lang: s.registry.idOf(guest) + 1,
    );
    return _guest(
      host,
      heredocs: heredocs,
      script: script && _isHeredocAlone(j),
    );
  }

  int _flagsOf(int kind, {bool heredocs = false}) =>
      kind | (tick ? _tick : 0) | (heredocs ? _heredocs : 0);

  /// Hands the rest of the line to the guest of [host]; the frame the line
  /// ends in: the host, with the guest's state, where the instruction goes
  /// on.
  LexStateNode? _guest(
    LexStateNode host, {
    required bool heredocs,
    bool script = false,
  }) {
    final next = s.embed(s.registry.at(host.lang - 1).lexer, host, _never);
    if (_carriedOn()) {
      return next;
    }
    return _afterInstruction(heredocs: heredocs, script: script);
  }

  /// Whether the command at [from] is a heredoc and nothing else:
  /// `<<[-]['"]WORD['"]`.
  bool _isHeredocAlone(int from) {
    final line = s.line;
    final open = _heredocAt(from);
    if (open == null) {
      return false;
    }
    return s.endWhile(TokenScanner.isBlank, open.end) >= line.length;
  }

  /// The frame after a line of [kind] that is not carried on past the
  /// instruction, or carried on.
  LexStateNode? _end(int kind, {bool heredocs = false}) {
    if (_carriedOn()) {
      return s.states.node(
        _continued,
        flags: _flagsOf(kind, heredocs: heredocs),
      );
    }
    return _afterInstruction(heredocs: heredocs);
  }

  /// The state after the last line of an instruction: the bodies of the
  /// heredocs it opens, the first on top.
  LexStateNode? _afterInstruction({
    required bool heredocs,
    bool script = false,
  }) {
    var frame = _idle;
    if (!heredocs) {
      return frame;
    }
    final line = s.line;
    final openers = <({int end, String word, bool tabs})>[];
    var j = 0;
    while (j + 2 < line.length) {
      if (line.codeUnitAt(j) == _less && line.codeUnitAt(j + 1) == _less) {
        final open = _heredocAt(j);
        if (open == null) {
          j += 2;
          continue;
        }
        openers.add(open);
        j = open.end;
      } else {
        j++;
      }
    }
    final bash = s.registry.byName('bash');
    for (var i = openers.length - 1; i >= 0; i--) {
      final open = openers[i];
      final guest = script && i == 0 && bash != null && bash != Language.plain
          ? s.registry.idOf(bash) + 1
          : 0;
      frame = s.states.node(
        _heredoc,
        flags: (tick ? _tick : 0) | (open.tabs ? _stripTabs : 0),
        text: open.word,
        parent: frame,
        lang: guest,
      );
    }
    return frame;
  }

  /// The heredoc opener at [at], `<<[-]['"]WORD['"]`, where the `<<` stands
  /// at the start of the line or after a blank; null where there is none.
  ({int end, String word, bool tabs})? _heredocAt(int at) {
    final line = s.line;
    if (!line.startsWith('<<', at) ||
        at > 0 && !TokenScanner.isBlank(line.codeUnitAt(at - 1))) {
      return null;
    }
    var k = at + 2;
    if (k < line.length && line.codeUnitAt(k) == _less) {
      return null; // `<<<`, a here-string
    }
    final tabs = k < line.length && line.codeUnitAt(k) == _minus;
    if (tabs) {
      k++;
    }
    final quote =
        k < line.length &&
            (line.codeUnitAt(k) == _quote || line.codeUnitAt(k) == _doubleQuote)
        ? line.codeUnitAt(k)
        : -1;
    if (quote != -1) {
      k++;
    }
    final start = k;
    k = s.endWhile((c) => TokenScanner.isIdentifierPart(c) || c == _dot, k);
    if (k == start) {
      return null;
    }
    final word = line.substring(start, k);
    if (quote != -1 && k < line.length && line.codeUnitAt(k) == quote) {
      k++;
    }
    return (end: k, word: word, tabs: tabs);
  }

  /// A line of the instruction of [frame] that goes on.
  LexStateNode? continued(LexStateNode frame) {
    final line = s.line;
    final kind = frame.flags & _kinds;
    final p = s.endWhile(TokenScanner.isBlank);
    if (p >= line.length || line.codeUnitAt(p) == _hash) {
      // a comment or blank line among the lines is left out by Docker
      s.put(TokenKind.comment, p, line.length);
      return frame;
    }
    final heredocs = frame.flags & _heredocs != 0;
    if (kind == _shell || kind == _json) {
      return _guest(frame, heredocs: heredocs);
    }
    _words(0, kind == _names, first: false);
    return _end(kind, heredocs: heredocs);
  }

  /// A line of the heredoc of [frame]: its delimiter, or its text.
  LexStateNode? body(LexStateNode frame) {
    if (frame.lang != 0) {
      // a script: the lines are the guest's, to the delimiter's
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
    final start = frame.flags & _stripTabs != 0
        ? s.endWhile((c) => c == _tab)
        : 0;
    s.emitRest(TokenKind.string);
    final line = s.line;
    return line.length - start == frame.text.length &&
            line.startsWith(frame.text, start)
        ? frame.parent
        : frame;
  }

  /// Words, strings and variables from [from] to [to] (the line's end); with
  /// [keys] a word that `=` follows is a key, and so is the first word of
  /// the instruction (`ENV A value`, `ARG A`) where it is [first].
  void _words(int from, bool keys, {int? to, bool first = true}) {
    final line = s.line;
    final stop = to ?? line.length;
    var j = from;
    var isFirst = first;
    var wantKeys = keys;
    while (j < stop) {
      final c = line.codeUnitAt(j);
      if (TokenScanner.isBlank(c)) {
        j++;
        continue;
      }
      if (c == _hash && _firstOnLine(j)) {
        s.put(TokenKind.comment, j, stop);
        return;
      }
      if (c == _doubleQuote || c == _quote) {
        j = _string(j, stop, c);
      } else if (c == _dollar) {
        j = _variable(j, stop);
      } else {
        var k = j;
        while (k < stop) {
          final d = line.codeUnitAt(k);
          if (TokenScanner.isBlank(d) ||
              d == _doubleQuote ||
              d == _quote ||
              d == _dollar ||
              d == _escape ||
              wantKeys && d == _equals) {
            break;
          }
          k++;
        }
        if (k == j) {
          // `=` that no key precedes, or a lone escape character
          if (c == _equals) {
            s.put(TokenKind.punctuation, j, j + 1);
          }
          k = j + 1;
        } else if (wantKeys && k < stop && line.codeUnitAt(k) == _equals) {
          s.put(TokenKind.key, j, k);
        } else if (wantKeys && isFirst) {
          s.put(TokenKind.key, j, k);
          wantKeys = false;
        } else if (_isNumber(j, k)) {
          s.put(TokenKind.number, j, k);
        }
        j = k;
      }
      isFirst = false;
    }
  }

  /// Where the line's first token starts, found once.
  late final int _lead = s.endWhile(TokenScanner.isBlank, 0);

  bool _firstOnLine(int j) => _lead == j;

  bool _isNumber(int from, int to) {
    for (var j = from; j < to; j++) {
      if (!TokenScanner.isDigit(s.line.codeUnitAt(j))) {
        return false;
      }
    }
    return true;
  }

  /// A quoted string at [from], to its closing quote or [to]: the escapes
  /// and variables of a double quoted one drawn; the end.
  int _string(int from, int to, int quote) {
    final line = s.line;
    var j = from + 1;
    while (j < to) {
      final c = line.codeUnitAt(j);
      if (c == quote) {
        j++;
        break;
      }
      if (quote == _doubleQuote && c == _backslash && j + 1 < to) {
        s.put(TokenKind.string, from, j);
        final stop = s.characterEnd(j + 1);
        s.put(TokenKind.escape, j, stop);
        j = stop;
      } else if (quote == _doubleQuote && c == _dollar) {
        final stop = _variableEnd(j, to);
        if (stop == j + 1) {
          j++;
        } else {
          s
            ..put(TokenKind.string, from, j)
            ..put(TokenKind.variable, j, stop);
          j = stop;
        }
      } else {
        j++;
      }
    }
    s.put(TokenKind.string, from, j);
    return j;
  }

  int _variable(int from, int to) {
    final stop = _variableEnd(from, to);
    if (stop > from + 1) {
      s.put(TokenKind.variable, from, stop);
    }
    return stop;
  }

  /// Where `$NAME` and `${NAME:-default}` at [at] end, or `at + 1`.
  int _variableEnd(int at, int to) {
    final line = s.line;
    final next = at + 1 < to ? line.codeUnitAt(at + 1) : -1;
    if (next == _openBrace) {
      var j = at + 2;
      var depth = 1;
      while (j < to && depth > 0) {
        final c = line.codeUnitAt(j);
        if (c == _openBrace) {
          depth++;
        } else if (c == _closeBrace) {
          depth--;
        }
        j++;
      }
      return j;
    }
    if (TokenScanner.isIdentifierStart(next)) {
      return s.endWhile(TokenScanner.isIdentifierPart, at + 2).clamp(0, to);
    }
    return at + 1;
  }
}
