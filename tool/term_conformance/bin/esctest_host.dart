// A terminal for esctest2: runs a command in a pseudo-terminal with twk_term's
// emulator as the terminal, answering what the emulator answers and DECRQCRA
// itself, and resizing on XTWINOPS 8:
//
//     dart run tool/term_conformance/bin/esctest_host.dart [--width=80]
//         [--height=25] [--raw=FILE] -- python3 esctest.py ...
//
// The command's exit code is the host's. The emulator's final screen goes to
// stdout when the command ends (--dump).
import 'dart:io';
import 'dart:typed_data';

import 'package:twk_term_conformance/src/cli.dart';
import 'package:twk_term_conformance/src/decrqcra.dart';
import 'package:twk_term_conformance/src/pty_host.dart';

Future<void> main(List<String> args) async {
  final opts = CliArgs.parse(
    args,
    flags: {'dump'},
    values: {'width', 'height', 'raw'},
    allowRest: true,
  );
  final width = int.parse(opts.value('width') ?? '80');
  final height = int.parse(opts.value('height') ?? '25');
  final raw = opts.value('raw');
  final dump = opts.flag('dump');
  final cmd = opts.rest;
  if (cmd.isEmpty) {
    stderr.writeln('usage: esctest_host [--width=N] [--height=N] -- command');
    exit(64);
  }
  final rawSink = raw == null ? null : File(raw).openWrite();
  final scanner = DecrqcraScanner();
  final host = PtyHost.start(
    cmd.first,
    cmd.skip(1).toList(),
    width: width,
    height: height,
    followResize: true,
    onBytes: (host, bytes) {
      rawSink?.add(bytes);
      var from = 0;
      for (final (end, req) in scanner.scan(bytes)) {
        host.term.feed(bytes.sublist(from, end));
        from = end;
        host.pty.write(Uint8List.fromList(bytesOf(req.reply(host.term))));
      }
      if (from < bytes.length) {
        host.term.feed(bytes.sublist(from));
      }
    },
  );
  final code = await host.waitExit();
  await host.close();
  await rawSink?.close();
  if (dump) {
    stdout.writeln(host.term.text);
  }
  exit(code ?? 1);
}
