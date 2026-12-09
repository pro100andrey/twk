// Drives example/counter.dart as a user would, from outside: it runs as a
// process in a pseudo-terminal, and each action returns once the app has
// drawn the frame that took it in.
//
//   dart run example/main.dart
import 'dart:io';

import 'package:twk/twk.dart' show ElementFinder;
import 'package:twk_driver/twk_driver.dart';

Future<void> main() async {
  final app = await Session.start(
    const ProcessSpec('example/counter.dart', width: 40, height: 6),
  );
  try {
    await app.press('up');
    await app.press('up');
    await app.tap(const ElementFinder.text('Save'));
    stdout.writeln(app.screenText);
    await app.press('q');
  } finally {
    final report = await app.close();
    stdout.writeln('the app ended with exit code ${report.exitCode}');
  }
}
