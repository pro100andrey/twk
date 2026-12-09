// Terminal.close: a second call waits for the first, which a signal
// handler that closes and then exits needs; a paused listener of the
// events (the app pauses until its first frame) does not hold it.
import 'dart:async';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_test/twk_test.dart' show FakeClock;

import 'fake_link.dart';
import 'on_clock.dart';

const _da1 = '\x1b[?62;22c';

late FakeClock clock;

Future<Terminal> open(FakeLink link) {
  link.type(_da1);
  return clock.open(
    link,
    const TerminalOptions(probeTimeout: Duration(seconds: 5)),
  );
}

void main() {
  setUp(() => clock = FakeClock());

  test('a second close waits for the first to finish', () async {
    final gate = Completer<void>();
    final link = FakeLink()..closing = gate.future;
    final term = await open(link);
    var first = false;
    var second = false;
    final a = clock.run(term.close)..then((_) => first = true).ignore();
    final b = clock.run(term.close)..then((_) => second = true).ignore();
    await clock.flushMicrotasks();
    expect(link.raw, isFalse, reason: 'the tty is restored by now');
    expect((first, second), (false, false), reason: 'the link still closes');
    gate.complete();
    await clock.elapseUntil(Future.wait([a, b]));
    expect((first, second), (true, true));
  });

  test(
    'the first close has the error of closing, a later one does not',
    () async {
      final gate = Completer<void>();
      final link = FakeLink()..closing = gate.future;
      final term = await open(link);
      final first = clock.run(term.close);
      final later = clock.run(term.close);
      final failed = expectLater(first, throwsStateError);
      await clock.flushMicrotasks();
      gate.completeError(StateError('gone'));
      await clock.elapseUntil(failed);
      await clock.elapseUntil(later);
    },
  );

  test('close completes while the events listener is paused', () async {
    final link = FakeLink();
    final term = await open(link);
    term.events.listen((_) {}).pause();
    await clock.runUntil(term.close);
    expect(link.closed, isTrue);
  });

  test('close completes with a listener that was cancelled', () async {
    final link = FakeLink();
    final term = await open(link);
    await term.events.listen((_) {}).cancel();
    await clock.runUntil(term.close);
    expect(link.closed, isTrue);
  });
}
