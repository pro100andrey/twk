/// Inline content of paragraphs, headings and table cells: [parseInlines].
library;

import 'dart:typed_data';

import 'entities.dart';
import 'nodes.dart';
import 'streamed.dart';
import 'syntax.dart';

/// The inline nodes of [text], the content of a paragraph, heading or table
/// cell with no space or tab at either end.
///
/// After CommonMark's algorithm, with GFM's strikethrough and its links of
/// URLs, `www.` addresses and email addresses in the text. Raw HTML is text.
///
/// Brackets around a label that a definition may have are an [MdReference]
/// whether the document defines the label or not, and leave the brackets
/// around them free to be a link, as an undefined one does in CommonMark.
/// Brackets that leave emphasis in them unmatched, which emphasis around
/// them may match, are one only with a label after them.
///
/// With a [syntax] that has inline extensions, they are tried at their
/// trigger characters and [memo] is not used: what an extension makes of a
/// trigger may depend on the text after it.
///
/// With [memo], the inlines of a start of [text] that no text after it
/// changes are kept there, and a text that goes on from the one parsed
/// last is parsed from where they end: the text of a paragraph as it
/// streams in costs what it adds, not its length. The inlines are those
/// [text] parses to without it.
List<MdInline> parseInlines(
  String text, [
  InlineMemo? memo,
  MarkdownSyntax? syntax,
]) {
  if (syntax?.inlineTriggers != null) {
    parsedUnits += text.length;
    return _InlineParser(text, syntax: syntax)._parse();
  }
  if (memo == null) {
    parsedUnits += text.length;
    return _InlineParser(text, syntax: syntax)._parse();
  }
  if (memo._pending && !text.startsWith(memo._source)) {
    memo._forget();
  }
  if (memo._pending && memo._closerCame(text)) {
    memo._restore();
  }
  return _parseWith(text, memo, syntax);
}

/// What [parseLines] throws where the first columns of a paragraph's line
/// were dropped (`BlockParser.extend`) and what it is parsed from is among
/// them: the paragraph has to be read again from its whole line.
final class WindowLost implements Exception {
  /// The text before a window is gone.
  const WindowLost();
}

/// [parseInlines] of [text] with [memo], where [memo] has been looked at for
/// a closer that came ([InlineMemo._closerCame]).
List<MdInline> _parseWith(
  String text,
  InlineMemo memo,
  MarkdownSyntax? syntax,
) {
  final from = memo._cut > 0 && text.startsWith(memo._source) ? memo._cut : 0;
  parsedUnits += text.length - from;
  // what the memo was before: where a formula that came to have its closer
  // restarts from
  final entry = memo._pending && from > 0
      ? null
      : (
          source: from == 0 ? '' : memo._source,
          cut: from,
          before: from == 0 ? const <MdInline>[] : memo._before,
          bracket: from == 0 ? -1 : memo._bracket,
          wl: from == 0 ? 0 : memo._wl,
          wc: from == 0 ? 0 : memo._wc,
        );
  if (from == 0) {
    memo._forget();
  }
  // from the cut, with what lies before it there to look back at
  final parser = _InlineParser(
    text,
    cuts: true,
    syntax: syntax,
    failedFrom: memo._failedFrom(),
    autolinkFailed: from > 0 && memo._autolinkFailed,
  )..pos = from;
  if (from > 0 && memo._bracket >= 0) {
    parser._reopen(memo._bracket);
  }
  final inlines = parser._parse();
  final before = from == 0 ? const <MdInline>[] : memo._before;
  if (parser._cutAt > 0) {
    memo
      .._before = _join(before, parser._before)
      .._cut = parser._cutAt
      .._bracket = parser._cutBracket?.index ?? -1;
  } else if (from == 0) {
    memo
      .._before = const []
      .._cut = 0
      .._bracket = -1;
  }
  memo
    .._source = text
    .._autolinkFailed = parser.autolinkFailed;
  // the openers of formulas that found no closer: the text goes on to be
  // looked at for one from where it was
  for (var n = 0; n < 2; n++) {
    if (parser._mathScan[n] >= 0) {
      memo._mathAt[n] =
          memo._mathScan[n] >= 0 && memo._mathAt[n] < parser._mathAt[n]
          ? memo._mathAt[n]
          : parser._mathAt[n];
      memo._mathScan[n] = parser._mathScan[n];
      if (entry != null && memo._pre == null) {
        memo._pre = entry;
      }
    }
  }
  return from == 0 ? inlines : _join(before, inlines);
}

/// What [parseInlines] keeps of a text to parse one that goes on from it:
/// the inlines of the text up to a cut that no text after it changes. A
/// cut is in plain text, after a space or a character that is no ASCII (text
/// with no spaces, as Chinese) and before what is no blank, where
/// no bracket is open, no emphasis is left to match, and nothing before
/// it was decided by where the text ends (a code span, a link or an
/// entity that more text may still complete).
final class InlineMemo {
  /// The text parsed last: the next goes on from it, or is parsed whole.
  var _source = '';

  /// Whether an extended autolink was tried and failed in the text up to
  /// the cut ([_InlineParser._mayCutSpaceless]).
  var _autolinkFailed = false;

  /// Where the cut is in [_source]; 0 for none.
  var _cut = 0;

  /// The inlines of [_source] up to the cut; where a `[` is open at it
  /// ([_bracket]), up to that.
  List<MdInline> _before = const [];

  /// Where the `[` is that is open at the cut, with nothing but plain text
  /// after it up to the cut; -1 for none. Nothing is closed by it yet, so
  /// the text after it may still turn into a link: the parse goes on with
  /// it open, from the cut.
  var _bracket = -1;

  /// Where [_source] starts in the lines of a paragraph ([parseLines]): the
  /// line, and the column in it. The text before it is not kept.
  var _wl = 0;
  var _wc = 0;

  /// For a formula of one `$` ([0]) and of two ([1]) whose opener found no
  /// closer: where in [_source] the search for one goes on, which more text
  /// may bring; -1 for none. While one is, the `$` of its width are text
  /// for the parse from the cut, and the text is looked at for the closer
  /// from where it was ([_closerCame]) alone.
  final _mathScan = [-1, -1];

  /// Where in [_source] those openers are (the first of each width): the
  /// `$` from there on are text, and what comes before is parsed as it is.
  /// Less than 0 where the window of [_source] starts after it.
  final _mathAt = [0, 0];

  /// What the memo was before the parse that found the first of those
  /// openers: where the parse goes on from when a closer comes, null where
  /// none is open.
  ({
    String source,
    int cut,
    List<MdInline> before,
    int bracket,
    int wl,
    int wc,
  })?
  _pre;

  /// Where the `$` of each width are text for the parse of [_source] from
  /// the cut.
  List<int> _failedFrom() {
    final from = [_noPosition, _noPosition];
    for (var n = 0; n < 2; n++) {
      if (_mathScan[n] >= 0) {
        from[n] = _mathAt[n];
      }
    }
    return from;
  }

  /// Where in the first line of a paragraph the text that is ever read
  /// again starts: the window, or where the memo goes back to when a
  /// formula that came to have its closer is parsed again; 0 where the
  /// paragraph is parsed from its start, or its window is not in the first
  /// line.
  int get keepFrom {
    if (_cut == 0 || _wl != 0) {
      return 0;
    }
    final pre = _pre;
    return pre != null && pre.wc < _wc ? pre.wc : _wc;
  }

  bool get _pending => _mathScan[0] >= 0 || _mathScan[1] >= 0;

  /// Whether the text [text] that goes on from [_source] has a closer for
  /// a formula whose opener found none; where it has not, the search is
  /// on from the end of it.
  bool _closerCame(String text) {
    for (var n = 0; n < 2; n++) {
      if (_mathScan[n] < 0) {
        continue;
      }
      final found = _findCloser(text, _mathScan[n], n + 1);
      if (found.at >= 0) {
        return true;
      }
      _mathScan[n] = found.resume;
    }
    return false;
  }

  /// The memo as it was before the first opener that found no closer.
  void _restore() {
    if (_pre case final pre?) {
      _source = pre.source;
      _cut = pre.cut;
      _before = pre.before;
      _bracket = pre.bracket;
      _wl = pre.wl;
      _wc = pre.wc;
    }
    _forget();
  }

  /// Forgets the openers that found no closer.
  void _forget() {
    _mathScan[0] = -1;
    _mathScan[1] = -1;
    _mathAt[0] = 0;
    _mathAt[1] = 0;
    _pre = null;
  }
}

/// Where the closer of [n] `$` of a formula whose text starts at [from] of
/// [s] is, -1 for none: the first run of as many `$` that has no blank
/// before it and no digit after it. `end` where it is at the end of [s], a
/// digit may follow; `resume` where the search goes on from when [s] goes
/// on, that is where the run of `$` it ends with starts.
({int at, bool end, int resume}) _findCloser(String s, int from, int n) {
  var k = from;
  while (k < s.length) {
    mathSteps++;
    final c = s.codeUnitAt(k);
    if (c == _backslash) {
      k += 2;
      continue;
    }
    if (c != _dollar) {
      k++;
      continue;
    }
    final run = k;
    while (k < s.length && s.codeUnitAt(k) == _dollar) {
      k++;
    }
    mathSteps += k - run;
    if (k - run != n || _isBlank(s.codeUnitAt(run - 1))) {
      if (k >= s.length) {
        // the run may grow
        return (at: -1, end: false, resume: run);
      }
      continue;
    }
    if (k >= s.length) {
      // a digit may follow
      return (at: run, end: true, resume: run);
    }
    final next = s.codeUnitAt(k);
    if (next < 0x30 || next > 0x39) {
      return (at: run, end: false, resume: run);
    }
  }
  return (at: -1, end: false, resume: k);
}

/// The inlines of the paragraph of [lines], its text: the lines joined by
/// line feeds, without spaces, tabs or line feeds at either end. The same
/// as [parseInlines] of that text with [memo] gives, but the text is made
/// only from where [memo] has it parsed to, a window of the last
/// words of it, so that a paragraph streamed in costs what it adds and
/// does not join its lines whole for each piece.
///
/// A paragraph that [memo] has no cut in is parsed whole, as it is joined.
/// [lines] must have a first line with something in it.
///
/// Of a paragraph of one line, the first [skipped] columns of it may have
/// been dropped from [lines] (`BlockParser.extend`): those before the
/// window of [memo], which is then never started again from before it.
List<MdInline> parseLines(
  List<String> lines,
  InlineMemo memo, [
  MarkdownSyntax? syntax,
  int skipped = 0,
]) {
  if (syntax?.inlineTriggers != null) {
    return parseInlines(
      _windowText(lines, 0, _leading(lines.first)),
      null,
      syntax,
    );
  }
  final lead = _leading(lines.first);
  var wl = 0;
  var wc = lead;
  var windowed = false;
  String windowOf() {
    wl = 0;
    wc = lead;
    windowed = false;
    if (memo._cut > 0 &&
        memo._wl < lines.length &&
        memo._wc <= lines[memo._wl].length + (memo._wl == 0 ? skipped : 0)) {
      wl = memo._wl;
      wc = memo._wc;
      windowed = true;
    } else if (skipped > 0) {
      throw const WindowLost();
    }
    return _windowText(lines, wl, wc - (wl == 0 ? skipped : 0));
  }

  var text = windowOf();
  if (windowed && !text.startsWith(memo._source)) {
    // the lines are not those the window was of: the paragraph from its
    // start
    if (skipped > 0) {
      throw const WindowLost();
    }
    memo
      .._cut = 0
      .._bracket = -1
      .._before = const []
      .._source = ''
      .._forget();
    wl = 0;
    wc = lead;
    text = _windowText(lines, 0, lead);
  }
  if (memo._pending) {
    if (!text.startsWith(memo._source)) {
      memo._forget();
    } else if (memo._closerCame(text)) {
      // a closer came to a formula: the text is parsed again from where
      // the memo was before its opener
      memo._restore();
      text = windowOf();
      if (windowed && !text.startsWith(memo._source)) {
        if (skipped > 0) {
          throw const WindowLost();
        }
        memo
          .._cut = 0
          .._bracket = -1
          .._before = const []
          .._source = '';
        wl = 0;
        wc = lead;
        text = _windowText(lines, 0, lead);
      }
    }
  }
  final inlines = _parseWith(text, memo, syntax);
  if (memo._cut > 0) {
    // the window moves up to just before the cut, and the bracket that is
    // open at it
    final cut = memo._cut;
    final bracket = memo._bracket;
    var start = cut - 2;
    if (bracket >= 0 && bracket < start) {
      start = bracket;
    }
    // the text a closer is still looked for in stays
    for (final scan in memo._mathScan) {
      if (scan >= 0 && scan < start) {
        start = scan;
      }
    }
    if (start > 0) {
      var breaks = 0;
      var last = -1;
      for (var k = 0; k < start; k++) {
        if (text.codeUnitAt(k) == 0x0A) {
          breaks++;
          last = k;
        }
      }
      if (breaks == 0) {
        wc += start;
      } else {
        wl += breaks;
        wc = start - last - 1;
      }
      memo
        .._source = text.substring(start)
        .._cut = cut - start
        .._bracket = bracket >= 0 ? bracket - start : -1;
      for (var n = 0; n < 2; n++) {
        if (memo._mathScan[n] >= 0) {
          memo._mathScan[n] -= start;
          memo._mathAt[n] -= start;
        }
      }
    }
    memo
      .._wl = wl
      .._wc = wc;
  } else {
    memo
      .._wl = 0
      .._wc = 0;
  }
  return inlines;
}

/// How many spaces and tabs [line] starts with.
int _leading(String line) {
  var k = 0;
  while (k < line.length &&
      (line.codeUnitAt(k) == 0x20 || line.codeUnitAt(k) == 0x09)) {
    k++;
  }
  return k;
}

/// The text of [lines] from column [column] of the line [from], joined by
/// line feeds, without spaces, tabs or line feeds at its end.
String _windowText(List<String> lines, int from, int column) {
  final out = StringBuffer(lines[from].substring(column));
  for (var k = from + 1; k < lines.length; k++) {
    out
      ..write('\n')
      ..write(lines[k]);
  }
  final text = out.toString();
  joinedUnits += text.length;
  var end = text.length;
  while (end > 0) {
    final c = text.codeUnitAt(end - 1);
    if (c != 0x20 && c != 0x09 && c != 0x0A) {
      break;
    }
    end--;
  }
  return end == text.length ? text : text.substring(0, end);
}

/// [a] and then [b], their texts where one runs on into the other kept in
/// a few pieces that no later join copies again.
///
/// The text that ends [a] and the text that starts [b] are one text of
/// [parseInlines] of the whole; here they are two nodes, or more, of the run
/// of texts that ends [a] followed by the first of [b]: the nodes of a run
/// are of sizes that fall, each made one with the next when it is not
/// larger than it (a binary counter), so a run is a few nodes long and a
/// character is copied when two of them are made one, as often as the run
/// doubles, not by every join. Equality of paragraphs ([MdParagraph]) and
/// the layout read a run as the one text it is.
List<MdInline> _join(List<MdInline> a, List<MdInline> b) {
  if (a.isEmpty) {
    return b;
  }
  if (b.isEmpty) {
    return a;
  }
  if (a.last is! MdText || b.first is! MdText) {
    return [...a, ...b];
  }
  // the run that ends [a], then the text that starts [b], merged from
  // the end while a node is not larger than the one after it
  var runStart = a.length - 1;
  while (runStart > 0 && a[runStart - 1] is MdText) {
    runStart--;
  }
  final run = <MdText>[
    for (var k = runStart; k < a.length; k++) a[k] as MdText,
    b.first as MdText,
  ];
  while (run.length > 1 &&
      run[run.length - 2].text.length <= run.last.text.length) {
    final last = run.removeLast();
    final before = run.removeLast();
    copiedUnits += before.text.length + last.text.length;
    run.add(MdText(before.text + last.text));
  }
  return [...a.take(runStart), ...run, ...b.skip(1)];
}

/// No position: after the end of any text.
const int _noPosition = 1 << 60;

/// The code units [parseInlines] has parsed since the program started: what
/// a test reads to see how much of a document a piece cost.
var parsedUnits = 0;

/// The code units the scans for the end of a domain name have read since the
/// program started, as [parsedUnits] counts the text: a test reads it.
var domainScanned = 0;

/// The link reference definition that starts at [start] of [text], the
/// content of a paragraph, and the end of its line; null where none does.
({MdDefinition definition, int end})? parseDefinition(String text, int start) =>
    (_InlineParser(text)..pos = start)._definition();

/// [text] with backslash escapes and character references resolved.
String unescape(String text) {
  if (!text.contains(r'\') && !text.contains('&')) {
    return text;
  }
  final out = StringBuffer();
  var k = 0;
  while (k < text.length) {
    final c = text.codeUnitAt(k);
    if (c == _backslash &&
        k + 1 < text.length &&
        _isEscapable(text.codeUnitAt(k + 1))) {
      out.writeCharCode(text.codeUnitAt(k + 1));
      k += 2;
    } else if (c == _amp) {
      final match = _entity.matchAsPrefix(text, k);
      final decoded = match == null ? null : decodeEntity(match[0]!);
      if (decoded == null) {
        out.writeCharCode(c);
        k++;
      } else {
        out.write(decoded);
        k = match!.end;
      }
    } else {
      out.writeCharCode(c);
      k++;
    }
  }
  return out.toString();
}

const _tab = 0x09;
const _lf = 0x0A;
const _space = 0x20;
const _bang = 0x21;
const _dollar = 0x24;
const _amp = 0x26;

/// The most parentheses a link destination nests, as cmark takes them.
const _maxParens = 32;

const _lparen = 0x28;
const _rparen = 0x29;
const _star = 0x2A;
const _colon = 0x3A;
const _lt = 0x3C;
const _gt = 0x3E;
const _lbracket = 0x5B;
const _backslash = 0x5C;
const _rbracket = 0x5D;
const _underscore = 0x5F;
const _backtick = 0x60;
const _tilde = 0x7E;

final _entity = RegExp(
  '&(?:#[xX][0-9a-fA-F]{1,6}|#[0-9]{1,7}|[A-Za-z][A-Za-z0-9]{1,31});',
);
final _emailAutolink = RegExp(
  r"<([a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-zA-Z0-9]"
  '(?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?'
  r'(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*)>',
);
final _uriAutolink = RegExp(
  r'<([A-Za-z][A-Za-z0-9.+-]{1,31}:[^<>\x00-\x20]*)>',
);
final _whitespace = RegExp(r'[\p{Zs}\t\n\f\r]', unicode: true);
final _punctuation = RegExp(r'[\p{P}\p{S}]', unicode: true);

bool _isEscapable(int c) =>
    (c >= 0x21 && c <= 0x2F) ||
    (c >= 0x3A && c <= 0x40) ||
    (c >= 0x5B && c <= 0x60) ||
    (c >= 0x7B && c <= 0x7E);

/// Whether [c] is Unicode white space as CommonMark has it: a space of
/// category Zs, a tab, a line feed, a form feed or a carriage return.
///
/// ASCII is told by its code, the rest by the Unicode classes: no string is
/// made of a character that is.
bool isUnicodeWhitespace(int c) => c < 0x80
    ? c == 0x20 || (c >= 0x09 && c <= 0x0D && c != 0x0B)
    : _whitespace.hasMatch(String.fromCharCode(c));

/// Whether [c] is Unicode punctuation as CommonMark has it: a character of
/// a category of P or S.
bool isUnicodePunctuation(int c) =>
    c < 0x80 ? _isEscapable(c) : _punctuation.hasMatch(String.fromCharCode(c));

bool _isAlnum(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A);

/// A space, tab or line feed.
bool _isBlank(int c) => c == _space || c == _tab || c == _lf;

/// What a character reference has between its `&` and its `;`.
bool _isEntityPart(int c) => _isAlnum(c) || c == 0x23;

/// Whether [c] may be part of a domain name besides `-`, `_` and `.`.
bool _isHostChar(int c) => !isUnicodeWhitespace(c) && !isUnicodePunctuation(c);

enum _Kind {
  text,
  code,
  emphasis,
  strong,
  strikethrough,
  link,
  image,
  reference,
  soft,
  hard,

  /// An inline of an [MdInlineExtension], whole.
  custom,
}

/// A node of the tree the parser builds and rearranges before it turns into
/// [MdInline] values.
final class _Node {
  _Node(this.kind, [this.literal = '']);

  final _Kind kind;
  String literal;
  var destination = '';
  String? title;
  var label = '';
  MdReferenceKind referenceKind = MdReferenceKind.full;

  /// What an inline extension made, of a custom node.
  MdInline? inline;
  var image = false;
  _Node? parent;
  _Node? prev;
  _Node? next;
  _Node? first;
  _Node? last;

  /// How many levels of nodes lie below this one: 0 for a leaf.
  var depth = 0;

  void append(_Node child) {
    if (child.depth >= depth) {
      depth = child.depth + 1;
    }
    child
      ..unlink()
      ..parent = this
      ..prev = last;
    if (last == null) {
      first = child;
    } else {
      last!.next = child;
    }
    last = child;
  }

  void insertAfter(_Node sibling) {
    sibling
      ..unlink()
      ..parent = parent
      ..prev = this
      ..next = next;
    if (next == null) {
      parent?.last = sibling;
    } else {
      next!.prev = sibling;
    }
    next = sibling;
    // what is built under a link after its children went in counts too
    for (
      var n = parent, below = sibling.depth;
      n != null && n.depth <= below;
      n = n.parent
    ) {
      n.depth = ++below;
    }
  }

  void unlink() {
    if (prev == null) {
      parent?.first = next;
    } else {
      prev!.next = next;
    }
    if (next == null) {
      parent?.last = prev;
    } else {
      next!.prev = prev;
    }
    parent = null;
    prev = null;
    next = null;
  }
}

/// A run of `*`, `_` or `~` that may open or close emphasis.
final class _Delimiter {
  _Delimiter(
    this.char,
    this.count,
    this.node,
    this.prev,
    this.open,
    this.close, [
    int? original,
  ]) : original = original ?? count;

  final int char;
  int count;
  final int original;
  final _Node node;
  _Delimiter? prev;
  _Delimiter? next;
  final bool open;
  final bool close;
}

/// A `[` or `![` that a `]` may close into a link or image.
final class _Bracket {
  _Bracket(
    this.node,
    this.index,
    this.prev,
    this.delimiter, {
    required this.image,
  });

  final _Node node;

  /// Where the `[` is.
  final int index;
  final _Bracket? prev;
  final _Delimiter? delimiter;
  final bool image;
  var active = true;
}

/// How many emphasis, strikethrough, link or image levels inlines nest,
/// the innermost counted: a delimiter or bracket that would close one
/// deeper stays text. Without a limit the text nests as deep as it is long,
/// and the conversion and the walks of the result (`==`, `hashCode`,
/// `toString`, `resolveReferences`) overflow the stack from about 2000
/// levels (`toString`, the first to). 64 is far beyond any prose and about
/// 30 times short of that, which leaves the room the blocks around (at most
/// `maxNesting` deep) and the caller's own frames take.
const maxInlineNesting = 64;

/// The longest domain name of an extended autolink, in code units: DNS's
/// 253. A longer one is not linked, which no text after it changes.
const maxDomain = 253;

/// The longest local part of an email address `linkEmails` makes a link of
/// (RFC 5321's 64): a text that has none can be cut where no address
/// that comes after it reaches back to it.
const maxEmailLocal = 64;

final class _InlineParser {
  _InlineParser(
    this.s, {
    this.cuts = false,
    MarkdownSyntax? syntax,
    List<int>? failedFrom,
    this.autolinkFailed = false,
  }) : _failedFrom = failedFrom ?? [_noPosition, _noPosition],
       _extensions = syntax?.inlineExtensions,
       _triggers = syntax?.inlineTriggers,
       _footnotes = syntax?.footnotes ?? false,
       _math = syntax?.math ?? false;

  final String s;

  /// The inline extensions and the table of their trigger characters; null
  /// where there are none.
  final List<MdInlineExtension>? _extensions;
  final Uint8List? _triggers;

  /// Whether `[^label]` is a reference to a footnote.
  final bool _footnotes;

  /// Whether `$latex$` is a formula.
  final bool _math;

  /// Whether a search for the closer of a formula of one `$` ([0]) or two
  /// ([1]) found none: the closers that suit an opener further on are among
  /// those that suited this one, so none after it has one either, and
  /// each is text without a search of its own.
  final _mathFailed = [false, false];

  /// From where in [s] a formula of one `$` ([0]) or two ([1]) has no closer
  /// a search would find, as the text before this one was looked at.
  final List<int> _failedFrom;

  /// Where the first of the openers that found no closer in this parse is.
  final _mathAt = [0, 0];

  /// Of the formulas whose opener found no closer in this parse, where the
  /// search for one goes on from when the text does; -1 for none ([cuts]
  /// only: without them more text is parsed whole).
  final _mathScan = [-1, -1];
  var pos = 0;
  final _root = _Node(_Kind.text);
  _Delimiter? _delimiters;
  _Bracket? _brackets;

  /// Whether a cut is looked for ([InlineMemo]).
  final bool cuts;

  /// Whether a decision looked at the end of the text, which more text
  /// would move: no cut comes after it.
  var _end = false;

  late final int _lastStar;
  late final int _lastUnder;
  late final int _lastTilde;
  var _hasLastDelims = false;

  /// How many runs that may close emphasis came since emphasis was last
  /// matched after plain text ([_afterPlain]).
  var _closers = 0;

  /// Whether so many openers are left unmatched that matching them after
  /// each plain text would cost a walk past them each time: emphasis is
  /// matched at the end alone from then on, and no cut comes.
  var _gaveUp = false;

  /// Whether the nodes from [first] up to [stop] (to the last where null)
  /// nest [maxInlineNesting] levels already, so that a node around them
  /// would be too deep. Once one is, nothing else is wrapped: the text that
  /// gets there is hostile, and looking at what lies between the delimiters
  /// of each of its thousands would take as long as the square of its
  /// length.
  bool _tooDeep(_Node? first, _Node? stop) {
    if (!_overflowed) {
      for (var n = first; n != null && n != stop; n = n.next) {
        if (n.depth >= maxInlineNesting) {
          _overflowed = true;
          break;
        }
      }
    }
    return _overflowed;
  }

  var _overflowed = false;

  /// The last cut, in the plain text from [_cutStart] of [_cutNode]; 0 for
  /// none.
  var _cutAt = 0;
  _Node? _cutNode;
  var _cutStart = 0;

  /// The bracket open at the cut, where it is one ([InlineMemo._bracket]):
  /// [_cutAt] and [_cutBracket] are the cut after the last text that a
  /// bracket was open in, which stands where the bracket is still open and
  /// active at the end of the text, and the cut before it where it is not.
  _Bracket? _cutBracket;
  var _bracketCutAt = 0;
  _Bracket? _bracketCut;

  /// Where the plain text after the only open bracket has gone on to, with
  /// no other node after the bracket; -1 once something else is or when
  /// the bracket is not the only one or comes after an emphasis delimiter.
  var _stretchEnd = -1;

  /// Parses on from the cut of [InlineMemo] at [pos] with the `[` at
  /// [index] open and the plain text after it up to [pos] in it.
  void _reopen(int index) {
    final node = _Node(_Kind.text, '[');
    _root.append(node);
    _brackets = _Bracket(node, index, null, null, image: false);
    if (pos > index + 1) {
      _root.append(_Node(_Kind.text, s.substring(index + 1, pos)));
    }
    _stretchEnd = pos;
  }

  /// The inlines of the text up to the cut, once [_parse] has run.
  List<MdInline> _before = const [];

  List<MdInline> _parse() {
    while (pos < s.length) {
      switch (s.codeUnitAt(pos)) {
        case _lf:
          _newline();
        case _backslash:
          _escape();
        case _backtick:
          _codeSpan();
        case _star || _underscore || _tilde:
          _delimiterRun();
        case _lbracket:
          if (!_footnotes || !_footnoteReference()) {
            pos++;
            _openBracket('[', image: false);
          }
        case _bang:
          pos++;
          if (pos < s.length && s.codeUnitAt(pos) == _lbracket) {
            pos++;
            _openBracket('![', image: true);
          } else {
            _end = _end || pos >= s.length;
            _text('!');
          }
        case _rbracket:
          _closeBracket();
        case _lt:
          _autolink();
        case _amp:
          _reference();
        default:
          if (_math && s.codeUnitAt(pos) == _dollar) {
            _formula();
          } else if (!_extension()) {
            _plainText();
          }
      }
    }
    _processEmphasis(null);
    // nothing moved what lies before the cut: no opener or bracket was left
    // there for what came after it
    if (_bracketCut case final bracket?
        when identical(bracket, _brackets) && bracket.active) {
      _cutAt = _bracketCutAt;
      _cutBracket = bracket;
      _cutNode = null;
    }
    if (_cutBracket case final bracket?) {
      _before = _convertFrom(
        _root.first,
        inLink: false,
        stop: bracket.node,
      );
    } else if (_cutNode case final node?) {
      _before = _convertFrom(
        _root.first,
        inLink: false,
        stop: node,
        tail: s.substring(_cutStart, _cutAt),
      );
    }
    return _convert(_root, inLink: false);
  }

  void _text(String text) => _root.append(_Node(_Kind.text, text));

  /// Makes the reference `[^label]` at [pos] a footnote's, where it is
  /// one: a label of no space, `[` or `]`, then the `]`. Where the text ends
  /// before either, the decision looked at the end ([_end]).
  bool _footnoteReference() {
    if (_peek(pos + 1) != 0x5E) {
      return false;
    }
    for (var k = pos + 2; k < s.length; k++) {
      final c = s.codeUnitAt(k);
      if (c == _rbracket) {
        if (k == pos + 2) {
          return false;
        }
        _root.append(
          _Node(_Kind.custom)..inline = MdFootnoteRef(s.substring(pos + 2, k)),
        );
        pos = k + 1;
        return true;
      }
      if (c == _lbracket || _isBlank(c)) {
        return false;
      }
    }
    _end = true;
    return false;
  }

  /// The formula that starts at the `$` at [pos], or the `$` as text, by the
  /// rules of Pandoc and GitHub: the opener is no more than two `$`, and is
  /// followed by what is no blank; the closer, the first run of as many `$`
  /// that has no blank before it and no digit after it, so that `$5 and $10`
  /// is none. A `$` that finds no closer says so for every one of its
  /// width after it ([_mathFailed]), and the text after it stays to be
  /// parsed as it is: more text may bring a closer ([_end]).
  void _formula() {
    var n = 1;
    while (pos + n < s.length && s.codeUnitAt(pos + n) == _dollar) {
      n++;
    }
    final at = pos;
    pos += n;
    if (pos >= s.length) {
      _end = true;
    }
    if (n > 2 || pos >= s.length || _isBlank(s.codeUnitAt(pos))) {
      _text(s.substring(at, pos));
      return;
    }
    if (_mathFailed[n - 1] || at >= _failedFrom[n - 1]) {
      _text(s.substring(at, pos));
      return;
    }
    final found = _findCloser(s, pos, n);
    if (found.end) {
      // a digit may follow
      _end = true;
    }
    final close = found.at;
    if (close < 0) {
      _mathFailed[n - 1] = true;
      if (cuts) {
        // the text after it is cut and parsed as it is, and looked at for
        // the closer as it comes
        _mathScan[n - 1] = found.resume;
        _mathAt[n - 1] = at;
      } else {
        _end = true;
      }
      _text(s.substring(at, pos));
      return;
    }
    _root.append(
      _Node(_Kind.custom)..inline = MdMathInline(s.substring(pos, close)),
    );
    pos = close + n;
  }

  /// Makes an inline of the extension that matches at [pos], where one
  /// does.
  bool _extension() {
    final triggers = _triggers;
    final c = s.codeUnitAt(pos);
    if (triggers == null || c >= 128 || triggers[c] == 0) {
      return false;
    }
    syntaxProbes++;
    for (final extension in _extensions!) {
      if (!extension.triggers.contains(s[pos])) {
        continue;
      }
      final found = extension.match(s, pos);
      if (found != null && found.end > pos && found.end <= s.length) {
        _root.append(_Node(_Kind.custom)..inline = found.inline);
        pos = found.end;
        _end = true;
        return true;
      }
    }
    return false;
  }

  /// The code unit at [at]; -1 past the end, which a decision that looks
  /// there depends on ([_end]).
  int _peek(int at) {
    if (at < s.length) {
      return s.codeUnitAt(at);
    }
    _end = true;
    return -1;
  }

  void _newline() {
    pos++;
    final last = _root.last;
    if (last != null && last.kind == _Kind.text && last.literal.endsWith(' ')) {
      final hard = last.literal.endsWith('  ');
      var end = last.literal.length;
      while (end > 0 && last.literal.codeUnitAt(end - 1) == _space) {
        end--;
      }
      last.literal = last.literal.substring(0, end);
      _root.append(_Node(hard ? _Kind.hard : _Kind.soft));
    } else {
      _root.append(_Node(_Kind.soft));
    }
    while (_peek(pos) == _space) {
      pos++;
    }
  }

  void _escape() {
    pos++;
    final c = _peek(pos);
    if (c == _lf) {
      pos++;
      _root.append(_Node(_Kind.hard));
    } else if (c >= 0 && _isEscapable(c)) {
      pos++;
      _text(String.fromCharCode(c));
    } else {
      _text(r'\');
    }
  }

  void _codeSpan() {
    final start = pos;
    while (_peek(pos) == _backtick) {
      pos++;
    }
    final ticks = pos - start;
    var k = pos;
    if ((_lastRun ??= _lastRunStarts(pos))[ticks] case final last?) {
      if (last < pos) {
        k = s.length;
      }
    } else {
      k = s.length;
    }
    while (k < s.length) {
      if (s.codeUnitAt(k) != _backtick) {
        k++;
        continue;
      }
      final run = k;
      while (k < s.length && s.codeUnitAt(k) == _backtick) {
        k++;
      }
      if (k - run == ticks) {
        var code = s.substring(pos, run).replaceAll('\n', ' ');
        if (code.length > 1 &&
            code.startsWith(' ') &&
            code.endsWith(' ') &&
            code.trim().isNotEmpty) {
          code = code.substring(1, code.length - 1);
        }
        pos = k;
        _root.append(_Node(_Kind.code, code));
        return;
      }
    }
    // a run of as many backticks after it may close it yet
    _end = true;
    _text(s.substring(start, pos));
  }

  /// Where the last run of each length of backticks starts, from `from` on:
  /// a run of as many that no run of the length follows has no closer, which
  /// a walk to the end of the text would find out again for each of the
  /// openers of lengths there are (the text of runs of every length took
  /// the length to the power of 1.5).
  Map<int, int>? _lastRun;

  Map<int, int> _lastRunStarts(int from) {
    final last = <int, int>{};
    var k = from;
    while (k < s.length) {
      if (s.codeUnitAt(k) != _backtick) {
        k++;
        continue;
      }
      final run = k;
      while (k < s.length && s.codeUnitAt(k) == _backtick) {
        k++;
      }
      last[k - run] = run;
    }
    return last;
  }

  /// The code point that ends just before [at]; a line feed at the start.
  int _codePointBefore(int at) {
    if (at == 0) {
      return _lf;
    }
    final low = s.codeUnitAt(at - 1);
    if (low >= 0xDC00 && low <= 0xDFFF && at >= 2) {
      final high = s.codeUnitAt(at - 2);
      if (high >= 0xD800 && high <= 0xDBFF) {
        return 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00);
      }
    }
    return low;
  }

  /// The code point that starts at [at]; a line feed at the end.
  int _codePointAt(int at) {
    if (at >= s.length) {
      _end = true;
      return _lf;
    }
    final high = s.codeUnitAt(at);
    if (high >= 0xD800 && high <= 0xDBFF && at + 1 < s.length) {
      final low = s.codeUnitAt(at + 1);
      if (low >= 0xDC00 && low <= 0xDFFF) {
        return 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00);
      }
    }
    return high;
  }

  void _delimiterRun() {
    final c = s.codeUnitAt(pos);
    final start = pos;
    while (_peek(pos) == c) {
      pos++;
    }
    final count = pos - start;
    final before = _codePointBefore(start);
    final after = _codePointAt(pos);
    final beforeSpace = isUnicodeWhitespace(before);
    final beforePunctuation = isUnicodePunctuation(before);
    final afterSpace = isUnicodeWhitespace(after);
    final afterPunctuation = isUnicodePunctuation(after);
    final left =
        !afterSpace && (!afterPunctuation || beforeSpace || beforePunctuation);
    final right =
        !beforeSpace && (!beforePunctuation || afterSpace || afterPunctuation);
    final node = _Node(_Kind.text, s.substring(start, pos));
    _root.append(node);
    if (c == _tilde && count > 2) {
      return;
    }
    final open = c == _underscore
        ? left && (!right || beforePunctuation)
        : left;
    final close = c == _underscore
        ? right && (!left || afterPunctuation)
        : right;
    if (!open && !close) {
      // nothing to match: no delimiter, as in commonmark.js
      return;
    }
    if (close) {
      _closers++;
    }
    final delimiter = _Delimiter(c, count, node, _delimiters, open, close);
    if (open) {
      _openers[_kindOf(c)]++;
    }
    _delimiters?.next = delimiter;
    _delimiters = delimiter;
  }

  void _openBracket(String text, {required bool image}) {
    final node = _Node(_Kind.text, text);
    _root.append(node);
    _stretchEnd = !image && _brackets == null && _delimiters == null ? pos : -1;
    _brackets = _Bracket(node, pos - 1, _brackets, _delimiters, image: image);
  }

  void _closeBracket() {
    pos++;
    final after = pos;
    final opener = _brackets;
    if (opener == null) {
      _text(']');
      return;
    }
    if (!opener.active || _overflowed) {
      _brackets = opener.prev;
      _text(']');
      return;
    }
    var node = _inlineLink(opener);
    if (node == null) {
      pos = after;
      node = _referenceLink(opener);
    }
    _brackets = opener.prev;
    if (node == null) {
      _text(']');
      return;
    }
    if (_tooDeep(opener.node.next, null)) {
      pos = after;
      _text(']');
      return;
    }
    var child = opener.node.next;
    while (child != null) {
      final next = child.next;
      node.append(child);
      child = next;
    }
    _root.append(node);
    _processEmphasis(opener.delimiter);
    opener.node.unlink();
    if (node.kind == _Kind.link) {
      // An inactive `[` has every `[` before it inactive (it was made so by
      // a walk that went on to the start, or stopped at one that was): the
      // walk stops at the first, so a link costs what it newly deactivates.
      for (var b = _brackets; b != null; b = b.prev) {
        if (!b.image) {
          if (!b.active) {
            break;
          }
          b.active = false;
        }
      }
    }
  }

  /// The link or image of `(destination "title")` at [pos], after the `]`
  /// that closes [opener]; null where none is.
  _Node? _inlineLink(_Bracket opener) {
    if (_peek(pos) != _lparen) {
      return null;
    }
    pos++;
    _skipSpaceAndNewline();
    final destination = _destination();
    if (destination == null) {
      return null;
    }
    final end = pos;
    String? title;
    _skipSpaceAndNewline();
    if (pos > end) {
      title = _title();
      _skipSpaceAndNewline();
    }
    if (_peek(pos) != _rparen) {
      return null;
    }
    pos++;
    return _Node(opener.image ? _Kind.image : _Kind.link)
      ..destination = destination
      ..title = title;
  }

  /// The reference link or image that the `]` before [pos] closes with
  /// [opener]: by a label at [pos], `[]` or nothing that may be one; null
  /// where the label is not one a definition may have, and where nothing
  /// follows brackets that leave emphasis in them unmatched, which emphasis
  /// around them may match when no definition has the label.
  _Node? _referenceLink(_Bracket opener) {
    final length = _labelLength(pos);
    final String label;
    final MdReferenceKind kind;
    if (length > 2) {
      label = s.substring(pos + 1, pos + length - 1);
      kind = MdReferenceKind.full;
    } else if (_labelLength(opener.index) == pos - opener.index) {
      label = s.substring(opener.index + 1, pos - 1);
      kind = length == 2 ? MdReferenceKind.collapsed : MdReferenceKind.shortcut;
    } else {
      return null;
    }
    if (label.trim().isEmpty ||
        (kind == MdReferenceKind.shortcut &&
            _leavesEmphasis(opener.delimiter))) {
      return null;
    }
    pos += length;
    return _Node(_Kind.reference)
      ..label = label
      ..referenceKind = kind
      ..image = opener.image;
  }

  /// The length of the link label at [at], brackets included: at most 999
  /// characters with no bracket a backslash does not escape. 0 where none
  /// is.
  int _labelLength(int at) {
    if (_peek(at) != _lbracket) {
      return 0;
    }
    var k = at + 1;
    while (k < s.length && k - at <= 1000) {
      final c = s.codeUnitAt(k);
      if (c == _backslash && k + 1 < s.length) {
        k += 2;
      } else if (c == _lbracket) {
        return 0;
      } else if (c == _rbracket) {
        return k + 1 - at;
      } else {
        k++;
      }
    }
    _end = _end || k >= s.length;
    return 0;
  }

  /// The link reference definition at [pos] and the end of its line.
  ({MdDefinition definition, int end})? _definition() {
    final start = pos;
    final length = _labelLength(start);
    if (length == 0 || _peek(start + length) != _colon) {
      return null;
    }
    final label = s.substring(start + 1, start + length - 1);
    if (label.trim().isEmpty) {
      return null;
    }
    pos = start + length + 1;
    _skipSpaceAndNewline();
    final destination = _destination();
    if (destination == null) {
      return null;
    }
    final end = pos;
    _skipSpaceAndNewline();
    var title = pos > end ? _title() : null;
    if (title == null || !_lineEnds()) {
      title = null;
      pos = end;
      if (!_lineEnds()) {
        return null;
      }
    }
    return (
      definition: MdDefinition(label, destination, title: title),
      end: pos,
    );
  }

  /// Whether nothing but spaces and tabs follow [pos] on its line; if so,
  /// moves past them and the line ending.
  bool _lineEnds() {
    var k = pos;
    while (_peek(k) == _space || _peek(k) == _tab) {
      k++;
    }
    if (k < s.length && s.codeUnitAt(k) != _lf) {
      return false;
    }
    pos = k < s.length ? k + 1 : k;
    return true;
  }

  void _skipSpaceAndNewline() {
    while (_peek(pos) == _space || _peek(pos) == _tab) {
      pos++;
    }
    if (_peek(pos) == _lf) {
      pos++;
      while (_peek(pos) == _space || _peek(pos) == _tab) {
        pos++;
      }
    }
  }

  String? _destination() {
    if (_peek(pos) == _lt) {
      var k = pos + 1;
      while (k < s.length) {
        final c = s.codeUnitAt(k);
        if (c == _backslash) {
          if (k + 1 < s.length && s.codeUnitAt(k + 1) != _lf) {
            k += 2;
            continue;
          }
          _end = _end || k + 1 >= s.length;
          return null;
        }
        if (c == _gt) {
          final destination = unescape(s.substring(pos + 1, k));
          pos = k + 1;
          return destination;
        }
        if (c == _lt || c == _lf) {
          return null;
        }
        k++;
      }
      _end = true;
      return null;
    }
    final start = pos;
    var depth = 0;
    var k = pos;
    while (k < s.length) {
      final c = s.codeUnitAt(k);
      if (c == _backslash &&
          k + 1 < s.length &&
          _isEscapable(s.codeUnitAt(k + 1))) {
        k += 2;
      } else if (c == _lparen) {
        // no deeper than cmark takes: a destination of more opens is none,
        // and `[a](` repeated is parsed in time linear in it
        if (++depth > _maxParens) {
          return null;
        }
        k++;
      } else if (c == _rparen) {
        if (depth == 0) {
          break;
        }
        depth--;
        k++;
      } else if (c <= _space || c == 0x7F) {
        break;
      } else {
        k++;
      }
    }
    // ended by the end of the text, it may go on
    _end = _end || k >= s.length;
    if ((k == start && _peek(k) != _rparen) || depth != 0) {
      return null;
    }
    pos = k;
    return unescape(s.substring(start, k));
  }

  String? _title() {
    final open = _peek(pos);
    final close = switch (open) {
      0x22 || 0x27 => open,
      _lparen => _rparen,
      _ => -1,
    };
    if (close < 0) {
      return null;
    }
    var k = pos + 1;
    while (k < s.length) {
      final c = s.codeUnitAt(k);
      if (c == _backslash && k + 1 < s.length) {
        k += 2;
      } else if (c == close) {
        final title = unescape(s.substring(pos + 1, k));
        pos = k + 1;
        return title;
      } else if (open == _lparen && c == _lparen) {
        return null;
      } else {
        k++;
      }
    }
    _end = true;
    return null;
  }

  void _autolink() {
    final email = _emailAutolink.matchAsPrefix(s, pos);
    final uri = email == null ? _uriAutolink.matchAsPrefix(s, pos) : null;
    final match = email ?? uri;
    if (match == null) {
      // one that more text may still end with a `>`: nothing after it so
      // far that no autolink takes
      var k = pos + 1;
      while (k < s.length &&
          s.codeUnitAt(k) > _space &&
          s.codeUnitAt(k) != _lt &&
          s.codeUnitAt(k) != _gt) {
        k++;
      }
      _end = _end || k >= s.length;
      pos++;
      _text('<');
      return;
    }
    pos = match.end;
    final text = match[1]!;
    _root.append(
      _Node(_Kind.link)
        ..destination = email == null ? text : 'mailto:$text'
        ..append(_Node(_Kind.text, text)),
    );
  }

  void _reference() {
    final match = _entity.matchAsPrefix(s, pos);
    final decoded = match == null ? null : decodeEntity(match[0]!);
    if (decoded == null) {
      // one that more text may still end with a `;`
      var k = pos + 1;
      while (k < s.length && k - pos <= 33 && _isEntityPart(s.codeUnitAt(k))) {
        k++;
      }
      _end = _end || k >= s.length;
      pos++;
      _text('&');
    } else {
      pos = match!.end;
      _text(decoded);
    }
  }

  /// Text up to the next character that may start something else.
  void _plainText() {
    if (_extendedAutolink()) {
      return;
    }
    final start = pos++;
    while (pos < s.length) {
      final c = s.codeUnitAt(pos);
      if (c == _lf ||
          c == _backslash ||
          c == _backtick ||
          c == _star ||
          c == _underscore ||
          c == _tilde ||
          c == _lbracket ||
          c == _bang ||
          c == _rbracket ||
          c == _lt ||
          c == _amp ||
          (_math && c == _dollar) ||
          (_triggers != null && c < 128 && _triggers[c] != 0) ||
          ((c == 0x77 || c == 0x68 || c == 0x66) && _mayLinkAt(pos))) {
        break;
      }
      pos++;
    }
    final node = _Node(_Kind.text, s.substring(start, pos));
    _root.append(node);
    _afterPlain(node, start, pos);
  }

  /// After plain text from [start] to [end] of [s], its node [node]: with
  /// no bracket open, the emphasis that the runs which may close it since
  /// the last time make is matched now (as at the end; a match made now is
  /// the one made then, the closers taken in order). Where none is left to
  /// match and nothing so far looked at the end of the text, a cut after
  /// the last space of the text that what is no blank follows: no text
  /// after it changes the inlines before it ([InlineMemo]).
  void _afterPlain(_Node node, int start, int end) {
    if (_brackets case final bracket?) {
      _afterPlainInBracket(bracket, start, end);
      return;
    }
    if (_gaveUp) {
      return;
    }
    if (_delimiters == null) {
      _closers = 0;
    } else {
      if (_closers == 0) {
        return;
      }
      _closers = 0;
      _processEmphasis(null, keepOpeners: true);
      if (_delimiters != null) {
        var left = 0;
        for (var d = _delimiters; d != null && left <= 64; d = d.prev) {
          left++;
        }
        _gaveUp = left > 64;
        return;
      }
    }
    if (!cuts || _end) {
      return;
    }
    var q = end < s.length ? end : s.length - 1;
    while (q > start && !_mayCutAt(q)) {
      q--;
    }
    if (q <= start && _mayCutSpaceless(end)) {
      q = end;
    }
    if (q > start) {
      _cutAt = q;
      _cutNode = node;
      _cutStart = start;
    }
  }

  /// Whether the end [at] of a plain text with no space in it may be a cut
  /// all the same. Only where an extended autolink was tried and failed in
  /// this text (without it the text is as it was): a text of thousands of
  /// `www.a_` has no space to cut at, and is parsed whole for each piece.
  /// What is cut off must be what no text after it changes: no `@` is in
  /// the text, so that no address is made of what is before and after the
  /// cut, and no address of text that comes later reaches back to it,
  /// being at least [maxEmailLocal] code units short of the end.
  bool _mayCutSpaceless(int at) {
    if (!autolinkFailed || at > s.length - maxEmailLocal) {
      return false;
    }
    _hasAt ??= s.contains('@');
    return !_hasAt! && !_isBlank(s.codeUnitAt(at));
  }

  bool autolinkFailed;
  bool? _hasAt;

  /// After plain text from [start] to [end] of [s] with [bracket] open: if
  /// that is the only bracket, nothing but plain text is after it, no
  /// emphasis delimiter is on the list and nothing so far looked at the end
  /// of the text, a cut after the last space of the text, where the `[` is
  /// open still, with what came before the `[` as the inlines kept: a `]`
  /// that comes later may close it into a link, which the text after the
  /// cut is parsed with, but what is before the `[` is as it is. Without
  /// this the text of an unclosed `[` is parsed from its start each time
  /// more of it comes.
  void _afterPlainInBracket(_Bracket bracket, int start, int end) {
    if (start != _stretchEnd) {
      _stretchEnd = -1;
      return;
    }
    _stretchEnd = end;
    if (!cuts ||
        _end ||
        _gaveUp ||
        _overflowed ||
        _delimiters != null ||
        bracket.prev != null ||
        bracket.image ||
        !bracket.active) {
      return;
    }
    // the text before the `[` is cut off from it as a cut after a space is
    final before = bracket.node.prev;
    if (before != null &&
        before.kind == _Kind.text &&
        !before.literal.endsWith(' ')) {
      return;
    }
    var q = end < s.length ? end : s.length - 1;
    while (q > start && !_mayCutAt(q)) {
      q--;
    }
    if (q > start) {
      _bracketCutAt = q;
      _bracketCut = bracket;
    }
  }

  /// Whether plain text may be cut at [at]: before what is no blank (a
  /// line's trailing spaces stay with it), after a space or after a
  /// character no email address has (all of an address is in one text,
  /// [linkEmails]) that ends a code point: so text with no spaces, as
  /// Chinese or Japanese, is cut too.
  bool _mayCutAt(int at) {
    if (_isBlank(s.codeUnitAt(at))) {
      return false;
    }
    final c = s.codeUnitAt(at - 1);
    return c == _space || (c >= 0x80 && (c < 0xD800 || c > 0xDBFF));
  }

  /// Whether an extended autolink may start at [at]: at the start of a
  /// line, after whitespace or after `*`, `_`, `~` or `(`.
  bool _mayLinkAt(int at) {
    if (at == 0) {
      return true;
    }
    final c = s.codeUnitAt(at - 1);
    return c == _star ||
        c == _underscore ||
        c == _tilde ||
        c == _lparen ||
        isUnicodeWhitespace(c);
  }

  /// Links a `www.` address or an `http://`, `https://` or `ftp://` URL at
  /// [pos], as GFM does; false when none starts there.
  bool _extendedAutolink() {
    if (!_mayLinkAt(pos)) {
      return false;
    }
    // the start of one, cut off by the end of the text
    final left = s.length - pos;
    if (left < 8) {
      final rest = s.substring(pos);
      for (final start in const ['www.', 'http://', 'https://', 'ftp://']) {
        if (left < start.length && start.startsWith(rest)) {
          _end = true;
        }
      }
    }
    final www = s.startsWith('www.', pos);
    var domain = pos;
    if (!www) {
      for (final scheme in const ['http://', 'https://', 'ftp://']) {
        if (s.startsWith(scheme, pos)) {
          domain = pos + scheme.length;
        }
      }
      if (domain == pos) {
        return false;
      }
    }
    final domainEnd = _domain(domain, period: www);
    if (domainEnd < 0) {
      return false;
    }
    var end = domainEnd;
    while (end < s.length &&
        !isUnicodeWhitespace(s.codeUnitAt(end)) &&
        s.codeUnitAt(end) != _lt) {
      end++;
    }
    _end = _end || end >= s.length;
    end = _trimAutolink(pos, end);
    if (end <= domain) {
      return false;
    }
    final text = s.substring(pos, end);
    pos = end;
    _root.append(
      _Node(_Kind.link)
        ..destination = www ? 'http://$text' : text
        ..append(_Node(_Kind.text, text)),
    );
    return true;
  }

  /// The end of the domain name that starts at [start]; -1 for none, or for
  /// one with an underscore in its last two labels or, when [period], one
  /// without a period.
  int _domain(int start, {required bool period}) {
    if (start >= _domainFailFrom &&
        start < _domainFailBelow &&
        (period || !_domainFailNeedsPeriod)) {
      // a scan from a start before it ended where this one would, and its
      // last two labels are the same ones
      _end = _end || _domainFailEnd >= s.length;
      return -1;
    }
    var periods = 0;
    var underscores = 0;
    var lastUnderscores = 0;
    var lastPeriod = -1;
    var beforeLastPeriod = -1;
    var k = start;
    while (k < s.length) {
      if (k - start > maxDomain) {
        // too long to be one, whatever comes after it
        autolinkFailed = true;
        domainScanned += k - start;
        return -1;
      }
      final c = s.codeUnitAt(k);
      if (c == _underscore) {
        lastUnderscores++;
      } else if (c == 0x2E) {
        final next = _peek(k + 1);
        if (next < 0 ||
            !(next == 0x2D || next == _underscore) && !_isHostChar(next)) {
          break;
        }
        periods++;
        underscores = lastUnderscores;
        lastUnderscores = 0;
        beforeLastPeriod = lastPeriod;
        lastPeriod = k;
      } else if (c != 0x2D && !_isHostChar(c)) {
        break;
      }
      k++;
    }
    domainScanned += k - start;
    _end = _end || k >= s.length;
    if (k == start ||
        underscores > 0 ||
        lastUnderscores > 0 ||
        (period && periods == 0)) {
      // The characters that end a scan do not depend on where it starts, so
      // a start after this one and before the last period (the last label
      // has an underscore) or the one before it (the one before the last
      // does) ends where this one did with the same labels: it fails too.
      // So does any start before the end where no period is, for one that
      // needs a period. Without this a text of thousands of `www.a_` is
      // scanned to its end from each of them.
      var below = start;
      var needsPeriod = false;
      if (period && periods == 0) {
        below = k;
        needsPeriod = true;
      } else if (periods > 0) {
        if (lastUnderscores > 0) {
          below = lastPeriod;
        }
        if (underscores > 0 && beforeLastPeriod > below) {
          below = beforeLastPeriod;
        }
      }
      autolinkFailed = true;
      if (below > start) {
        _domainFailFrom = start;
        _domainFailBelow = below;
        _domainFailEnd = k;
        _domainFailNeedsPeriod = needsPeriod;
      }
      return -1;
    }
    return k;
  }

  /// The starts from [_domainFailFrom] up to [_domainFailBelow] that no
  /// domain ends from, in a scan that ended at [_domainFailEnd] ([_domain]).
  var _domainFailFrom = 0;
  var _domainFailBelow = 0;
  var _domainFailEnd = 0;
  var _domainFailNeedsPeriod = false;

  /// The end of an extended autolink from [start] to [until] once trailing
  /// punctuation, unbalanced closing parentheses and what looks like a
  /// character reference are left out.
  int _trimAutolink(int start, int until) {
    var end = until;
    var opening = 0;
    var closing = 0;
    for (var k = start; k < end; k++) {
      final c = s.codeUnitAt(k);
      if (c == _lparen) {
        opening++;
      } else if (c == _rparen) {
        closing++;
      }
    }
    while (end > start) {
      final c = s.codeUnitAt(end - 1);
      if (c == _rparen) {
        if (closing <= opening) {
          return end;
        }
        closing--;
        end--;
      } else if ('''?!.,:*_~'"'''.codeUnits.contains(c)) {
        end--;
      } else if (c == 0x3B) {
        var k = end - 2;
        while (k > start && _isAlnum(s.codeUnitAt(k))) {
          k--;
        }
        end = k < end - 2 && s.codeUnitAt(k) == _amp ? k : end - 1;
      } else {
        return end;
      }
    }
    return end;
  }

  /// How many delimiters that may open (`*`, `_`, `~`: [_kindOf]) are on the
  /// list now, kept as they are added and taken off it.
  final _openers = [0, 0, 0];

  static int _kindOf(int char) => switch (char) {
    0x2A => 0,
    0x5F => 1,
    _ => 2,
  };

  /// Whether emphasis within the brackets that [bottom] is the last
  /// delimiter before leaves a delimiter unmatched that one around them may
  /// match: a closer and an opener before them, or an opener and its
  /// character after [pos].
  bool _leavesEmphasis(_Delimiter? bottom) {
    final top = _delimiters;
    if (top == null || top == bottom) {
      return false;
    }
    var hasDelim = false;
    final inside = <_Delimiter>[];
    // the openers on the list that are not within the brackets: the ones
    // before them, which a closer within may match
    final before = [..._openers];
    for (_Delimiter? d = top; d != null && d != bottom; d = d.prev) {
      inside.add(d);
      if (d.open) {
        before[_kindOf(d.char)]--;
      }
      if (d.open || d.close) {
        hasDelim = true;
      }
    }
    if (!hasDelim) {
      return false;
    }
    _Delimiter? copy;
    for (final d in inside.reversed) {
      final next = _Delimiter(
        d.char,
        d.count,
        d.node,
        copy,
        d.open,
        d.close,
        d.original,
      );
      copy?.next = next;
      copy = next;
    }
    final unmatched = <_Delimiter>[];
    final counted = [..._openers];
    _delimiters = copy;
    _processEmphasis(null, unmatched: unmatched);
    _delimiters = top;
    for (var k = 0; k < 3; k++) {
      _openers[k] = counted[k];
    }
    if (unmatched.isEmpty) {
      return false;
    }
    var neededClosers = 0;
    var checkedLater = 0;
    for (final d in unmatched) {
      final bit = switch (d.char) {
        0x2A => 1,
        0x5F => 2,
        0x7E => 4,
        _ => 0,
      };
      if (d.open && (checkedLater & bit) == 0) {
        checkedLater |= bit;
        if (_later(d.char)) {
          return true;
        }
      }
      if (d.close) {
        neededClosers |= bit;
      }
    }
    if (neededClosers == 0) {
      return false;
    }
    // an opener of a kind a closer within needs, before the brackets
    for (var k = 0; k < 3; k++) {
      if (before[k] > 0 && (neededClosers & (1 << k)) != 0) {
        return true;
      }
    }
    return false;
  }

  /// Whether [char] comes after [pos]; where it does not, more text may
  /// bring it ([_end]).
  bool _later(int char) {
    if (!_hasLastDelims) {
      _hasLastDelims = true;
      _lastStar = s.lastIndexOf('*');
      _lastUnder = s.lastIndexOf('_');
      _lastTilde = s.lastIndexOf('~');
    }
    final last = switch (char) {
      0x2A => _lastStar,
      0x5F => _lastUnder,
      0x7E => _lastTilde,
      _ => s.indexOf(String.fromCharCode(char), pos),
    };
    if (last >= pos) {
      return true;
    }
    _end = true;
    return false;
  }

  /// Matches the delimiters above [bottom] into emphasis, strong emphasis
  /// and strikethrough and removes them. Where [unmatched] is given, the
  /// nodes stay as they are, and the delimiters that may open or close and
  /// are left unmatched are added to it. With [keepOpeners], those that
  /// may open and are left unmatched stay, for closers to come.
  void _processEmphasis(
    _Delimiter? bottom, {
    List<_Delimiter>? unmatched,
    bool keepOpeners = false,
  }) {
    final dry = unmatched != null;
    final openersBottom = <int, _Delimiter?>{};
    var closer = _delimiters;
    while (closer != null && closer != bottom && closer.prev != bottom) {
      closer = closer.prev;
    }
    if (closer == bottom && bottom != null) {
      // nothing above [bottom]: the walk would go on to the start of the list
      closer = null;
    }
    while (closer != null) {
      if (!closer.close) {
        closer = closer.next;
        continue;
      }
      final c = closer.char;
      final key = c == _tilde
          ? c * 8 + closer.count
          : c * 8 + (closer.open ? 3 : 0) + closer.original % 3;
      final limit = openersBottom.containsKey(key)
          ? openersBottom[key]
          : bottom;
      var opener = closer.prev;
      var found = false;
      while (opener != null && opener != bottom && opener != limit) {
        final odd =
            c != _tilde &&
            (closer.open || opener.close) &&
            closer.original % 3 != 0 &&
            (opener.original + closer.original) % 3 == 0;
        if (opener.char == c &&
            opener.open &&
            !odd &&
            (c != _tilde || opener.count == closer.count)) {
          found = true;
          break;
        }
        opener = opener.prev;
      }
      final old = closer;
      if (found) {
        closer = _wrap(opener!, closer, dry: dry);
      } else {
        unmatched?.add(closer);
        closer = closer.next;
        openersBottom[key] = old.prev;
        if (!old.open) {
          _remove(old);
        }
      }
    }
    while (!keepOpeners && _delimiters != null && _delimiters != bottom) {
      if (_delimiters!.open) {
        unmatched?.add(_delimiters!);
      }
      _remove(_delimiters!);
    }
  }

  /// Wraps what lies between [opener] and [closer] into emphasis, strong
  /// emphasis or strikethrough, unless [dry]; the delimiter to go on from.
  _Delimiter? _wrap(
    _Delimiter opener,
    _Delimiter closer, {
    required bool dry,
  }) {
    if (!dry && _tooDeep(opener.node.next, closer.node)) {
      // too deep to wrap: the closer stays text
      final next = closer.next;
      _remove(closer);
      return next;
    }
    final c = closer.char;
    final use = c == _tilde
        ? closer.count
        : closer.count >= 2 && opener.count >= 2
        ? 2
        : 1;
    opener.count -= use;
    closer.count -= use;
    final from = opener.node;
    final to = closer.node;
    if (!dry) {
      from.literal = from.literal.substring(0, from.literal.length - use);
      to.literal = to.literal.substring(0, to.literal.length - use);
      final wrapper = _Node(
        c == _tilde
            ? _Kind.strikethrough
            : use == 1
            ? _Kind.emphasis
            : _Kind.strong,
      );
      var child = from.next;
      while (child != null && child != to) {
        final next = child.next;
        wrapper.append(child);
        child = next;
      }
      from.insertAfter(wrapper);
    }
    // what lay between them goes off the list
    for (var d = opener.next; d != null && d != closer; d = d.next) {
      if (d.open) {
        _openers[_kindOf(d.char)]--;
      }
    }
    opener.next = closer;
    closer.prev = opener;
    if (opener.count == 0) {
      if (!dry) {
        from.unlink();
      }
      _remove(opener);
    }
    if (closer.count == 0) {
      if (!dry) {
        to.unlink();
      }
      final next = closer.next;
      _remove(closer);
      return next;
    }
    return closer;
  }

  void _remove(_Delimiter delimiter) {
    if (delimiter.open) {
      _openers[_kindOf(delimiter.char)]--;
    }
    delimiter.prev?.next = delimiter.next;
    if (delimiter.next == null) {
      _delimiters = delimiter.prev;
    } else {
      delimiter.next!.prev = delimiter.prev;
    }
  }

  List<MdInline> _convert(_Node parent, {required bool inLink}) =>
      _convertFrom(parent.first, inLink: inLink);

  /// The inlines of [first] and the nodes after it, up to [stop] (to the
  /// last where null), then [tail] as text.
  List<MdInline> _convertFrom(
    _Node? first, {
    required bool inLink,
    _Node? stop,
    String tail = '',
  }) {
    final out = <MdInline>[];
    final text = StringBuffer();
    void flush() {
      if (text.isNotEmpty) {
        final string = text.toString();
        text.clear();
        if (inLink) {
          out.add(MdText(string));
        } else {
          out.addAll(linkEmails(string));
        }
      }
    }

    for (var node = first; node != null && node != stop; node = node.next) {
      if (node.kind == _Kind.text) {
        text.write(node.literal);
        continue;
      }
      flush();
      final link =
          inLink ||
          node.kind == _Kind.link ||
          node.kind == _Kind.image ||
          node.kind == _Kind.reference;
      final children = _convert(node, inLink: link);
      out.add(switch (node.kind) {
        _Kind.code => MdCode(node.literal),
        _Kind.emphasis => MdEmphasis(children),
        _Kind.strong => MdStrong(children),
        _Kind.strikethrough => MdStrikethrough(children),
        _Kind.link => MdLink(node.destination, children, title: node.title),
        _Kind.image => MdImage(node.destination, children, title: node.title),
        _Kind.reference => MdReference(
          node.label,
          children,
          kind: node.referenceKind,
          image: node.image,
        ),
        _Kind.soft => const MdSoftBreak(),
        _Kind.hard => const MdHardBreak(),
        _Kind.custom => node.inline!,
        _Kind.text => throw StateError('text is merged'),
      });
    }
    text.write(tail);
    flush();
    return out;
  }
}

/// [text] as text and links of the email addresses in it, as GFM finds
/// them.
List<MdInline> linkEmails(String text) {
  if (!text.contains('@')) {
    return [MdText(text)];
  }
  final out = <MdInline>[];
  var done = 0;
  var at = text.indexOf('@');
  while (at >= 0) {
    var start = at;
    while (start > done && at - start < maxEmailLocal) {
      final c = text.codeUnitAt(start - 1);
      if (!_isAlnum(c) && !'.+-_'.codeUnits.contains(c)) {
        break;
      }
      start--;
    }
    var end = at + 1;
    var periods = 0;
    while (end < text.length) {
      final c = text.codeUnitAt(end);
      if (c == 0x2E &&
          end + 1 < text.length &&
          _isAlnum(text.codeUnitAt(end + 1))) {
        periods++;
      } else if (!_isAlnum(c) && c != 0x2D && c != _underscore) {
        break;
      }
      end++;
    }
    // a period is taken only before a letter or digit, so the address
    // never ends in one
    final lastOk = end > at + 1 && _isAlpha(text.codeUnitAt(end - 1));
    if (start < at && periods > 0 && lastOk) {
      if (start > done) {
        out.add(MdText(text.substring(done, start)));
      }
      final address = text.substring(start, end);
      out.add(MdLink('mailto:$address', [MdText(address)]));
      done = end;
    }
    at = text.indexOf('@', at + 1 > done ? at + 1 : done);
  }
  if (done < text.length) {
    out.add(MdText(text.substring(done)));
  }
  return out;
}

bool _isAlpha(int c) => (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);
