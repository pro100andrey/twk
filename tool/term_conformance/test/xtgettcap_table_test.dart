import 'dart:io';

import 'package:test/test.dart';
import 'package:twk_term_conformance/src/ref/ref_paths.dart';
import 'package:twk_term_conformance/src/terminfo_report.dart';
import 'package:twk_term_conformance/src/terminfo_table.dart';
import 'package:twk_term_conformance/src/xtgettcap_table.dart';

const _path = 'packages/twk_term/lib/src/emulator/tcap_table.dart';

void main() {
  final source = tcapTableSource(runTerminfoChecks(), runExtraChecks());

  test('the checked-in table is what the checks of the capabilities say', () {
    // dart run tool/term_conformance/bin/gen_xtgettcap.dart writes it
    final file = File('${repoRoot()}$_path');
    expect(file.existsSync(), isTrue, reason: _path);
    final text = file.readAsStringSync();
    // dart format wraps lines; compare the entries
    final entries = RegExp(r"^  '.*',$", multiLine: true);
    expect(
      entries.allMatches(text).map((m) => m.group(0)).toList(),
      entries.allMatches(source).map((m) => m.group(0)).toList(),
      reason: 'run dart run tool/term_conformance/bin/gen_xtgettcap.dart',
    );
  });

  test('answers only what passes: no failing or inapplicable capability', () {
    final rows = runTerminfoChecks();
    final failing = {
      for (final r in rows)
        if (r.verdict != Verdict.pass) r.cap.name,
    };
    for (final name in failing) {
      expect(source, isNot(contains("'$name=")), reason: name);
      expect(source, isNot(contains("'$name',")), reason: name);
    }
    expect(failing, containsAll(['rv', 'xr', 'mgc', 'pairs']));
  });

  test('has TN and RGB, and the keys, numbers and flags of the table', () {
    expect(source, contains("'TN=xterm-256color'"));
    expect(source, contains("'RGB=8/8/8'"));
    expect(source, contains("'colors=256'"));
    expect(source, contains("'bce',"));
    expect(source, contains(r"'kcuu1=\x1bOA'"));
    // the application keypad's keys, which sendKey sends since KeyEvent.keypad
    expect(source, contains(r"'ka1=\x1bOw'"));
    expect(source, contains(r"'kent=\x1bOM'"));
    expect(terminfoTable.length, greaterThan(280));
  });

  test('every termcap alias names a capability that is answered', () {
    for (final e in termcapAliases.entries) {
      if (e.key != e.value) {
        expect(
          source,
          anyOf(contains("'${e.value}="), contains("'${e.value}',")),
          reason: '${e.key} -> ${e.value}',
        );
      }
    }
  });
}
