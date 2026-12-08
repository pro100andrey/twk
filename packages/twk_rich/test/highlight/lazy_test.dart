// Lexing on demand: nothing is lexed when source is made, a line asked for
// is lexed from the checkpoint above it, and an edit lexes nothing. Written
// against what `Highlighter` offers whether it lexes eagerly or not
// (`tokens`, `replaceLines`) plus a lexer that counts its lines.
import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';

import 'highlighter_test.dart' show CommentLexer;
import 'tokens.dart';

/// [CommentLexer] that counts the lines it lexes.
final class CountingLexer extends Lexer {
  CountingLexer();

  var lines = 0;

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    lines++;
    return const CommentLexer().lexLine(s, state);
  }
}

/// Every line ends in a state of its own (its number), which is why a
/// source of it outgrows the table of states; a line is a comment when the
/// number the line before ended in is odd.
final class ChainLexer extends Lexer {
  const ChainLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    final before = s.states[state]?.flags ?? 0;
    s.emitRest(before.isOdd ? TokenKind.comment : TokenKind.plain);
    return s.states.state(1, flags: int.parse(s.line.substring(5)));
  }
}

String text(int lines, {Map<int, String> at = const {}}) => [
  for (var i = 0; i < lines; i++) at[i] ?? 'line $i',
].join('\n');

void main() {
  late CountingLexer lexer;
  late Language language;

  setUp(() {
    lexer = CountingLexer();
    language = Language(name: 'counting', lexer: lexer);
  });

  test('making the source lexes no line', () {
    Highlighter(language, text(10000));
    expect(lexer.lines, 0);
  });

  test('a line at the top is lexed alone, one in the middle from its '
      'checkpoint', () {
    final code = Highlighter(language, text(10000))..tokens(0);
    expect(lexer.lines, 1);
    lexer.lines = 0;
    code.tokens(130); // checkpoints 1 and 2 first: lines 0 to 127
    expect(lexer.lines, lessThanOrEqualTo(128 + 3));
    lexer.lines = 0;
    code.tokens(131); // next to the last asked: one line
    expect(lexer.lines, 1);
  });

  test('a line asked for twice is lexed once', () {
    final code = Highlighter(language, text(1000))..tokens(500);
    lexer.lines = 0;
    code
      ..tokens(500)
      ..tokens(499);
    expect(lexer.lines, 0);
  });

  test('an edit lexes no line, and the lines above it are not lexed '
      'again', () {
    final code = Highlighter(language, text(1000));
    for (var i = 0; i < 1000; i += 10) {
      code.tokens(i);
    }
    lexer.lines = 0;
    code.replaceLines(500, 501, ['/* x']);
    expect(lexer.lines, 0);
    code
      ..tokens(100)
      ..tokens(499);
    expect(lexer.lines, 0, reason: 'above the edit, still kept');
  });

  test('the lines below a comment an edit opens are lexed as comments '
      'when asked for', () {
    // a line far down is lexed from a guess until the checkpoints above it
    // are known: the tokens are told after they are
    String last(Highlighter code) {
      code.catchUp(1 << 30);
      return describe(code.tokens(999));
    }

    final code = Highlighter(language, text(1000))
      ..tokens(999)
      ..replaceLines(10, 11, ['/* x']);
    expect(last(code), 'comment"line 999"');
    code.replaceLines(10, 11, ['x']);
    expect(last(code), '"line 999"');
    code.replaceLines(10, 11, ['/* x']);
    expect(last(code), 'comment"line 999"');
    code.replaceLines(10, 11, ['/* x */']);
    expect(last(code), '"line 999"');
  });

  group('after an edit', () {
    // a hundred thousand lines, a comment's end on line 200
    String big() => text(100000, at: {200: 'end */'});

    test('the checkpoints below a comment an edit opens are known again '
        'where its end is', () {
      final code = Highlighter(language, big())..catchUp(1 << 30);
      expect(code.isCaughtUp, isTrue);
      lexer.lines = 0;
      code
        ..replaceLines(0, 1, ['/* x'])
        ..catchUp(1 << 30);
      // lines 0 to 255: four checkpoints, the fourth equal to the one it
      // had
      expect(lexer.lines, 256);
      expect(describe(code.tokens(150)), 'comment"line 150"');
      expect(describe(code.tokens(99999)), '"line 99999"');
      expect(code.isCaughtUp, isTrue);

      lexer.lines = 0;
      code
        ..replaceLines(0, 1, ['line 0'])
        ..catchUp(1 << 30);
      expect(lexer.lines, 256);
      expect(describe(code.tokens(150)), '"line 150"');
    });

    test('an edit that leaves the states alone lexes one checkpoint', () {
      final code = Highlighter(language, big())..catchUp(1 << 30);
      lexer.lines = 0;
      code
        ..replaceLines(5, 6, ['changed'])
        ..catchUp(1 << 30);
      expect(lexer.lines, 64);
      expect(code.isCaughtUp, isTrue);
    });

    test('lines added by whole checkpoints keep the states below', () {
      final code = Highlighter(language, big())..catchUp(1 << 30);
      lexer.lines = 0;
      code
        ..replaceLines(5, 5, [for (var i = 0; i < 128; i++) 'new $i'])
        ..catchUp(1 << 30);
      expect(lexer.lines, 64 * 3);
      expect(code.isCaughtUp, isTrue);
      expect(describe(code.tokens(100127)), '"line 99999"');
    });

    test('lines added by other than whole checkpoints lex on to the end', () {
      final code = Highlighter(language, text(1000))
        ..catchUp(1 << 30)
        ..replaceLines(5, 5, ['new']);
      expect(describe(code.tokens(1000)), '"line 999"');
    });
  });

  group('a jump', () {
    test('far past the lines known lexes the lines shown, not those above '
        'them', () {
      final code = Highlighter(language, text(100000));
      expect(describe(code.tokens(99999)), '"line 99999"');
      expect(lexer.lines, lessThanOrEqualTo(64));
      expect(code.isCaughtUp, isFalse);
      lexer.lines = 0;
      expect(describe(code.tokens(99950)), '"line 99950"');
      expect(lexer.lines, lessThanOrEqualTo(64));
    });

    test('a guess that proves right is left alone', () {
      var corrected = 0;
      final code = Highlighter(language, text(100000))
        ..onCorrected = () {
          corrected++;
        }
        ..tokens(99999)
        ..tokens(50000);
      while (!code.isCaughtUp) {
        code.catchUp(1 << 16);
      }
      expect(corrected, 0);
      expect(describe(code.tokens(99999)), '"line 99999"');
    });

    test('a guess that proves wrong is corrected when lexing gets there', () {
      var corrected = 0;
      final code = Highlighter(language, text(100000, at: {10: '/* open'}))
        ..onCorrected = () {
          corrected++;
        };
      expect(
        describe(code.tokens(99999)),
        '"line 99999"',
        reason: 'lexed as if nothing were open: the guess',
      );
      expect(corrected, 0);
      while (!code.isCaughtUp) {
        code.catchUp(1 << 16);
      }
      expect(corrected, greaterThan(0));
      expect(describe(code.tokens(99999)), 'comment"line 99999"');
      expect(describe(code.tokens(50000)), 'comment"line 50000"');
    });

    test('a guess made across checkpoints is checked at each', () {
      final code = Highlighter(language, text(100000, at: {99800: '/* open'}));
      // 99999 is lexed from the checkpoint above it, the guess nothing open
      expect(describe(code.tokens(99999)), '"line 99999"');
      // 99901 from the one above it, another guess
      expect(describe(code.tokens(99901)), '"line 99901"');
      while (!code.isCaughtUp) {
        code.catchUp(1 << 16);
      }
      expect(describe(code.tokens(99901)), 'comment"line 99901"');
      expect(describe(code.tokens(99999)), 'comment"line 99999"');
      expect(describe(code.tokens(99700)), '"line 99700"');
    });

    test('an edit forgets the guesses below it', () {
      final code = Highlighter(language, text(100000))
        ..tokens(99999)
        ..replaceLines(10, 11, ['/* open']);
      expect(describe(code.tokens(99999)), isNotEmpty);
      while (!code.isCaughtUp) {
        code.catchUp(1 << 16);
      }
      expect(describe(code.tokens(99999)), 'comment"line 99999"');
    });
  });

  group('walking', () {
    String comments() => text(
      5000,
      at: {100: '/* open', 300: 'close */', 4999: '/* x', 3000: 'y */ /* z'},
    );

    test('gives each line its tokens, as asking for them does', () {
      final walked = <String>[];
      final source = Highlighter(language, comments());
      source.walk(
        0,
        5000,
        (line, tokens) =>
            walked.add(describe(tokens.toTokens(source.line(line)))),
      );
      final asked = Highlighter(language, comments())..catchUp(1 << 30);
      for (var i = 0; i < 5000; i++) {
        expect(walked[i], describe(asked.tokens(i)), reason: 'line $i');
      }
    });

    test('from the middle, to the middle', () {
      final code = Highlighter(language, comments());
      final lines = <int>[];
      code.walk(150, 250, (line, tokens) {
        lines.add(line);
        expect(tokens.count, 1, reason: 'a comment: $line');
        expect(tokens.tokenKind(0), TokenKind.comment);
      });
      expect(lines, [for (var i = 150; i < 250; i++) i]);
      code.walk(7, 7, (_, _) => fail('no line'));
    });

    test('lexes each line once, keeps none, and makes the checkpoints '
        'known', () {
      final code = Highlighter(language, text(100000))
        ..walk(0, 100000, (_, _) {});
      expect(lexer.lines, 100000);
      expect(code.isCaughtUp, isTrue);
      lexer.lines = 0;
      code.tokens(99999);
      expect(lexer.lines, lessThanOrEqualTo(64), reason: 'from a checkpoint');
    });
  });

  test('states past the size of the table are collected, and lexing goes on '
      'right', () {
    final chain = Highlighter(
      const Language(name: 'chain', lexer: ChainLexer()),
      text(150000),
    );
    while (!chain.isCaughtUp) {
      chain.catchUp(1 << 20);
    }
    for (final i in [1, 64, 65, 100000, 100001, 149999]) {
      expect(
        describe(chain.tokens(i)),
        (i - 1).isOdd ? 'comment"line $i"' : '"line $i"',
        reason: 'line $i',
      );
    }
  });
}
