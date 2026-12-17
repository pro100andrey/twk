// MouseTrackingBackend.cellPixelsChanges: the new cell size each time
// cellPixels changes, from each writer of it, and nothing on a repeat.
import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_test/twk_test.dart' show FakeClock;

import 'fake_link.dart';
import 'on_clock.dart';

const _on = '\x1b[?1016;1\$y';
const _cellSize = '\x1b[6;20;10t';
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

  group('Terminal', () {
    test('a re-ask answered with another size emits it once, a repeat '
        'nothing', () async {
      final link = FakeLink();
      final term = await open(link, '$_on$_cellSize');
      final told = <(int, int)?>[];
      term.cellPixelsChanges.listen(told.add);
      link.resize(30, 6);
      await clock.flushMicrotasks();
      expect(told, isEmpty);
      link.type('\x1b[6;40;20t\x1b[4;120;300t');
      await clock.flushMicrotasks();
      expect(told, [(20, 40)]);
      link.resize(31, 6);
      await clock.flushMicrotasks();
      link.type('\x1b[6;40;20t\x1b[4;120;300t');
      await clock.flushMicrotasks();
      expect(told, [(20, 40)]);
      await clock.runUntil(term.close);
    });

    test('the text area stands in where CSI 16 t is not answered', () async {
      final link = FakeLink();
      final term = await open(link, '$_on$_cellSize');
      final told = <(int, int)?>[];
      term.cellPixelsChanges.listen(told.add);
      link.resize(30, 6);
      await clock.flushMicrotasks();
      link.type('\x1b[4;240;600t');
      await clock.flushMicrotasks();
      expect(told, [(20, 40)]);
      await clock.runUntil(term.close);
    });

    test(
      "the tty's size read again at a resize emits on a change only",
      () async {
        final link = FakeLink()..cellPixelSize = (width: 10, height: 20);
        final term = await open(link, _on);
        final told = <(int, int)?>[];
        term.cellPixelsChanges.listen(told.add);
        link.resize(30, 6);
        await clock.flushMicrotasks();
        expect(told, isEmpty);
        link
          ..cellPixelSize = (width: 20, height: 40)
          ..resize(31, 6);
        await clock.flushMicrotasks();
        expect(told, [(20, 40)]);
        link.resize(32, 6);
        await clock.flushMicrotasks();
        expect(told, [(20, 40)]);
        await clock.runUntil(term.close);
      },
    );

    test(
      'an in-band resize report emits the size of its pixels once',
      () async {
        final link = FakeLink();
        final term = await open(link, '$_on$_cellSize');
        final told = <(int, int)?>[];
        term.cellPixelsChanges.listen(told.add);
        // 960 x 960 pixels over 80 x 24 cells
        link.type('\x1b[48;24;80;960;960t');
        await clock.flushMicrotasks();
        expect(told, [(12, 40)]);
        link.type('\x1b[48;24;80;960;960t');
        await clock.flushMicrotasks();
        expect(told, [(12, 40)]);
        await clock.runUntil(term.close);
      },
    );

    test('the stream ends with the terminal', () async {
      final link = FakeLink();
      final term = await open(link, '$_on$_cellSize');
      var done = false;
      term.cellPixelsChanges.listen((_) {}, onDone: () => done = true);
      await clock.runUntil(term.close);
      await clock.flushMicrotasks();
      expect(done, isTrue);
    });
  });

  group('HeadlessTerminal', () {
    test('pixelMouse and an in-band report emit on a change only', () async {
      final term = HeadlessTerminal(
        caps: const TerminalCaps(cellPixelWidth: 10, cellPixelHeight: 20),
      );
      final told = <(int, int)?>[];
      final sub = term.cellPixelsChanges.listen(told.add);
      term.pixelMouse = true;
      await pumpEventQueue();
      expect(told, [(10, 20)]);
      term.pixelMouse = true;
      await pumpEventQueue();
      expect(told, [(10, 20)]);
      told.clear();
      term.input('\x1b[48;24;80;960;960t'.codeUnits);
      await pumpEventQueue();
      expect(told, [(12, 40)]);
      term.input('\x1b[48;24;80;960;960t'.codeUnits);
      await pumpEventQueue();
      expect(told, [(12, 40)]);
      await sub.cancel();
      await term.close();
    });

    test('the stream ends with the terminal', () async {
      final term = HeadlessTerminal();
      var done = false;
      term.cellPixelsChanges.listen((_) {}, onDone: () => done = true);
      await term.close();
      await pumpEventQueue();
      expect(done, isTrue);
    });
  });
}
