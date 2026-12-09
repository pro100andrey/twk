// The protocol of embedded languages in the engine: a guest ends at the
// host's raw delimiter wherever it is lexing, or at the unmatched closing
// bracket it finds in its own code; its state lives in the host's frame.
import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';

const _balanced = BalancedEmbedExit(openChar: 0x7B, closeChar: 0x7D);

/// A host of toy text in which `{` opens code of [guest] that a `}` ends.
final class _Braces extends Lexer {
  const _Braces(this.guest);

  final Lexer guest;

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    while (!s.atEnd) {
      if (frame != null) {
        frame = s.embed(guest, frame, _balanced);
        if (frame == null && s.current == 0x7D) {
          s.emitLength(TokenKind.punctuation, 1);
        }
      } else if (s.current == 0x7B) {
        s.emitLength(TokenKind.punctuation, 1);
        frame = s.states.node(0);
      } else {
        s.emit(
          TokenKind.plain,
          s.endWhile((unit) => unit != 0x7B, s.pos + 1),
        );
      }
    }
    return s.states.idOf(frame);
  }
}

/// The raw text `</x>`, which ends a guest wherever it is.
final class _Raw extends RawEmbedExit {
  const _Raw();

  @override
  int findExit(TokenScanner s, int from, int limit, LexStateNode hostFrame) {
    final at = s.indexFrom('</x>', from);
    return at < 0 || at >= limit ? limit : at;
  }
}

/// A host of toy text in which `<x>` starts a guest that `</x>` ends.
final class _Tags extends Lexer {
  const _Tags(this.guest);

  final Lexer guest;

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    while (!s.atEnd) {
      if (frame != null) {
        frame = s.embed(guest, frame, const _Raw());
        if (frame == null) {
          s.emitLength(TokenKind.tag, 4);
        }
      } else if (s.startsWith('<x>')) {
        s.emitLength(TokenKind.tag, 3);
        frame = s.states.node(0);
      } else {
        s.emit(
          TokenKind.plain,
          s.endWhile((unit) => unit != 0x3C, s.pos + 1),
        );
      }
    }
    return s.states.idOf(frame);
  }
}

List<(TokenKind, String)> _tokens(Lexer host, String source, [int line = 0]) =>
    [
      for (final t in Highlighter(
        Language(name: 'host', lexer: host),
        source,
      ).tokens(line))
        (t.kind, t.text),
    ];

void main() {
  final js = javascriptLanguage.lexer;

  group('a balanced exit', () {
    test('is not a bracket in a string', () {
      // the guest has ended on line 0: line 1 is the host's text again
      expect(_tokens(_Braces(js), 'a{ "}" }b\n}', 1), [
        (TokenKind.plain, '}'),
      ]);
      expect(_tokens(_Braces(js), 'a{ "}" }b'), [
        (TokenKind.plain, 'a'),
        (TokenKind.punctuation, '{'),
        (TokenKind.plain, ' '),
        (TokenKind.string, '"}"'),
        (TokenKind.plain, ' '),
        (TokenKind.punctuation, '}'),
        (TokenKind.plain, 'b'),
      ]);
    });

    test('ends Dart code in an interpolation at the right bracket', () {
      const source = r"'${ '}' } ${ /* } */ {1}.length } ${ [for (;;) {}] }'";
      final tokens = Highlighter(dartLanguage, source).tokens(0);
      expect(tokens.map((t) => t.text).join(), source);
      expect(
        tokens.where((t) => t.kind == TokenKind.string).map((t) => t.text),
        ["'", "'}'", ' ', ' ', "'"],
      );
    });

    test('is not a bracket in a comment', () {
      expect(_tokens(_Braces(js), 'a{ /* } */ }b\n}', 1), [
        (TokenKind.plain, '}'),
      ]);
      expect(_tokens(_Braces(js), 'a{ /* } */ }b'), [
        (TokenKind.plain, 'a'),
        (TokenKind.punctuation, '{'),
        (TokenKind.plain, ' '),
        (TokenKind.comment, '/* } */'),
        (TokenKind.plain, ' '),
        (TokenKind.punctuation, '}'),
        (TokenKind.plain, 'b'),
      ]);
    });

    test('counts the brackets of the code', () {
      expect(_tokens(_Braces(js), 'a{ c ? {x: 1} : d }b\n}', 1), [
        (TokenKind.plain, '}'),
      ]);
      final tokens = _tokens(_Braces(js), 'a{ c ? {x: 1} : d }b');
      expect(tokens.last, (TokenKind.plain, 'b'));
      expect(tokens[tokens.length - 2], (TokenKind.punctuation, '}'));
      expect(tokens.map((t) => t.$2).join(), 'a{ c ? {x: 1} : d }b');
      // the guest's own `}` is not the host's: `d` is still code
      expect(tokens, contains((TokenKind.plain, ' d ')));
    });

    test('goes on across lines in the state of the guest', () {
      const source = 'a{ `x\n y` + {z: 1} }b';
      expect(_tokens(_Braces(js), source, 1), [
        (TokenKind.string, ' y`'),
        (TokenKind.plain, ' '),
        (TokenKind.operator, '+'),
        (TokenKind.plain, ' '),
        (TokenKind.punctuation, '{'),
        (TokenKind.plain, 'z'),
        (TokenKind.punctuation, ':'),
        (TokenKind.plain, ' '),
        (TokenKind.number, '1'),
        (TokenKind.punctuation, '}'),
        (TokenKind.plain, ' '),
        (TokenKind.punctuation, '}'),
        (TokenKind.plain, 'b'),
      ]);
    });
  });

  group('a raw exit', () {
    test('ends the guest inside its string', () {
      expect(_tokens(_Tags(js), '<x>"a</x>b"'), [
        (TokenKind.tag, '<x>'),
        (TokenKind.string, '"a'),
        (TokenKind.tag, '</x>'),
        (TokenKind.plain, 'b"'),
      ]);
    });

    test('ends a guest that goes on over lines, in its state', () {
      const source = '<x>`a\nb</x>c\nd`';
      expect(_tokens(_Tags(js), source, 1), [
        (TokenKind.string, 'b'),
        (TokenKind.tag, '</x>'),
        (TokenKind.plain, 'c'),
      ]);
      // the template was left: the next line is the host's text
      expect(_tokens(_Tags(js), source, 2), [(TokenKind.plain, 'd`')]);
    });

    test('does not end at a delimiter another line has', () {
      expect(_tokens(_Tags(js), '<x>`a\nb\n</x>', 1), [
        (TokenKind.string, 'b'),
      ]);
    });
  });
}
