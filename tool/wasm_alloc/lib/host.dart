/// The gate's host side: node found, the probe compiled with dart2wasm, run
/// under node with V8's GC log, its output read.
library;

import 'dart:convert';
import 'dart:io';

import 'budgets.dart';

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

/// Whether [log] (what `node --trace-gc-nvp` printed for a forced collection)
/// is in the format [readGcLog] reads: one JSON object a line, `GC: {...}`.
/// Older V8s (node 22's) print `key=value` pairs, which it does not read.
bool readsGcFormat(String log) => log.contains('GC: {');

/// Why the budgets do not hold for the Dart SDK of [version] (as
/// `Platform.version` reads, `3.13.7 (stable) (...)`), or null where they
/// do: an SDK older than [budgetSdk], or a version it cannot read.
String? sdkTooOld(String version) {
  final m = RegExp(r'^(\d+)\.(\d+)\.').firstMatch(version);
  if (m == null) {
    return 'the Dart SDK version "$version" is not read';
  }
  final (major, minor) = (int.parse(m[1]!), int.parse(m[2]!));
  final (bMajor, bMinor) = budgetSdk;
  if (major < bMajor || (major == bMajor && minor < bMinor)) {
    return 'Dart ${m[1]}.${m[2]}: the budgets are those of the dart2wasm of '
        'Dart $bMajor.$bMinor and newer (lib/budgets.dart, budgetSdk)';
  }
  return null;
}

/// Why the gate cannot run here, or null where it can: a Dart SDK the
/// budgets hold for ([sdkTooOld]) and a node on the PATH
/// whose `--trace-gc-nvp` prints the JSON line [readGcLog] reads (found by
/// asking it, not by its version: node 26 does, node 22 does not).
Future<String?> unavailable() async {
  final old = sdkTooOld(Platform.version);
  if (old != null) {
    return old;
  }
  final ProcessResult r;
  try {
    r = await Process.run('node', [
      '--expose-gc',
      '--trace-gc-nvp',
      '-e',
      'gc()',
    ]);
  } on ProcessException {
    return 'node is not on the PATH';
  }
  if (r.exitCode != 0) {
    return 'node --expose-gc --trace-gc-nvp exits ${r.exitCode}';
  }
  if (!readsGcFormat('${r.stdout}\n${r.stderr}')) {
    final v = await Process.run('node', ['--version']);
    return 'node ${'${v.stdout}'.trim()} logs collections in a format the '
        'gate does not read (one JSON object a line, as node 26 does)';
  }
  return null;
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
