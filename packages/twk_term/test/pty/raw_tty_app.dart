import 'dart:convert';
import 'dart:io';

import 'package:twk_term/src/pty/raw_tty.dart';

void main() {
  final tty = RawTty.enter();
  if (tty == null) {
    stdout.writeln(jsonEncode({'entered': false}));
    return;
  }
  final active = tty.isRaw;
  tty.restore();
  final afterRestore = tty.isRaw;
  stdout.writeln(
    jsonEncode({
      'entered': true,
      'active': active,
      'afterRestore': afterRestore,
    }),
  );
}
