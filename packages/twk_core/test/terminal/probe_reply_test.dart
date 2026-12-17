// A probe reply or a size answer whose digits are no int (20 or more) is
// ignored: parsing it threw out of the input callback, with the terminal
// raw. A size over a socket is above zero, since cells are divided by it.
import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_test/twk_test.dart' show FakeClock;

import 'fake_link.dart';
import 'on_clock.dart';

const _huge = '99999999999999999999999';
const _da1 = '\x1b[?62;22c';

late FakeClock clock;

Future<Terminal> open(FakeLink link, String answers) {
  link.type('$answers$_da1');
  return clock.open(
    link,
    const TerminalOptions(probeTimeout: Duration(seconds: 5)),
  );
}

void main() {
  setUp(() => clock = FakeClock());

  for (final (name, reply) in [
    (
      'the cell size',
      '\x1b[6;$_huge;$_huge'
          't',
    ),
    (
      'the text area',
      '\x1b[4;$_huge;$_huge'
          't',
    ),
    ('the bidi mode', '\x1b[8;$_huge\$y'),
  ]) {
    test('a probe reply of $name with no int is ignored', () async {
      final term = await open(FakeLink(), '\x1b[?1016;1\$y$reply');
      expect(term.info.caps.cellPixelWidth, equals(0));
      await clock.runUntil(term.close);
    });
  }

  test(
    'an answer to a re-ask of the cell size with no int is ignored',
    () async {
      final link = FakeLink();
      final term = await open(link, '\x1b[?1016;1\$y\x1b[6;20;10t');
      final events = <InputEvent>[];
      term.events.listen(events.add);
      link.resize(30, 6);
      await clock.flushMicrotasks();
      link.type(
        '\x1b[6;$_huge;$_huge'
        't\x1b[4;$_huge;$_huge'
        't',
      );
      await clock.flushMicrotasks();
      // taken, not delivered as input; the cell's size stands
      expect(events, [const ResizeEvent(30, 6)]);
      link.type('\x1b[<0;11;21M');
      await clock.flushMicrotasks();
      expect(
        events.last,
        const MouseEvent(MouseKind.down, 1, 1, offsetX: 0, offsetY: 0),
      );
      await clock.runUntil(term.close);
    },
  );

  for (final (name, reply) in [
    ('above 65535', '\x1b[6;70000;65536t'),
    ('of 0', '\x1b[6;0;0t'),
    ('with one side above 65535', '\x1b[6;20;65536t'),
  ]) {
    test('a probe reply of a cell size $name is no size', () async {
      final term = await open(FakeLink(), '\x1b[?1016;1\$y$reply');
      expect(term.cellPixels, isNull);
      expect(term.info.caps.cellPixelWidth, 0);
      await clock.runUntil(term.close);
    });
  }

  test('a text area over 65535 pixels per cell is no size', () async {
    final link = FakeLink(); // columns and lines of the link divide it
    final term = await open(link, '\x1b[?1016;1\$y\x1b[4;9999999;9999999t');
    expect(term.cellPixels, isNull);
    await clock.runUntil(term.close);
  });

  test('a text area wider than 65535 pixels gives the cell in it', () async {
    final link = FakeLink(); // 20 columns, 4 lines
    final term = await open(link, '\x1b[?1016;1\$y\x1b[4;80;80000t');
    expect(term.cellPixels, (4000, 20));
    await clock.runUntil(term.close);
  });

  test('a re-ask answered with a text area wider than 65535 pixels gives the '
      'cell in it', () async {
    final link = FakeLink();
    final term = await open(link, '\x1b[?1016;1\$y\x1b[6;20;10t');
    link.resize(40, 4);
    await clock.flushMicrotasks();
    // no cell size in the answer: the cell is the text area's over the cells
    link.type('\x1b[6;0;0t\x1b[4;80;80000t');
    await clock.flushMicrotasks();
    expect(term.cellPixels, (2000, 20));
    await clock.runUntil(term.close);
  });

  test(
    'a re-ask answered with a size above 65535 keeps the cell size',
    () async {
      final link = FakeLink();
      final term = await open(link, '\x1b[?1016;1\$y\x1b[6;20;10t');
      link.resize(30, 6);
      await clock.flushMicrotasks();
      // the text area's cell (area over 30 by 6) above 65535 too
      link.type('\x1b[6;70000;70000t\x1b[4;9999999;9999999t');
      await clock.flushMicrotasks();
      expect(term.cellPixels, (10, 20));
      await clock.runUntil(term.close);
    },
  );
}
