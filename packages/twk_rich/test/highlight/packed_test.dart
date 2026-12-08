// Tokens packed: `PackedToken`, `LineTokens` and its `tokenAt`, the cap on
// the length of a line, and a `Highlighter` keeping what a fresh lex would
// give through random edits.
import 'dart:math';

import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';

import 'highlighter_test.dart' show comments;

/// Every line of [code] as a list of (kind, start, end).
List<List<(TokenKind, int, int)>> shape(Highlighter code) => [
  for (var i = 0; i < code.lineCount; i++)
    [
      for (final t in code.lineTokens(i).shaped(code.line(i)))
        (t.$1, t.$2, t.$3),
    ],
];

extension on LineTokens {
  /// The tokens with their plain tail as (kind, start, end).
  List<(TokenKind, int, int)> shaped(String line) {
    final result = <(TokenKind, int, int)>[
      for (var i = 0; i < count; i++)
        (tokenKind(i), tokenStart(i), tokenEnd(i)),
    ];
    if (lastEnd < line.length) {
      result.add((TokenKind.plain, lastEnd, line.length));
    }
    return result;
  }
}

void main() {
  group('a packed token', () {
    test('holds its end above its kind', () {
      final t = PackedToken(300, TokenKind.comment);
      expect(t.end, 300);
      expect(t.kind, TokenKind.comment);
      final last = PackedToken(maxTokenizedLineLength, TokenKind.heading);
      expect(last.end, maxTokenizedLineLength);
      expect(last.kind, TokenKind.heading);
    });
  });

  group('line tokens', () {
    // `if (x) 1`: keyword 0-2, plain 2-4 (kept), operator 4-5 ...
    LineTokens make(List<(TokenKind, int)> tokens) {
      final s = TokenScanner('0123456789' * 3);
      for (final (kind, end) in tokens) {
        s.emit(kind, end);
      }
      return s.packed;
    }

    test('give the start, end and kind of each token', () {
      final t = make([
        (TokenKind.keyword, 2),
        (TokenKind.plain, 4),
        (TokenKind.number, 9),
      ]);
      expect(t.count, 3);
      expect([for (var i = 0; i < 3; i++) t.tokenStart(i)], [0, 2, 4]);
      expect([for (var i = 0; i < 3; i++) t.tokenEnd(i)], [2, 4, 9]);
      expect(t.tokenKind(2), TokenKind.number);
    });

    test('leave the rest of the line, and a last plain token, implicit', () {
      expect(make([(TokenKind.keyword, 2)]).count, 1);
      expect(make([(TokenKind.keyword, 2), (TokenKind.plain, 30)]).count, 1);
      expect(make([(TokenKind.plain, 30)]).count, 0);
      expect(make([]).count, 0);
      expect(make([(TokenKind.keyword, 2)]).lastEnd, 2);
    });

    test('find the token at an offset at the boundaries', () {
      final t = make([
        (TokenKind.keyword, 2),
        (TokenKind.plain, 4),
        (TokenKind.number, 9),
      ]);
      expect(t.tokenAt(0), 0);
      expect(t.tokenAt(1), 0);
      expect(t.tokenAt(2), 1, reason: 'the end of a token is the next one');
      expect(t.tokenAt(3), 1);
      expect(t.tokenAt(4), 2);
      expect(t.tokenAt(8), 2);
      expect(t.tokenAt(9), 3, reason: 'the plain tail');
      expect(t.tokenAt(29), 3);
    });

    test('find the token at any offset of a long line as a scan does', () {
      final random = Random(7);
      final s = TokenScanner('x' * 5000);
      var at = 0;
      while (at < 5000) {
        at = min(5000, at + 1 + random.nextInt(9));
        s.emit(TokenKind.values[random.nextInt(TokenKind.values.length)], at);
      }
      final t = s.packed;
      for (var offset = 0; offset < 5000; offset++) {
        var linear = 0;
        while (linear < t.count && t.tokenEnd(linear) <= offset) {
          linear++;
        }
        expect(t.tokenAt(offset), linear, reason: 'offset $offset');
      }
    });
  });

  group('a long line', () {
    test('is lexed up to the cap and plain after it', () {
      final line = 'ab ' * (1024 * 1024 ~/ 3);
      final code = Highlighter(
        const Language(name: 'x', lexer: _WordLexer()),
        line,
      );
      final t = code.lineTokens(0);
      expect(t.lastEnd, lessThanOrEqualTo(maxTokenizedLineLength));
      expect(t.lastEnd, greaterThan(maxTokenizedLineLength - 3));
      expect(t.tokenAt(maxTokenizedLineLength), t.count);
      final tokens = code.tokens(0);
      expect(tokens.last.kind, TokenKind.plain);
      expect(tokens.fold<int>(0, (n, t) => n + t.text.length), line.length);
    });

    test('is not cut inside a surrogate pair', () {
      final line = '${'a' * (maxTokenizedLineLength - 1)}\u{1F600}tail';
      final s = TokenScanner(line);
      expect(s.line.length, maxTokenizedLineLength - 1);
    });
  });

  group('edits', () {
    test('give the tokens a fresh lex does, over seeded random ones', () {
      const alphabet = ['/*', '*/', 'a', ' ', 'bc', '/', '*', 'x y'];
      for (var seed = 0; seed < 20; seed++) {
        final random = Random(seed);
        String lineOf() => [
          for (var k = random.nextInt(6); k > 0; k--)
            alphabet[random.nextInt(alphabet.length)],
        ].join();
        final lines = [for (var i = 0; i < 300; i++) lineOf()];
        final code = Highlighter(comments, lines.join('\n'));
        for (var step = 0; step < 60; step++) {
          if (random.nextBool()) {
            code.lineTokens(random.nextInt(code.lineCount));
          }
          final start = random.nextInt(lines.length + 1);
          final end = min(lines.length, start + random.nextInt(4));
          final put = [for (var k = random.nextInt(4); k > 0; k--) lineOf()];
          lines.replaceRange(start, end, put);
          code.replaceLines(start, end, put);
          if (lines.isEmpty) {
            lines.add('');
          }
          expect(code.lineCount, lines.length);
          if (step % 7 == 0) {
            expect(
              shape(code),
              shape(Highlighter(comments, lines.join('\n'))),
              reason: 'seed $seed step $step',
            );
          }
        }
      }
    });
  });

  group('catching up', () {
    test('makes every checkpoint known, a slice at a time', () {
      final code = Highlighter(
        comments,
        [for (var i = 0; i < 1000; i++) 'line $i'].join('\n'),
      );
      expect(code.isCaughtUp, isFalse);
      final job = HighlighterCatchUp(code);
      var steps = 0;
      while (!job.isDone) {
        expect(job.step(2000), greaterThan(0));
        steps++;
      }
      expect(steps, greaterThan(1));
      expect(code.isCaughtUp, isTrue);
      code.replaceLines(0, 1, ['/*']);
      expect(code.isCaughtUp, isFalse);
    });
  });
}

/// Words of letters as `string`, the rest plain.
final class _WordLexer extends Lexer {
  const _WordLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    while (!s.atEnd) {
      final end = s.endWhile((u) => u != 0x20);
      if (end > s.pos) {
        s.emit(TokenKind.string, end);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return StateId.root;
  }
}
