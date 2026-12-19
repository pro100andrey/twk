import 'dart:io';

import 'package:test/test.dart';
import 'package:twk_term/pty.dart';
import 'package:twk_term/twk_term.dart' as full;

void main() {
  test('the pty library exports Pty, PtyOutput and RawTty', () {
    expect(identical(Pty, full.Pty), isTrue);
    expect(identical(RawTty, full.RawTty), isTrue);
    expect(PtyOutput.values, isNotEmpty);
    expect(identical(PtyOutput, full.PtyOutput), isTrue);
  });

  test('its source reaches no package:twk, view or emulator', () {
    final seen = <String>{};
    final pending = <File>[File('lib/pty.dart')];
    final directive = RegExp(
      r'''^(?:import|export)\s+'([^']+)''',
      multiLine: true,
    );
    while (pending.isNotEmpty) {
      final file = pending.removeLast();
      if (!seen.add(file.path)) {
        continue;
      }
      for (final m in directive.allMatches(file.readAsStringSync())) {
        final uri = m.group(1)!;
        expect(uri, isNot(startsWith('package:twk/')));
        expect(uri, isNot(contains('/view/')));
        expect(uri, isNot(contains('/emulator/')));
        if (!uri.contains(':')) {
          pending.add(File(file.parent.uri.resolve(uri).toFilePath()));
        }
      }
    }
    expect(seen.length, greaterThan(3));
  });
}
