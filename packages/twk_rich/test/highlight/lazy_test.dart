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
  Object? lexLine(TokenScanner s, Object? state) {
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
}
