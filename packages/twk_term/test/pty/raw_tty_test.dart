@Tags(['process'])
@TestOn('linux || mac-os')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';
import 'package:twk_term/twk_term.dart';
import 'package:twk_test/twk_test.dart'
    show compiledProgram, waitFor, waitUntil;

void main() {
  test('enter returns null when stdin is not a terminal', () {
    if (!stdin.hasTerminal) {
      expect(RawTty.enter(), isNull);
    }
  });

  test(
    'isRaw is true while raw and false after restore inside a pty',
    () async {
      final app = await compiledProgram(
        'test/pty/raw_tty_app.dart',
        packages: (await Isolate.packageConfig)!.toFilePath(),
        cache: '.dart_tool/twk_test/programs',
      );
      final pty = Pty.start(Platform.resolvedExecutable, [app]);
      final out = StringBuffer();
      final sub = pty.output.listen(
        (bytes) => out.write(utf8.decode(bytes, allowMalformed: true)),
      );
      addTearDown(() async {
        await sub.cancel();
        pty
          ..kill()
          ..close();
      });
      await waitUntil(() => out.toString().contains('}'), 'raw_tty_app output');
      final code = await waitFor(pty.exitCode, 'raw_tty_app exits');
      expect(code, 0);
      final data = jsonDecode(
        out.toString().trim().split('\n').last,
      ) as Map<String, Object?>;
      expect(data, {'entered': true, 'active': true, 'afterRestore': false});
    },
  );
}
