/// The gate's host side: node found, the probe compiled with dart2wasm, run
/// under node with V8's GC log, its output read.
library;

import 'dart:convert';
import 'dart:io';

import 'gc_log.dart';
import 'loads.dart' show isImageLoad;

/// node's major version in the text of `node --version` (`v26.15.0`), null
/// where it is not one.
int? nodeMajor(String version) {
  final m = RegExp(r'^v(\d+)\.').firstMatch(version.trim());
  return m == null ? null : int.parse(m.group(1)!);
}

/// The repository's root, the nearest directory from [from] (the current one)
/// up that holds xtask.yaml.
String findRoot([String? from]) {
  var dir = Directory(from ?? Directory.current.path).absolute;
  while (!File('${dir.path}/xtask.yaml').existsSync()) {
    if (dir.parent.path == dir.path) {
      throw StateError('no xtask.yaml above ${from ?? Directory.current.path}');
    }
    dir = dir.parent;
  }
  return dir.path;
}

/// The oldest node whose GC log this reads (one JSON object a line).
const minNode = 22;

/// Why the gate cannot run here, or null where it can: node of [minNode] or
/// newer on the PATH.
Future<String?> unavailable() async {
  final ProcessResult r;
  try {
    r = await Process.run('node', ['--version']);
  } on ProcessException {
    return 'node is not on the PATH';
  }
  final major = nodeMajor('${r.stdout}');
  if (r.exitCode != 0 || major == null) {
    return 'node --version says nothing it can read';
  }
  return major < minNode ? 'node $major is older than $minNode' : null;
}

/// The programs the gate compiles: `probe` (bin/probe.dart) and `images`
/// (bin/images_probe.dart, the loads that make the emulator's events).
const probes = ['probe', 'images'];

/// The program that runs the load [name].
String probeOf(String name) => isImageLoad(name) ? 'images' : 'probe';

/// Compiles bin/[probe].dart (`bin/images_probe.dart` for `images`) to
/// [out]/[probe].wasm and [probe].mjs, in the package at [root] (the
/// repository's root, whose package config the program resolves by).
/// Returns the compiler's output where it failed, else null.
Future<String?> compileProbe(
  String root,
  String out, {
  String probe = 'probe',
}) async {
  Directory(out).createSync(recursive: true);
  final file = probe == 'probe' ? 'probe' : '${probe}_probe';
  final r = await Process.run('dart', [
    'compile',
    'wasm',
    '-O2',
    '-o',
    '$out/$probe.wasm',
    'tool/wasm_alloc/bin/$file.dart',
  ], workingDirectory: root);
  if (r.exitCode == 0) {
    return null;
  }
  return '${r.stdout}${r.stderr}';
}

/// Runs the program [probe]'s [mode] ('loads' or 'kinds') over [names] under
/// node and reads its log. [root] is the repository's root.
Future<GcLog> runProbe(
  String root,
  String out,
  String mode,
  List<String> names, {
  String probe = 'probe',
}) async {
  final r = await Process.run(
    'node',
    [
      '--expose-gc',
      '--trace-gc-nvp',
      'tool/wasm_alloc/js/run.mjs',
      out,
      mode,
      ...names,
    ],
    workingDirectory: root,
    environment: {'WA_PROBE': probe},
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  final lines = const LineSplitter().convert('${r.stdout}\n${r.stderr}');
  final log = readGcLog(lines);
  if (r.exitCode != 0) {
    return GcLog(log.measures, [
      ...log.problems,
      'node exited ${r.exitCode}',
    ]);
  }
  return log;
}
