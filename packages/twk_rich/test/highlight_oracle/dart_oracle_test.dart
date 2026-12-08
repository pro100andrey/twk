/// The Dart lexer against the SDK's own scanner, on every Dart file of this
/// repository: character by character, the two must agree on what is a
/// comment, a string, a number and a keyword. Ported from bloom's
/// `code_highlight`.
///
/// Where they differ is a known disagreement, listed in `_known` with its
/// reason; anything else fails the test.
@TestOn('vm')
library;

import 'dart:io';
import 'dart:typed_data';

// The scanner the analyzer and the compilers share: the definition of Dart's
// tokens, and only this test uses it.
import 'package:_fe_analyzer_shared/src/scanner/scanner.dart' as fe;
import 'package:_fe_analyzer_shared/src/scanner/token.dart' as fe;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart' show maxTokenizedLineLength;

import 'adapter.dart';

const _other = 0;
const _comment = 1;
const _string = 2;
const _number = 3;
const _keyword = 4;

const _names = ['other', 'comment', 'string', 'number', 'keyword'];

/// A span where the two disagree: what the scanner says (want), what the
/// lexer says (got), and the text of the span.
typedef _Span = ({
  int want,
  int got,
  String text,
  String line,
  int column,
});

/// A disagreement that is understood: why, for the spans it matches.
typedef _Known = ({String why, bool Function(_Span) matches});

/// The words the scanner calls keywords that Dart lets stand as names: its
/// built-in identifiers and contextual keywords.
const _soft = {
  'abstract', 'as', 'async', 'await', 'base', 'covariant', 'deferred',
  'dynamic', 'enum', 'export', 'extension', 'external', 'factory', 'Function',
  'get', 'hide', 'implements', 'import', 'inline', 'interface', 'late',
  'library',
  'mixin',
  'native',
  'of',
  'on',
  'operator',
  'out',
  'part',
  'patch',
  'required',
  'sealed',
  'set',
  'show',
  'source',
  'static',
  'super',
  'sync',
  'type',
  'typedef',
  'void', 'when', 'yield', //
};

/// The disagreements the lexer is held to be allowed. Each has a reason; a
/// lexer bug goes here only while it is open, and is named in the
/// reflection on `rich-a3-state-table`.
final List<_Known> _known = [
  (
    why:
        'a symbol literal, `#name`, is a keyword to the lexer by design, the '
        'scanner has a `#` and an identifier',
    matches: (s) => s.want == _other && s.got == _keyword && s.text[0] == '#',
  ),
  (
    why:
        'the scanner marks a built-in identifier or contextual keyword '
        '(`async`, `get`, `on`, `show`...) a keyword wherever it stands, even '
        'as a name; the lexer tells them apart by where they stand',
    matches: (s) =>
        s.want == _keyword && s.got == _other && _soft.contains(s.text),
  ),
  (
    why:
        'a word after a dot is a member name to the lexer, `.new` of a '
        'constructor tear-off included; the scanner says keyword',
    matches: (s) =>
        s.want == _keyword &&
        s.got == _other &&
        s.text == 'new' &&
        s.line.substring(0, s.column).endsWith('.'),
  ),
  (
    why:
        'LEXER BUG: a keyword after a spread, `...switch (x) {}`, '
        '`...const []`, `...final args`, is taken for a member name, as '
        'after a single dot',
    matches: (s) =>
        s.want == _keyword &&
        s.got == _other &&
        s.line.substring(0, s.column).endsWith('...'),
  ),
  (
    why:
        r'LEXER BUG: the name after `$` in a string takes code units beyond '
        r"ASCII as part of it (`'$width×$height'`); Dart's identifiers are "
        'ASCII, the string goes on',
    matches: (s) =>
        s.want == _string && s.got == _other && s.text.codeUnitAt(0) >= 0x80,
  ),
  (
    why:
        r'LEXER BUG: where the `}` that closes a `${` comes on a later line '
        r'than the `${`, the lexer goes back to code, not to the string, so '
        "the rest of the string is code and the string's closing quote opens "
        'another',
    matches: (s) =>
        s.want != s.got &&
        (s.want == _string || s.got == _string) &&
        s.line.substring(0, s.column).contains('}'),
  ),
];

Uint8List _oracle(String source) {
  final cats = Uint8List(source.length);
  void mark(int from, int to, int cat) => cats.fillRange(from, to, cat);

  fe.Token? t = fe.scanString(source, includeComments: true).tokens;
  while (t != null) {
    fe.Token? c = t.precedingComments;
    while (c != null) {
      mark(c.offset, c.end, _comment);
      c = c.next;
    }
    if (t.isEof) {
      break;
    }
    final type = t.type;
    if (type == fe.TokenType.STRING) {
      mark(t.offset, t.end, _string);
    } else if (type == fe.TokenType.INT ||
        type == fe.TokenType.INT_WITH_SEPARATORS ||
        type == fe.TokenType.DOUBLE ||
        type == fe.TokenType.DOUBLE_WITH_SEPARATORS ||
        type == fe.TokenType.HEXADECIMAL ||
        type == fe.TokenType.HEXADECIMAL_WITH_SEPARATORS) {
      mark(t.offset, t.end, _number);
    } else if (t.isKeyword &&
        t.previous?.type != fe.TokenType.STRING_INTERPOLATION_IDENTIFIER) {
      // The one place the lexer departs from the scanner on purpose: the name
      // in `'$source'` is a keyword to the scanner, which cannot tell, and a
      // variable to whoever reads the string.
      mark(t.offset, t.end, _keyword);
    }
    t = t.next;
  }
  return cats;
}

Uint8List _ours(String source) {
  final cats = Uint8List(source.length);
  for (final line in lexSource(dartOracleLanguage, source)) {
    for (final run in line.runs) {
      final cat = switch (run.kind) {
        TokenKind.comment => _comment,
        TokenKind.string || TokenKind.escape => _string,
        TokenKind.number => _number,
        TokenKind.keyword || TokenKind.constant => _keyword,
        _ => _other,
      };
      cats.fillRange(line.offset + run.start, line.offset + run.end, cat);
    }
  }
  return cats;
}

/// The spans of [source] where the two disagree, a span being a run of
/// characters on one line with the same two answers.
Iterable<(int, _Span)> _spans(String source) sync* {
  final want = _oracle(source);
  final got = _ours(source);
  var i = 0;
  var start = 0; // where the line of [i] starts
  while (i < source.length) {
    final c = source.codeUnitAt(i);
    // Line breaks are never inside a run, and a comment or a multi-line
    // string the scanner spans over one is not a disagreement. Nor is what
    // a line has past maxTokenizedLineLength, which is not lexed.
    if (c == 0x0A) {
      start = i + 1;
    }
    if (c == 0x0A ||
        c == 0x0D ||
        want[i] == got[i] ||
        i - start >= maxTokenizedLineLength) {
      i++;
      continue;
    }
    var j = i + 1;
    while (j < source.length &&
        source.codeUnitAt(j) != 0x0A &&
        source.codeUnitAt(j) != 0x0D &&
        want[j] == want[i] &&
        got[j] == got[i]) {
      j++;
    }
    final lineStart = source.lastIndexOf('\n', i) + 1;
    final lineEnd = source.indexOf('\n', i);
    yield (
      i,
      (
        want: want[i],
        got: got[i],
        text: source.substring(i, j),
        column: i - lineStart,
        line: source.substring(
          lineStart,
          lineEnd < 0 ? source.length : lineEnd,
        ),
      ),
    );
    i = j;
  }
}

/// The disagreements in the source that no known entry covers, as lines a
/// person can read.
List<String> unknownDisagreements(String path, String source) {
  final out = <String>[];
  for (final (offset, span) in _spans(source)) {
    if (_known.any((k) => k.matches(span))) {
      continue;
    }
    final line = '\n'.allMatches(source.substring(0, offset)).length + 1;
    out.add(
      '$path:$line: scanner says ${_names[span.want]}, '
      'lexer says ${_names[span.got]} for `${span.text}`\n  ${span.line}',
    );
  }
  return out;
}

/// How many there are, how often each kind of disagreement comes (the first
/// line's "scanner says ... for `text`") and the first few in full.
String _summary(List<String> wrong) {
  final kinds = <String, int>{};
  for (final w in wrong) {
    final key = w.substring(w.indexOf(': scanner') + 2, w.indexOf('\n'));
    kinds[key] = (kinds[key] ?? 0) + 1;
  }
  final top = kinds.entries.toList()..sort((a, b) => b.value - a.value);
  return '${wrong.length} unknown:\n'
      '${top.take(40).map((e) => '${e.value}x ${e.key}').join('\n')}\n\n'
      '${wrong.take(10).join('\n')}';
}

void main() {
  final files = repoFiles('.dart');

  test('there are Dart files to hold the lexer to', () {
    expect(files.length, greaterThan(500));
  });

  test('every Dart file of the repository reads as the scanner reads it', () {
    final wrong = <String>[];
    for (final file in files) {
      wrong.addAll(
        unknownDisagreements(
          p.relative(file, from: repoRoot),
          File(file).readAsStringSync(),
        ),
      );
    }
    expect(wrong, isEmpty, reason: _summary(wrong));
  });

  test('the known disagreements are still seen', () {
    final seen = List.filled(_known.length, 0);
    for (final file in files) {
      for (final (_, span) in _spans(File(file).readAsStringSync())) {
        for (var k = 0; k < _known.length; k++) {
          if (_known[k].matches(span)) {
            seen[k]++;
          }
        }
      }
    }
    expect(
      seen,
      everyElement(greaterThan(0)),
      reason:
          'a known entry that '
          'no longer matches anything is to be removed: $seen',
    );
  });
}
