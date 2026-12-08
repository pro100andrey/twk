/// Markdown.
///
/// @docImport '../registry.dart';
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import 'yaml.dart';

/// Markdown, as GitHub writes it: headings, block quotes, lists (with task
/// boxes), rules, tables, link reference definitions, HTML comments across
/// lines, and in a line code spans, strong and plain emphasis, links and
/// images (inline and by reference), autolinks and inline HTML tags.
///
/// A document that starts with a line of `---` has YAML front matter up to
/// the line of `---` or `...` that ends it, lexed as YAML.
///
/// A fenced block (three or more backticks or tildes, and an `info`
/// string) is lexed as the language its first word names, found in the
/// [LanguageRegistry] the lexer runs with (`TokenScanner.registry`), the
/// closing fence ending it wherever the code is, even inside a string of
/// it; a block whose language is none a registry knows is
/// [TokenKind.markupCode]. A fence goes on across lines, and so does what
/// a guest in it goes on with.
///
/// The marks of inline text are looked for within their line only, each
/// kind once past the point where a search found none, so a line of
/// unmatched marks costs as much as any other.
const markdownLanguage = Language(
  name: 'markdown',
  aliases: ['md', 'mkd', 'mdown'],
  extensions: ['md', 'markdown', 'mkd', 'mdown'],
  lexer: _MarkdownLexer(),
);

// The modes of the frames of the state: an HTML comment; a fenced block
// (flags: the length of its fence, `_tilde` when it is made of tildes;
// lang: the language of its code, as its registry numbers it, plus one,
// 0 for none).
const _htmlComment = 0;
const _fence = 1;
// the YAML front matter of a document that starts with `---`, a guest that
// a line of `---` or `...` ends
const _frontMatter = 2;

const _tilde = 0x10000;
const _fenceLength = 0xFFFF;

const _lookahead = 256;

const RawEmbedExit _fenceEnd = _FenceEnd();
const RawEmbedExit _frontMatterEnd = _FrontMatterEnd();

final class _MarkdownLexer extends Lexer {
  const _MarkdownLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    final line = _Line(s);
    if (frame == null && s.isFirstLine && _isFrontMatterMark(s.line, '---')) {
      s.emitRest(TokenKind.punctuation);
      return s.states.idOf(s.states.node(_frontMatter));
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _htmlComment => line.htmlComment(frame!),
        _fence => line.fenced(frame!),
        _frontMatter => line.frontMatter(frame!),
        _ => line.block(),
      };
    }
    return s.states.idOf(frame);
  }
}

/// The line that ends front matter, `---` or `...`.
final class _FrontMatterEnd extends RawEmbedExit {
  const _FrontMatterEnd();

  @override
  int findExit(String line, int from, int limit, LexStateNode hostFrame) =>
      from == 0 &&
          (_isFrontMatterMark(line, '---') || _isFrontMatterMark(line, '...'))
      ? 0
      : limit;
}

/// Whether [line] is [mark] and blanks.
bool _isFrontMatterMark(String line, String mark) {
  if (!line.startsWith(mark)) {
    return false;
  }
  for (var i = mark.length; i < line.length; i++) {
    if (!TokenScanner.isBlank(line.codeUnitAt(i))) {
      return false;
    }
  }
  return true;
}

/// The closing fence of a fenced block, which ends its code wherever the
/// code is.
final class _FenceEnd extends RawEmbedExit {
  const _FenceEnd();

  @override
  int findExit(String line, int from, int limit, LexStateNode hostFrame) =>
      from == 0 && _closesFence(line, hostFrame.flags) ? 0 : limit;
}

/// Whether [line] is all a closing fence for a fence of [flags]: blanks, at
/// least as many of its mark as it opened with, blanks.
bool _closesFence(String line, int flags) {
  final mark = flags & _tilde != 0 ? _tildeMark : _backtick;
  var i = 0;
  while (i < line.length && TokenScanner.isBlank(line.codeUnitAt(i))) {
    i++;
  }
  final start = i;
  while (i < line.length && line.codeUnitAt(i) == mark) {
    i++;
  }
  if (i - start < (flags & _fenceLength)) {
    return false;
  }
  while (i < line.length && TokenScanner.isBlank(line.codeUnitAt(i))) {
    i++;
  }
  return i == line.length;
}

/// A line being lexed.
final class _Line {
  _Line(this.s);

  final TokenScanner s;

  // Which marks a search found no closing mark of past [s.pos]: bits of
  // code spans by length (up to 31), then emphasis by mark and length.
  var _noCode = 0;
  var _noStar = 0;
  var _noUnderscore = 0;

  /// Lexes the HTML comment of [frame] up to its end or the end of the
  /// line.
  LexStateNode? htmlComment(LexStateNode frame) {
    final close = s.indexOf('-->');
    s.emit(TokenKind.comment, close < 0 ? s.line.length : close + 3);
    return close < 0 ? frame : frame.parent;
  }

  /// Lexes a line of the front matter of [frame]: the line that ends it, or
  /// YAML.
  LexStateNode? frontMatter(LexStateNode frame) {
    final next = s.embed(yamlLanguage.lexer, frame, _frontMatterEnd);
    if (identical(next, frame.parent)) {
      s.emitRest(TokenKind.punctuation);
    }
    return next;
  }

  /// Lexes a line of the fenced block of [frame]: the closing fence, or
  /// the code.
  LexStateNode? fenced(LexStateNode frame) {
    if (frame.lang == 0) {
      if (_closesFence(s.line, frame.flags)) {
        s.emitRest(TokenKind.markupCode);
        return frame.parent;
      }
      s.emitRest(TokenKind.markupCode);
      return frame;
    }
    final guest = s.registry.at(frame.lang - 1).lexer;
    final next = s.embed(guest, frame, _fenceEnd);
    if (identical(next, frame.parent)) {
      s.emitRest(TokenKind.markupCode);
    }
    return next;
  }

  /// Lexes a line of text at its start: by what block it opens, then
  /// the inline text of it; returns the frame lexing goes on in.
  LexStateNode? block() {
    final line = s.line;
    var indent = s.endWhile(TokenScanner.isBlank);
    s.emit(TokenKind.plain, indent);
    if (s.atEnd) {
      return null;
    }
    var c = s.current;
    // containers: quotes and list items, which a block may follow
    while (true) {
      if (c == _gt) {
        s.emitLength(TokenKind.punctuation, 1);
        indent = s.endWhile(TokenScanner.isBlank);
        s.emit(TokenKind.plain, indent);
      } else if ((c == _minus || c == _star || c == _plus) &&
          _isBlankOrEnd(s.peek(1))) {
        if (_isRule(line, s.pos)) {
          s.emitRest(TokenKind.punctuation);
          return null;
        }
        s.emitLength(TokenKind.punctuation, 1);
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
        _taskBox();
      } else if (TokenScanner.isDigit(c) && _orderedMarker()) {
        final end = s.endWhile(TokenScanner.isDigit);
        s.emit(TokenKind.punctuation, end + 1);
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
        _taskBox();
      } else {
        break;
      }
      if (s.atEnd) {
        return null;
      }
      c = s.current;
    }
    if (c == _backtick || c == _tildeMark) {
      final fence = _openFence();
      if (fence != null) {
        return fence;
      }
    }
    if (c == _hash) {
      final end = s.endWhile((u) => u == _hash);
      if (end - s.pos <= 6 &&
          (end == line.length || _isBlank(line.codeUnitAt(end)))) {
        s.emitRest(TokenKind.markupHeading);
        return null;
      }
    }
    if ((c == _equals || c == _minus) && _onlyOf(line, s.pos, c)) {
      s.emitRest(
        c == _equals ? TokenKind.markupHeading : TokenKind.punctuation,
      );
      return null;
    }
    if ((c == _star || c == _underscore) && _isRule(line, s.pos)) {
      s.emitRest(TokenKind.punctuation);
      return null;
    }
    if (c == _lt && s.startsWith('<!--')) {
      s.emitLength(TokenKind.comment, 4);
      final close = s.indexOf('-->');
      s.emit(TokenKind.comment, close < 0 ? line.length : close + 3);
      if (close < 0) {
        return s.states.node(_htmlComment);
      }
    }
    if (c == _openBracket && _definition()) {
      return null;
    }
    if (c == _pipe) {
      _table();
    } else {
      _inline();
    }
    return null;
  }

  bool _isBlank(int unit) => TokenScanner.isBlank(unit);

  bool _isBlankOrEnd(int unit) => unit == -1 || TokenScanner.isBlank(unit);

  /// Whether the line from [from] is a thematic break: three or more of
  /// one of `-`, `*`, `_`, blanks between them.
  bool _isRule(String line, int from) {
    final mark = line.codeUnitAt(from);
    var count = 0;
    for (var i = from; i < line.length; i++) {
      final c = line.codeUnitAt(i);
      if (c == mark) {
        count++;
      } else if (!TokenScanner.isBlank(c)) {
        return false;
      }
    }
    return count >= 3;
  }

  /// Whether the line from [from] is only [mark], blanks around.
  bool _onlyOf(String line, int from, int mark) {
    var i = from;
    while (i < line.length && line.codeUnitAt(i) == mark) {
      i++;
    }
    while (i < line.length && TokenScanner.isBlank(line.codeUnitAt(i))) {
      i++;
    }
    return i == line.length;
  }

  /// Whether the digits at [s]'s position are followed by `.` or `)` and a
  /// blank (or the end of the line).
  bool _orderedMarker() {
    final end = s.endWhile(TokenScanner.isDigit);
    if (end - s.pos > 9) {
      return false;
    }
    final mark = end < s.line.length ? s.line.codeUnitAt(end) : -1;
    return (mark == _dot || mark == _closeParen) &&
        _isBlankOrEnd(
          end + 1 < s.line.length ? s.line.codeUnitAt(end + 1) : -1,
        );
  }

  /// Emits a task box (`[ ]`, `[x]`) at [s]'s position.
  void _taskBox() {
    if (s.current == _openBracket &&
        s.peek(2) == _closeBracket &&
        (s.peek(1) == _space || s.peek(1) | 0x20 == 0x78) &&
        _isBlankOrEnd(s.peek(3))) {
      s.emitLength(TokenKind.punctuation, 3);
    }
  }

  /// Emits the opening of a fenced block at [s]'s position and returns its
  /// frame; null when none opens here.
  LexStateNode? _openFence() {
    final line = s.line;
    final mark = s.current;
    final end = s.endWhile((u) => u == mark);
    final length = end - s.pos;
    if (length < 3) {
      return null;
    }
    if (mark == _backtick && line.indexOf('`', end) >= 0) {
      return null;
    }
    var nameStart = end;
    while (nameStart < line.length &&
        TokenScanner.isBlank(line.codeUnitAt(nameStart))) {
      nameStart++;
    }
    var nameEnd = nameStart;
    while (nameEnd < line.length &&
        !TokenScanner.isBlank(line.codeUnitAt(nameEnd)) &&
        line.codeUnitAt(nameEnd) != _openBrace &&
        line.codeUnitAt(nameEnd) != _comma) {
      nameEnd++;
    }
    var lang = 0;
    if (nameEnd > nameStart) {
      final language = s.registry.byName(line.substring(nameStart, nameEnd));
      if (language != null && language != Language.plain) {
        lang = s.registry.idOf(language) + 1;
      }
    }
    s.emitRest(TokenKind.markupCode);
    return s.states.node(
      _fence,
      flags:
          (length > _fenceLength ? _fenceLength : length) |
          (mark == _tildeMark ? _tilde : 0),
      lang: lang,
    );
  }

  /// Emits a link reference definition (`[label]: url "title"`) at [s]'s
  /// position; whether there was one.
  bool _definition() {
    final line = s.line;
    final close = _bracketEnd(s.pos);
    if (close < 0 ||
        close + 1 >= line.length ||
        line.codeUnitAt(close + 1) != _colon) {
      return false;
    }
    s.emit(TokenKind.markupLink, close + 2);
    _inline();
    return true;
  }

  /// Lexes a line of a table: its bars as punctuation, its cells inline.
  void _table() {
    final line = s.line;
    // the line under the header: only bars, dashes, colons and blanks
    var rule = true;
    for (var i = s.pos; i < line.length && rule; i++) {
      final c = line.codeUnitAt(i);
      rule =
          c == _pipe || c == _minus || c == _colon || TokenScanner.isBlank(c);
    }
    if (rule) {
      s.emitRest(TokenKind.punctuation);
      return;
    }
    while (!s.atEnd) {
      if (s.current == _pipe) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        _inlineUntil(_pipe);
      }
    }
  }

  void _inline() => _inlineUntil(-1);

  /// Lexes inline text from [s]'s position to the end of the line, or to
  /// a [stop] code unit that is none of the text's.
  void _inlineUntil(int stop) {
    final line = s.line;
    while (!s.atEnd) {
      final c = s.current;
      if (c == stop) {
        return;
      }
      switch (c) {
        case _backslash:
          s.emit(
            line.length > s.pos + 1 && _isEscapable(line.codeUnitAt(s.pos + 1))
                ? TokenKind.escape
                : TokenKind.plain,
            line.length > s.pos + 1 && _isEscapable(line.codeUnitAt(s.pos + 1))
                ? s.pos + 2
                : s.pos + 1,
          );
        case _backtick:
          _codeSpan();
        case _star || _underscore:
          _emphasis(c);
        case _openBracket:
          _link(s.pos);
        case _bang when s.peek(1) == _openBracket:
          _link(s.pos + 1);
        case _lt:
          _angle();
        default:
          s.emit(
            TokenKind.plain,
            s.endWhile(_isPlainText, s.pos + 1),
          );
      }
    }
  }

  bool _isPlainText(int unit) =>
      unit != _backslash &&
      unit != _backtick &&
      unit != _star &&
      unit != _underscore &&
      unit != _openBracket &&
      unit != _bang &&
      unit != _lt &&
      unit != _pipe;

  /// Emits the code span at [s]'s position, or its backticks as text where
  /// no run of as many closes it on the line.
  void _codeSpan() {
    final line = s.line;
    final open = s.endWhile((u) => u == _backtick);
    final length = open - s.pos;
    if (length < 31 && _noCode & (1 << length) == 0) {
      var i = open;
      while (true) {
        i = line.indexOf('`', i);
        if (i < 0) {
          _noCode |= 1 << length;
          break;
        }
        final end = s.endWhile((u) => u == _backtick, i);
        if (end - i == length) {
          s.emit(TokenKind.markupCode, end);
          return;
        }
        i = end;
      }
    }
    s.emit(TokenKind.plain, open);
  }

  /// Emits the emphasis opened by [mark] at [s]'s position, or the marks
  /// as text where none closes on the line.
  void _emphasis(int mark) {
    final line = s.line;
    final open = s.endWhile((u) => u == mark);
    final length = open - s.pos;
    final kind = length == 1 ? TokenKind.markupItalic : TokenKind.markupBold;
    final bit = 1 << (length > 3 ? 3 : length);
    final failed = mark == _star ? _noStar : _noUnderscore;
    final opens =
        open < line.length &&
        !TokenScanner.isBlank(line.codeUnitAt(open)) &&
        (mark == _star || !_isWordUnit(s.peek(-1)));
    if (opens && failed & bit == 0) {
      var i = open;
      while (i < line.length) {
        if (line.codeUnitAt(i) == _backslash) {
          i += 2;
          continue;
        }
        if (line.codeUnitAt(i) != mark) {
          i++;
          continue;
        }
        final end = s.endWhile((u) => u == mark, i);
        final closes =
            end - i == length &&
            !TokenScanner.isBlank(line.codeUnitAt(i - 1)) &&
            (mark == _star ||
                end == line.length ||
                !_isWordUnit(line.codeUnitAt(end)));
        if (closes) {
          s.emit(kind, end);
          return;
        }
        i = end;
      }
      if (mark == _star) {
        _noStar |= bit;
      } else {
        _noUnderscore |= bit;
      }
    }
    s.emit(TokenKind.plain, open);
  }

  bool _isWordUnit(int unit) =>
      TokenScanner.isDigit(unit) ||
      (unit | 0x20) >= 0x61 && (unit | 0x20) <= 0x7A ||
      unit >= 0x80;

  /// The index of the `]` that closes the `[` at [open], within a bounded
  /// look; -1 when there is none.
  int _bracketEnd(int open) {
    final line = s.line;
    final limit = open + _lookahead < line.length
        ? open + _lookahead
        : line.length;
    var depth = 0;
    for (var i = open; i < limit; i++) {
      final c = line.codeUnitAt(i);
      if (c == _backslash) {
        i++;
      } else if (c == _openBracket) {
        depth++;
      } else if (c == _closeBracket) {
        if (--depth == 0) {
          return i;
        }
      }
    }
    return -1;
  }

  /// Emits the link whose `[` is at [open] (an image's `!` before it is
  /// [s]'s position), or the text as it is where it is none.
  void _link(int open) {
    final line = s.line;
    final close = _bracketEnd(open);
    if (close >= 0 && close + 1 < line.length) {
      final after = line.codeUnitAt(close + 1);
      if (after == _openParen) {
        final limit = close + 2 + _lookahead < line.length
            ? close + 2 + _lookahead
            : line.length;
        var depth = 1;
        for (var i = close + 2; i < limit; i++) {
          final c = line.codeUnitAt(i);
          if (c == _backslash) {
            i++;
          } else if (c == _openParen) {
            depth++;
          } else if (c == _closeParen && --depth == 0) {
            s.emit(TokenKind.markupLink, i + 1);
            return;
          }
        }
      } else if (after == _openBracket) {
        final end = _bracketEnd(close + 1);
        if (end >= 0) {
          s.emit(TokenKind.markupLink, end + 1);
          return;
        }
      }
    }
    s.emit(TokenKind.plain, open + 1);
  }

  /// Emits what the `<` at [s]'s position opens: an autolink, an HTML tag,
  /// or the `<` as text.
  void _angle() {
    final line = s.line;
    final limit = s.pos + _lookahead < line.length
        ? s.pos + _lookahead
        : line.length;
    final next = s.peek(1);
    if ((next | 0x20) >= 0x61 && (next | 0x20) <= 0x7A || next == _slash) {
      for (var i = s.pos + 1; i < limit; i++) {
        final c = line.codeUnitAt(i);
        if (c == _gt) {
          final body = line.substring(s.pos + 1, i);
          final link =
              body.contains(':') && !body.contains(' ') ||
              body.contains('@') && !body.contains(' ');
          s.emit(link ? TokenKind.markupLink : TokenKind.tag, i + 1);
          return;
        }
        if (c == _lt) {
          break;
        }
      }
    }
    s.emit(TokenKind.plain, s.pos + 1);
  }
}

bool _isEscapable(int unit) => switch (unit) {
  >= 0x21 && <= 0x2F || >= 0x3A && <= 0x40 => true,
  >= 0x5B && <= 0x60 || >= 0x7B && <= 0x7E => true,
  _ => false,
};

const _backtick = 0x60;
const _tildeMark = 0x7E;
const _hash = 0x23;
const _star = 0x2A;
const _underscore = 0x5F;
const _minus = 0x2D;
const _plus = 0x2B;
const _equals = 0x3D;
const _gt = 0x3E;
const _lt = 0x3C;
const _pipe = 0x7C;
const _bang = 0x21;
const _dot = 0x2E;
const _colon = 0x3A;
const _space = 0x20;
const _backslash = 0x5C;
const _slash = 0x2F;
const _comma = 0x2C;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
const _openParen = 0x28;
const _closeParen = 0x29;
const _openBrace = 0x7B;
