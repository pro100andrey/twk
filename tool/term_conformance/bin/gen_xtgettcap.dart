// Writes packages/twk_term/lib/src/emulator/tcap_table.dart, the capabilities
// XTGETTCAP answers, from the results of the terminfo checks:
//
//     dart run tool/term_conformance/bin/gen_xtgettcap.dart
//
// A capability whose check passes is answered; one that fails, one not
// applicable to an emulator and one the table has not are told as unknown.
// test/xtgettcap_table_test.dart fails where the checked-in file is not what
// this writes.
import 'dart:io';

import 'package:twk_term_conformance/src/terminfo_report.dart';
import 'package:twk_term_conformance/src/xtgettcap_table.dart';

const _path = 'packages/twk_term/lib/src/emulator/tcap_table.dart';

Future<void> main() async {
  final text = tcapTableSource(runTerminfoChecks(), runExtraChecks());
  File(_path).writeAsStringSync(text);
  await Process.run('dart', ['format', _path]);
  stdout.writeln('wrote $_path');
}
