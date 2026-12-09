/// What a language is made of: a [Lexer] that splits a line into tokens with
/// a [TokenScanner], states that nest ([LexStateNode]), and the [Language] that
/// names it.
/// @docImport 'registry.dart';
library;

import 'dart:typed_data';

import 'registry.dart';
import 'state_table.dart';
import 'token.dart';
import 'word_set.dart';

/// Splits source of one language into tokens a line at a time.
///
/// [lexLine] gets a line and the [StateId] the line before ended in and
/// returns the one this one ends in: inside a block comment, a string
/// that spans lines, a heredoc. The states are made in the scanner's
/// [TokenScanner.states], each held once, so two states are the same
/// exactly when their ids are; [StateId.root] is where the source starts
/// and what nothing open is. Two equal states must lex the next line alike,
/// and a state carries no more than the lines after it need, so that a
/// state an edit did not change stays equal.
///
/// A lexer keeps nothing between calls: one instance, a `const` one, lexes
/// any number of sources.
///
/// A language that holds another (the `<script>` of a page, a Markdown
/// fence, the code of `${…}`) hands the guest its lines through
/// [TokenScanner.embed]: the guest is a [Lexer] too, its state lives in the
/// [LexStateNode.inner] of the host's frame and the [EmbedExit] says where
/// the guest ends. A guest lexes what it is given and knows nothing of
/// where it is embedded, but for the brackets of a [BalancedEmbedExit]
/// ([TokenScanner.balance]).
///
/// Adding a language is a file `lang/<name>.dart` that declares its lexer,
/// private, and `const <name>Language`, its [Language], whose doc names
/// what the lexer tells apart; and in `languages.dart` the file's import,
/// its export and an entry in `languages`. What nests across lines goes in
/// [LexStateNode]s (as in `lang/dart.dart` and `lang/bash.dart`), and the
/// docs of [TokenKind] say what each kind is for.
abstract class Lexer {
  /// A lexer, constant, as every lexer of this package is.
  const Lexer();

  /// Lexes the line [s] holds, which starts in [state], from
  /// [TokenScanner.pos] 0 to its end, and returns the state it ends in.
  /// Whatever it leaves unlexed at the end of the line is
  /// [TokenKind.plain].
  StateId lexLine(TokenScanner s, StateId state);
}

/// How a guest language embedded in a host ends, which the host passes to
/// [TokenScanner.embed]: a [RawEmbedExit] is the host's text that ends the
/// guest wherever the guest is, a [BalancedEmbedExit] a closing bracket the
/// guest finds in its own code.
sealed class EmbedExit {
  const EmbedExit();
}

/// An end of the guest that is the host's delimiter and wins over what the
/// guest is lexing: the `</script>` that ends a script even inside one of
/// its strings, the closing fence of Markdown code, the delimiter line of a
/// heredoc. [findExit] bounds the guest's text before the guest lexes it,
/// so the guest sees the line only up to the delimiter.
abstract base class RawEmbedExit extends EmbedExit {
  /// An end of the guest that is a delimiter of the host.
  const RawEmbedExit();

  /// Where the guest ends in the line [s] reads, at or after [from] and
  /// before [limit], that is where the host's delimiter starts; [limit]
  /// when the guest goes on past this line. [hostFrame] is the frame of the
  /// host that embeds the guest, whose [LexStateNode.flags] and
  /// [LexStateNode.text] hold what tells the delimiter (the word of a
  /// heredoc, the length of a fence). Looks through the text once, from
  /// [from]: no pattern that backtracks.
  int findExit(
    TokenScanner s,
    int from,
    int limit,
    LexStateNode hostFrame,
  );
}

/// An end of the guest that is the closing bracket of the code the host
/// opened with an `openChar`: `}` of `${`, `)` of `$(`. The guest tells it
/// from the same bracket in a string, a comment or a regular expression
/// because it counts brackets only where it lexes code ([TokenScanner
/// .balance]), and the guest stops at the closer that nothing it opened
/// matches.
final class BalancedEmbedExit extends EmbedExit {
  /// The end of a guest: the [closeChar] that closes what [openChar] opens
  /// not.
  const BalancedEmbedExit({required this.openChar, required this.closeChar});

  /// The code unit of the opening bracket the guest counts.
  final int openChar;

  /// The code unit of the closing bracket the guest ends at, unmatched.
  final int closeChar;
}

/// A line of source being lexed: [line], the position [pos] lexing has
/// reached, and the tokens before it, which [emit] adds.
///
/// A lexer looks at the code units at and around [pos] ([current],
/// [peek], [startsWith], [match]), finds where a token ends ([endWhile],
/// [numberEnd], [indexOf]) and emits it, which moves [pos] to its end.
/// Tokens of one kind that follow each other are one token.
final class TokenScanner {
  /// A scanner of [line] at its start, no token emitted yet. A line longer
  /// than [maxTokenizedLineLength] is cut there (before a surrogate pair
  /// it would split): the scanner sees no more of it, so what is cut is
  /// plain.
  ///
  /// The states the lexer makes are in [states]: a table of its own unless
  /// one is given, which lines of one source share.
  TokenScanner(
    String line, [
    StateTable? states,
    LanguageRegistry? registry,
  ]) : states = states ?? StateTable(),
       registry = registry ?? LanguageRegistry.standard {
    _set(line, 0, line.length);
  }

  /// Where the lexer finds the languages it embeds by name, such as those
  /// of Markdown fences.
  final LanguageRegistry registry;

  /// A place for a lexer to keep what it learns of the line it lexes,
  /// which it and the guests it embeds on this line share: forgotten when
  /// the scanner starts on another line. A lexer reads it, uses what it
  /// finds if it is its own, and puts back what it found when it is done.
  Object? scratch;

  /// The table the states of the lines lexed with this scanner are made in.
  final StateTable states;

  /// The line, without its line break, cut at [maxTokenizedLineLength], as
  /// a string. A scanner started with [resetRange] makes it from the text
  /// the first time it is asked for, and not before: a lexer that reads
  /// the line through [current], [peek], [unitAt], [length], [startsWithAt],
  /// [startsWith], [endWhile], [indexOf] and [hasWord] makes none ([match]
  /// and the lexers that take [line] do). Each one made is counted in
  /// [linesSliced].
  String get line {
    final made = _made;
    if (made != null) {
      return made;
    }
    linesSliced++;
    return _made = _text.substring(_start, _start + _len);
  }

  /// How many times [line] cut a string out of the text of a range.
  var linesSliced = 0;

  // the text the line is in, and where: [_len] code units from [_start]
  var _text = '';
  var _start = 0;
  var _len = 0;
  // the line as a string, once it is one
  String? _made;

  void _set(String text, int start, int end) {
    _text = text;
    _start = start;
    var len = end - start;
    if (len > maxTokenizedLineLength) {
      final high = text.codeUnitAt(start + maxTokenizedLineLength - 1);
      len = high >= 0xD800 && high < 0xDC00
          ? maxTokenizedLineLength - 1
          : maxTokenizedLineLength;
    }
    _len = len;
    _made = start == 0 && len == text.length ? text : null;
  }

  /// The length of the line in UTF-16 code units.
  int get length => _len;

  /// The code unit at [index] of the line; -1 outside it.
  int unitAt(int index) =>
      index >= 0 && index < _len ? _text.codeUnitAt(_start + index) : -1;

  /// Whether [text] is at [index] of the line, whole.
  bool startsWithAt(String text, int index) =>
      index >= 0 &&
      index + text.length <= _len &&
      _text.startsWith(text, _start + index);

  /// Whether the word at [from] to [to] of the line starts with a capital
  /// letter ([startsWithCapital]).
  bool startsWithCapitalAt(int from, int to) =>
      startsWithCapital(_text, _start + from, _start + to);

  /// Whether the line from [from] to [to] is [word], without making the
  /// substring ([wordIs]).
  bool isWord(int from, int to, String word) =>
      to - from == word.length && _text.startsWith(word, _start + from);

  /// Whether the line has [lower], a word of ASCII lower case letters, at
  /// [at] in any ASCII case.
  bool hasLowerAt(String lower, int at) {
    if (at < 0 || at + lower.length > _len) {
      return false;
    }
    for (var i = 0; i < lower.length; i++) {
      final c = _text.codeUnitAt(_start + at + i);
      if ((c >= 0x41 && c <= 0x5A ? c | 0x20 : c) != lower.codeUnitAt(i)) {
        return false;
      }
    }
    return true;
  }

  /// Whether [words] has the word at [from] to [to] of the line.
  bool hasWord(WordSet words, int from, int to) =>
      words.has(_text, _start + from, _start + to);

  /// Starts on the next [line], the tokens of the last forgotten; the
  /// words kept for them are reused. [first] says it is the first line of
  /// its source ([isFirstLine]).
  void reset(String line, {bool first = false}) {
    _set(line, 0, line.length);
    _begin(first);
  }

  /// Starts on the next line as [reset] does, the line being the code units
  /// of [text] from [start] to [end]: no string is made of it unless a
  /// lexer asks for [line].
  void resetRange(String text, int start, int end, {bool first = false}) {
    RangeError.checkValidRange(start, end, text.length);
    _set(text, start, end);
    _begin(first);
  }

  void _begin(bool first) {
    _first = first;
    _pos = 0;
    _count = 0;
    scratch = null;
    _exit = null;
    _exited = false;
    _balance = 0;
  }

  /// Whether the line is the first of its source: where a construct that
  /// only starts a file may start, such as the front matter of a Markdown
  /// document. False for a scanner a caller [reset]s without saying so.
  bool get isFirstLine => _first;
  var _first = false;

  /// Where the next token starts: the end of the last one emitted.
  int get pos => _pos;
  var _pos = 0;

  // the packed tokens, [_count] of them: what the lexer emitted
  var _words = Uint32List(16);
  var _count = 0;

  /// The bytes of the buffer the tokens of a line are emitted into, which
  /// grows to the line with the most tokens lexed and is kept for the next
  /// (`Highlighter.retainedBytes` counts it).
  int get bufferBytes => _words.lengthInBytes;

  /// Lets go of the token buffer where a line has grown it past a few
  /// kilobytes, so that one line with many tokens does not keep it for the
  /// lines after; the tokens of the last line are not kept.
  void trim() {
    if (_words.length > _keptWords) {
      _words = Uint32List(16);
      _count = 0;
    }
  }

  static const _keptWords = 4096;

  // the brackets of the guest being lexed: its exit, how many it has open
  // and whether the unmatched closer was met
  BalancedEmbedExit? _exit;
  var _balance = 0;
  var _exited = false;
  var _embedDepth = 0;
  LexStateNode? _suspended;

  /// Lexes the rest of the line in the guest [lexer] embedded by [frame],
  /// a frame of the host whose [LexStateNode.inner] is the state the guest
  /// is in, from [pos] to where [exit] ends it or the line ends, emitting
  /// the guest's tokens, and returns the frame the host goes on in: the
  /// [frame] itself, with the guest's new state, when the guest goes on
  /// past this line, and [LexStateNode.parent] when it ended on this one,
  /// with [pos] at its end for the host to lex what closes it. What the
  /// guest leaves of the line unlexed is [TokenKind.plain].
  ///
  /// For a [BalancedEmbedExit] the count of open brackets is the frame's
  /// [LexStateNode.flags] and it is the guest that ends, by [balance].
  LexStateNode? embed(Lexer lexer, LexStateNode frame, EmbedExit exit) {
    if (_embedDepth >= StateTable.maxDepth) {
      // guests nested as deep as states may be are not entered: the rest
      // of the line is plain, as it is for a nesting a state cannot hold
      emitRest(TokenKind.plain);
      return frame;
    }
    _embedDepth++;
    final fullLength = _len;
    final fullMade = _made;
    final outerExit = _exit;
    final outerBalance = _balance;
    final outerExited = _exited;
    var rawEnd = fullLength;
    switch (exit) {
      case RawEmbedExit():
        rawEnd = exit.findExit(this, _pos, fullLength, frame);
        if (rawEnd < _pos || rawEnd > fullLength) {
          rawEnd = fullLength;
        }
        _exit = null;
      case BalancedEmbedExit():
        _exit = exit;
        _balance = frame.flags;
    }
    _exited = false;
    if (rawEnd < fullLength) {
      _len = rawEnd;
      _made = null;
    }
    final guest = lexer.lexLine(this, states.idOf(frame.inner));
    final ended = _exited || rawEnd < fullLength;
    emitRest(TokenKind.plain);
    final flags = exit is BalancedEmbedExit ? _balance : frame.flags;
    _embedDepth--;
    _len = fullLength;
    _made = fullMade;
    _exit = outerExit;
    _balance = outerBalance;
    _exited = outerExited;
    final resumed = frame.withInner(states[guest], flags: flags);
    // a guest a raw exit ended is not lost: the host may keep it
    _suspended = ended && exit is RawEmbedExit ? resumed : null;
    return ended ? frame.parent : resumed;
  }

  /// After an [embed] of a [RawEmbedExit] that ended the guest, the host's
  /// frame as it was, with the state the guest was in when the delimiter
  /// cut it off; null after any other [embed]. A host whose own code
  /// interrupts the guest (the `<?php ... ?>` of a page) makes this frame
  /// the parent of its own: when the code ends it returns to it, and
  /// [embed] goes on with the guest where it stopped. One way to suspend a
  /// guest and resume it, which nests as the states do, to
  /// [StateTable.maxDepth]. A host that does not read it drops the guest.
  LexStateNode? get suspended => _suspended;

  /// For a guest embedded with a [BalancedEmbedExit], called in code state
  /// (never in a string, a comment or a regular expression) at a code unit
  /// that is the exit's opening or closing bracket, before it is emitted:
  /// counts an opening bracket, and a closing one that matches one; at a
  /// closer nothing matches ends the line here (so [atEnd] is true) and
  /// returns true: the guest is to return, leaving the bracket to the host.
  /// False for any other code unit and when nothing is embedded.
  bool balance() {
    final exit = _exit;
    if (exit == null) {
      return false;
    }
    final c = current;
    if (c == exit.openChar) {
      _balance++;
    } else if (c == exit.closeChar) {
      if (_balance == 0) {
        _len = _pos;
        _made = null;
        _exited = true;
        return true;
      }
      _balance--;
    }
    return false;
  }

  /// Whether the whole line is lexed.
  bool get atEnd => _pos >= _len;

  /// The code unit at [pos]; -1 at the end of the line.
  int get current => _pos < _len ? _text.codeUnitAt(_start + _pos) : -1;

  /// The code unit [offset] units after [pos], or before it when negative;
  /// -1 outside the line.
  int peek(int offset) {
    final i = _pos + offset;
    return i >= 0 && i < _len ? _text.codeUnitAt(_start + i) : -1;
  }

  /// The end of the character that starts at [index]: [index] + 2 for a
  /// surrogate pair, else [index] + 1 (or [index] past the line's end).
  ///
  /// An escape that ends at this, after a backslash, takes the whole
  /// character, never half a pair.
  int characterEnd(int index) {
    if (index >= _len) {
      return index;
    }
    final unit = _text.codeUnitAt(_start + index);
    return unit >= 0xD800 && unit < 0xDC00 && index + 1 < _len
        ? index + 2
        : index + 1;
  }

  /// Whether [text] is at [pos] + [offset].
  bool startsWith(String text, [int offset = 0]) =>
      startsWithAt(text, _pos + offset);

  /// The end of the match of [pattern] at [pos]; -1 when it does not
  /// match there. [pattern] is matched on the text the line is in, from its
  /// place: it must not anchor (`^`, `$`) or look behind, which would see
  /// the text around the line. A match that runs past the end of the line
  /// is matched again on the line as a string ([line]).
  int match(Pattern pattern) {
    final m = pattern.matchAsPrefix(_text, _start + _pos);
    if (m == null) {
      return -1;
    }
    return m.end <= _start + _len
        ? m.end - _start
        : pattern.matchAsPrefix(line, _pos)?.end ?? -1;
  }

  /// The match of [pattern] at [pos] as [RegExp.matchAsPrefix] finds it, or
  /// null; where it ends in the line is [matchEnd]. Only its groups are
  /// good to read. The rules of [match] hold.
  RegExpMatch? matchRegExp(RegExp pattern) {
    var m = pattern.matchAsPrefix(_text, _start + _pos) as RegExpMatch?;
    if (m != null && m.end <= _start + _len) {
      matchEnd = m.end - _start;
      return m;
    }
    m = m == null ? null : pattern.matchAsPrefix(line, _pos) as RegExpMatch?;
    matchEnd = m?.end ?? -1;
    return m;
  }

  /// Where the match [matchRegExp] last returned ends in the line.
  var matchEnd = -1;

  /// Where [text] is next found from [from]; -1 when it is not.
  int indexFrom(String text, int from) {
    final at = _text.indexOf(text, _start + from);
    return at < 0 || at - _start + text.length > _len ? -1 : at - _start;
  }

  /// The code units of the line from [from] to [to], as a string.
  String substring(int from, int to) {
    RangeError.checkValidRange(from, to, _len);
    return _text.substring(_start + from, _start + to);
  }

  /// Where [text] is next found from [pos]; -1 when it is not.
  int indexOf(String text) => indexFrom(text, _pos);

  /// The first index from [from] (by default [pos]) whose code unit fails
  /// [test]; the length of the line when none does.
  int endWhile(bool Function(int unit) test, [int? from]) {
    var i = from ?? _pos;
    final text = _text;
    final end = _start + _len;
    i += _start;
    while (i < end && test(text.codeUnitAt(i))) {
      i++;
    }
    return i - _start;
  }

  /// The end of the number at [pos], as C-like languages write one:
  /// decimal with an optional fraction and exponent (`1`, `1.5`, `.5`,
  /// `1e-3`), or hexadecimal, binary or octal with a `0x`, `0b` or `0o`
  /// prefix; `_` may separate digits, and letters and digits right after
  /// it are a suffix it includes (`10u32`, `1n`, `2.0f`). [pos] when no
  /// number is there. A `.` is the number's only when a digit follows it,
  /// so `1.foo` and `1..2` end at the `1`.
  int numberEnd() {
    var i = _pos;
    final first = current;
    if (first == _zero && i + 1 < _len) {
      final prefix = unitAt(i + 1) | 0x20;
      if (prefix == 0x78 || prefix == 0x62 || prefix == 0x6F) {
        // 0x, 0b, 0o and the digits and suffix after them
        return endWhile(isIdentifierPart, i + 2);
      }
    }
    if (isDigit(first)) {
      i = endWhile(_isDigitOrSeparator, i);
    } else if (first != _dot || !isDigit(peek(1))) {
      return _pos;
    }
    if (_unit(i) == _dot && isDigit(_unit(i + 1))) {
      i = endWhile(_isDigitOrSeparator, i + 1);
    }
    if (_unit(i) | 0x20 == 0x65) {
      var j = i + 1;
      if (_unit(j) == 0x2B || _unit(j) == 0x2D) {
        j++;
      }
      if (isDigit(_unit(j))) {
        i = endWhile(_isDigitOrSeparator, j);
      }
    }
    return endWhile(isIdentifierPart, i);
  }

  /// Emits the text from [pos] to [end] as a token of [kind] and moves
  /// [pos] to [end]; nothing when [end] is [pos].
  void emit(TokenKind kind, int end) {
    assert(end >= _pos && end <= _len, 'emit to $end from $_pos');
    if (end <= _pos) {
      return;
    }
    if (_count > 0 && _words[_count - 1] & 0xFF == kind.index) {
      _words[_count - 1] = (end << 8) | kind.index;
    } else {
      if (_count == _words.length) {
        _words = Uint32List(_count * 2)..setRange(0, _count, _words);
      }
      _words[_count++] = (end << 8) | kind.index;
    }
    _pos = end;
  }

  /// Emits the next [length] code units as a token of [kind].
  void emitLength(TokenKind kind, int length) => emit(kind, _pos + length);

  /// Emits the rest of the line as a token of [kind].
  void emitRest(TokenKind kind) => emit(kind, _len);

  /// The tokens emitted so far as [LineTokens], a view of the scanner's own
  /// words that is good until the scanner is reset or emits again. The rest
  /// of the line they do not reach, a last plain token included, is the
  /// plain tail they leave implicit.
  LineTokens get packed {
    var count = _count;
    if (count > 0 && _words[count - 1] & 0xFF == TokenKind.plain.index) {
      count--;
    }
    return LineTokens(_words, 0, count);
  }

  /// The tokens of the line as [Token]s, the rest of it
  /// [TokenKind.plain] when it is not lexed to its end.
  List<Token> tokens() => packed.toTokens(line);

  int _unit(int i) => unitAt(i);

  /// Whether [unit] is an ASCII digit.
  static bool isDigit(int unit) => unit >= _zero && unit <= _zero + 9;

  /// Whether [unit] is an ASCII hexadecimal digit.
  static bool isHexDigit(int unit) =>
      isDigit(unit) || (unit | 0x20) >= 0x61 && (unit | 0x20) <= 0x66;

  /// Whether [unit] starts a name in most languages: an ASCII letter, `_`,
  /// or a code unit beyond ASCII.
  static bool isIdentifierStart(int unit) =>
      (unit | 0x20) >= 0x61 && (unit | 0x20) <= 0x7A ||
      unit == 0x5F ||
      unit >= 0x80;

  /// Whether [unit] goes on a name in most languages: what starts one, or
  /// an ASCII digit.
  static bool isIdentifierPart(int unit) =>
      isIdentifierStart(unit) || isDigit(unit);

  /// Whether [unit] is a space or a tab.
  static bool isBlank(int unit) => unit == 0x20 || unit == 0x09;

  static bool _isDigitOrSeparator(int unit) => isDigit(unit) || unit == 0x5F;
}

const _zero = 0x30;
const _dot = 0x2E;

/// A language that can be highlighted: its [name], the [aliases] it also
/// goes by, such as the names of Markdown code fences, the [extensions],
/// [fileNames] and [interpreters] a [LanguageRegistry] finds it by, and its
/// [lexer].
final class Language {
  /// A language called [name] and [aliases], none by default, all in lower
  /// case, lexed by [lexer], found for files by [extensions] (without the
  /// dot, such as `d.ts`), whole [fileNames] (such as `makefile`) and
  /// [interpreters] of a shebang line (such as `python3`), all in lower
  /// case.
  const Language({
    required this.name,
    required this.lexer,
    this.aliases = const [],
    this.extensions = const [],
    this.fileNames = const [],
    this.interpreters = const [],
  });

  /// Text without highlighting: each line a single plain token. What a
  /// name no language goes by falls back to.
  static const plain = Language(
    name: 'text',
    lexer: _PlainLexer(),
    aliases: ['plain', 'plaintext', 'txt'],
    extensions: ['txt'],
  );

  /// The name, in lower case.
  final String name;

  /// Other names, in lower case.
  final List<String> aliases;

  /// The extensions of the files in this language, in lower case, without
  /// the dot; a longer one (`blade.php`) wins over a shorter (`php`).
  final List<String> extensions;

  /// The names of whole files in this language, in lower case (`makefile`,
  /// `.gitignore`).
  final List<String> fileNames;

  /// The programs a `#!` line starts files in this language with, in lower
  /// case (`python3`, `bash`).
  final List<String> interpreters;

  /// What splits the language's lines into tokens.
  final Lexer lexer;

  /// Whether this language is [name] or goes by it, in any case. Looks at
  /// each name in turn: a [LanguageRegistry] finds one in one step.
  bool isNamed(String name) {
    final lower = name.toLowerCase();
    return lower == this.name || aliases.contains(lower);
  }

  @override
  String toString() => 'Language($name)';
}

/// The lexer of [Language.plain].
final class _PlainLexer extends Lexer {
  const _PlainLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) => StateId.root;
}
