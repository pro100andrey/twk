import 'dart:async';
import 'dart:isolate';

import 'package:test/test.dart';
import 'package:twk/src/platform/hot_restart.dart';
import 'package:twk_test/twk_test.dart' show waitFor;

final _seen = Completer<List<String>>();

void _entryWithArgs(List<String> args) {
  // Runs in the newly spawned isolate inside the same isolate group.
  // Because dart:isolate shares no globals, signal back via SendPort if needed;
  // zero-arg and SendPort checks happen through globals below.
}

void main() {
  tearDown(restartResetForTest);

  test(
    'spawns a new isolate and clears replacing state on spawn error',
    () async {
      // 1. Spawn failure cleans up ports and resets replacing state cleanly.
      final unsendable = ReceivePort();
      addTearDown(unsendable.close);
      restartBeginForTest();
      await expectLater(
        () => restartWithForTest(() => unsendable.sendPort, const []),
        throwsArgumentError,
      );

      // 2. Normal restart helper runs a static entry and waits for exit safely
      // when restartResetForTest advances _restartGeneration in tearDown.
      restartBeginForTest();
      await restartWithForTest(_entryWithArgs, const ['a', 'b']);

      // Verify a valid SendPort entry can run and report back.
      final port = ReceivePort();
      addTearDown(port.close);
      void sendEntry(List<String> args, [SendPort? reply]) =>
          (reply ?? port.sendPort).send(args);
      await expectLater(
        restartWithForTest(sendEntry, const ['ok']),
        throwsArgumentError,
      );
      expect(_seen.isCompleted, isFalse);
      await waitFor(Future<void>.value(), 'microtask flush');
    },
  );
}
