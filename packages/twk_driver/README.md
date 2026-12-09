# twk_driver

Drives a [twk](https://pub.dev/packages/twk) app as a real process in a
real pseudo-terminal, from outside: the keys are real bytes, the screen is
read through a terminal emulator, and the widget tree through the app's VM
service.

Every action returns once the app has drawn the frame that took the input
in: the app says so itself (`twk.frame` and `twk.input` events), so the
driver never waits for "idle" and never polls.

## Getting started

```sh
dart pub add dev:twk_driver
```

To write the tests of an app with `package:test`, `twk_test` has
`driverTest` over this package (`package:twk_test/driver.dart`). Linux and
macOS only.

```dart
import 'package:twk/twk.dart' show ElementFinder;
import 'package:twk_driver/twk_driver.dart';

Future<void> main() async {
  final app = await Session.start(const ProcessSpec('bin/main.dart'));
  await app.press('up');
  await app.tap(const ElementFinder.text('Save'));
  print(app.screenText);
  final report = await app.close();
  print(report.exitCode);
}
```

`example/` has a counter app and the script that drives it
(`dart run example/main.dart`).

A session is made of ports a caller may give (`Session.compose`,
`Session.attach`); without an app service it drives any program in a
terminal (a shell, with `PtyCommandPort`): input is written, waits are on
the screen the output leaves, and `find`/`tap` fail with "not a twk app".
`DESIGN.md` has the composition.

`twk_test` and `twk mcp` are front ends of this package. `DESIGN.md` is the
design.
