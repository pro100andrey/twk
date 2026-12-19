import 'dart:io';

import 'package:test/test.dart';
import 'package:twk_term/emulator.dart';
import 'package:twk_term/twk_term.dart' as full;

void main() {
  test('the emulator library exports the emulator and no pty or view', () {
    final emulator = TerminalEmulator(width: 10, height: 3)
      ..feed('hi'.codeUnits);
    expect(emulator.line(0).words.length, greaterThanOrEqualTo(2));
    expect(keySequence, isNotNull);
    // The same declarations as the full library's, not copies.
    expect(identical(TerminalEmulator, full.TerminalEmulator), isTrue);
  });

  test('its source reaches no dart:io, dart:ffi, pty, view or twk', () {
    final seen = <String>{};
    final pending = <File>[File('lib/emulator.dart')];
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
        expect(uri, isNot(startsWith('dart:io')));
        expect(uri, isNot(startsWith('dart:ffi')));
        expect(uri, isNot(startsWith('package:twk/')));
        expect(uri, isNot(contains('/pty/')));
        expect(uri, isNot(contains('/view/')));
        if (!uri.contains(':')) {
          pending.add(File(file.parent.uri.resolve(uri).toFilePath()));
        }
      }
    }
    expect(seen.length, greaterThan(5));
  });
}
