import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart' show TextMode;
import 'package:twk_term/emulator.dart';
import 'package:twk_web/src/terminal/input/find.dart';
import 'package:twk_web/src/terminal/input/selection.dart';

TerminalEmulator emulator({int width = 20, int height = 4, int limit = 100}) =>
    TerminalEmulator(
      width: width,
      height: height,
      scrollbackLimit: limit,
      textMode: TextMode.graphemes,
    );

void main() {
  test('matches in the scrollback and on the screen, in reading order', () {
    final em = emulator(height: 2)
      ..feedText('foo one\r\nbar\r\nfoo two\r\nfoo three');
    final found = findInScrollback(em, 'foo');
    expect(found, hasLength(3));
    expect(found.first.startRow, em.firstAbsoluteRow);
    expect(found.last.startRow, em.screenAbsoluteRow + 1);
    expect(found.map((m) => m.endCol), everyElement(3));
  });

  test('case, whole word and regex', () {
    final em = emulator()..feedText('Foo foo food\r\nfoo_bar foo.');
    expect(findInScrollback(em, 'foo'), hasLength(5));
    expect(
      findInScrollback(
        em,
        'foo',
        options: const FindOptions(caseSensitive: true),
      ),
      hasLength(4),
    );
    expect(
      findInScrollback(em, 'foo', options: const FindOptions(wholeWord: true)),
      hasLength(3),
      reason: 'Foo, foo, and the one before the dot',
    );
    expect(
      findInScrollback(em, r'fo+d?\b', options: const FindOptions(regex: true)),
      hasLength(4),
    );
    expect(
      findInScrollback(em, '(', options: const FindOptions(regex: true)),
      isEmpty,
      reason: 'a bad expression matches nothing',
    );
  });

  test('a match on wide glyphs counts their two cells', () {
    final em = emulator()..feedText('a日本b');
    final m = findInScrollback(em, '本').single;
    expect((m.startCol, m.endCol), (3, 5));
    final both = findInScrollback(em, '日本').single;
    expect((both.startCol, both.endCol), (1, 5));
  });

  test('a match runs across a soft wrap, and not across a hard break', () {
    final em = emulator(width: 6)..feedText('abcdefghij\r\nklm');
    final m = findInScrollback(em, 'efgh').single;
    expect(
      (m.startRow, m.startCol, m.endRow, m.endCol),
      (
        em.screenAbsoluteRow,
        4,
        em.screenAbsoluteRow + 1,
        2,
      ),
    );
    expect(findInScrollback(em, 'jk'), isEmpty);
    expect(m.spans(em.screenAbsoluteRow, 4, 6), [
      (y: 0, x0: 4, x1: 6),
      (y: 1, x0: 0, x1: 2),
    ]);
  });

  test('a combining mark is part of its cell', () {
    final em = emulator()..feedText('café x');
    final m = findInScrollback(em, 'é').single;
    expect((m.startCol, m.endCol), (3, 4));
  });

  test('the screen alone on the alternate screen', () {
    final em = emulator(height: 2)
      ..feedText('old\r\nold\r\nold\r\n')
      ..feedText('\x1b[?1049hold');
    expect(findInScrollback(em, 'old'), hasLength(1));
  });

  test('the limit stops the search', () {
    final em = emulator()..feedText('aaaaaaaaaa');
    expect(findInScrollback(em, 'a', limit: 3), hasLength(3));
  });

  group('FindSession', () {
    test('starts at the newest, moves round both ways', () {
      final em = emulator()..feedText('x1\r\nx2\r\nx3');
      final s = FindSession(em);
      expect(s.search('x')!.startRow, em.screenAbsoluteRow + 2);
      expect(s.currentIndex, 2);
      expect(s.next()!.startRow, em.screenAbsoluteRow);
      expect(s.previous()!.startRow, em.screenAbsoluteRow + 2);
      s.clear();
      expect(s.active, isFalse);
      expect(s.next(), isNull);
    });

    test('refresh keeps the match through output that scrolls', () {
      final em = emulator(height: 3)..feedText('x1\r\nx2\r\nx3');
      final s = FindSession(em)
        ..search('x')
        ..previous();
      final was = s.current!;
      em.feedText('\r\nnew\r\nrow');
      s.refresh();
      expect(s.current, was);
      expect(s.matches, hasLength(3));
    });
  });
}
