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
    final code = Highlighter(language, text(1000))
      ..tokens(999)
      ..replaceLines(10, 11, ['/* x']);
    expect(describe(code.tokens(999)), 'comment"line 999"');
    code.replaceLines(10, 11, ['x']);
    expect(describe(code.tokens(999)), '"line 999"');
    code.replaceLines(10, 11, ['/* x']);
    expect(describe(code.tokens(999)), 'comment"line 999"');
    code.replaceLines(10, 11, ['/* x */']);
    expect(describe(code.tokens(999)), '"line 999"');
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
        ..tokens(99999);
      // lines 0 to 255 (four checkpoints, the fourth equal to the one it
      // had), then the line asked for from the checkpoint above it
      expect(lexer.lines, lessThanOrEqualTo(256 + 64));
      expect(describe(code.tokens(150)), 'comment"line 150"');
      expect(describe(code.tokens(99999)), '"line 99999"');
      expect(code.isCaughtUp, isTrue);

      lexer.lines = 0;
      code
        ..replaceLines(0, 1, ['line 0'])
        ..tokens(99999);
      expect(lexer.lines, lessThanOrEqualTo(256 + 64));
      expect(describe(code.tokens(150)), '"line 150"');
    });

    test('an edit that leaves the states alone lexes one checkpoint', () {
      final code = Highlighter(language, big())..catchUp(1 << 30);
      lexer.lines = 0;
      code
        ..replaceLines(5, 6, ['changed'])
        ..tokens(99999);
      expect(lexer.lines, lessThanOrEqualTo(64 + 64));
      expect(code.isCaughtUp, isTrue);
    });

    test('lines added by whole checkpoints keep the states below', () {
      final code = Highlighter(language, big())..catchUp(1 << 30);
      lexer.lines = 0;
      code
        ..replaceLines(5, 5, [for (var i = 0; i < 128; i++) 'new $i'])
        ..tokens(100127);
      expect(lexer.lines, lessThanOrEqualTo(64 * 3 + 64));
      expect(describe(code.tokens(100127)), '"line 99999"');
    });

    test('lines added by other than whole checkpoints lex on to the end', () {
      final code = Highlighter(language, text(1000))
        ..catchUp(1 << 30)
        ..replaceLines(5, 5, ['new']);
      expect(describe(code.tokens(1000)), '"line 999"');
    });
  });
}
