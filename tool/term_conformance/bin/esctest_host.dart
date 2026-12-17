// A terminal for esctest2: runs a command in a pseudo-terminal with twk_term's
// emulator as the terminal, answering what the emulator answers and DECRQCRA
// itself, and resizing on XTWINOPS 8:
//
//     dart run tool/term_conformance/bin/esctest_host.dart [--width=80]
//         [--height=25] [--raw=FILE] -- python3 esctest.py ...
//
// The command's exit code is the host's. The emulator's final screen goes to
// stdout when the command ends (--dump).
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:twk_term/twk_term.dart';
import 'package:twk_term_conformance/src/decrqcra.dart';

Future<void> main(List<String> args) async {
  var width = 80;
  var height = 25;
  String? raw;
  var dump = false;
  final cmd = <String>[];
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (a == '--') {
      cmd.addAll(args.skip(i + 1));
      break;
    } else if (a.startsWith('--width=')) {
      width = int.parse(a.substring(8));
    } else if (a.startsWith('--height=')) {
      height = int.parse(a.substring(9));
    } else if (a.startsWith('--raw=')) {
      raw = a.substring(6);
    } else if (a == '--dump') {
      dump = true;
    } else {
      stderr.writeln('unknown argument $a');
      exit(64);
    }
  }
  if (cmd.isEmpty) {
    stderr.writeln('usage: esctest_host [--width=N] [--height=N] -- command');
    exit(64);
  }
  final pty = Pty.start(
    cmd.first,
    cmd.skip(1).toList(),
    width: width,
    height: height,
  );
  final rawSink = raw == null ? null : File(raw).openWrite();
  late final TerminalEmulator term;
  term = TerminalEmulator(
    width: width,
    height: height,
    onOutput: pty.write,
    onEvent: (e) {
      if (e is ResizeRequested) {
        term.resize(e.width, e.height);
        pty.resize(e.width, e.height);
      }
    },
  );
  final scanner = DecrqcraScanner();
  final done = Completer<void>();
  pty.output.listen(
    (bytes) {
      rawSink?.add(bytes);
      var from = 0;
      for (final (end, req) in scanner.scan(bytes)) {
        term.feed(bytes.sublist(from, end));
        from = end;
        pty.write(Uint8List.fromList(bytesOf(req.reply(term))));
      }
      if (from < bytes.length) {
        term.feed(bytes.sublist(from));
      }
    },
    onDone: done.complete,
  );
  final code = await pty.exitCode;
  await done.future.timeout(const Duration(seconds: 2), onTimeout: () {});
  await rawSink?.close();
  if (dump) {
    stdout.writeln(term.text);
  }
  pty.close();
  exit(code ?? 1);
}
