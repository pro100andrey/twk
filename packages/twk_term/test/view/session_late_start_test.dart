@Tags(['process'])
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:twk_term/twk_term.dart';
import 'package:twk_test/twk_test.dart';

void main() {
  testTwk("a program started late starts at the view's size", (t) async {
    final session = t.clock.run(
      () => TerminalSession.start('no-such-program-here', const []),
    );
    addTearDown(session.dispose);
    expect(session.pty, isNull);
    await t.pumpWidget(TerminalView(session: session), size: (30, 5));
    expect((session.emulator.width, session.emulator.height), (30, 5));
    expect(session.error, isA<ProcessException>());
    expect(session.ended, isTrue);
    expect(
      t.takeErrors().single.message,
      'the terminal could not start its program',
    );
  });
}
