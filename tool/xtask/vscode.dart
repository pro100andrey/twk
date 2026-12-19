// The VS Code extension's checks (editors/vscode), in a copy of its own:
//
//   vscode install   npm ci there, once per package-lock.json
//   vscode terminal  the twk terminal widget (packages/twk_web/web/
//                    vscode_terminal.dart) and the emulator without a page
//                    the unit tests run under node (headless_terminal.dart)
//                    compiled by dart2wasm into .dart_tool/vscode-terminal/:
//                    needs no node
//   vscode compile   its sources copied there afresh, then npm run compile
//                    (tsc: a type error fails) and the widget's two files
//                    copied into out/media/terminal/, the headless
//                    emulator's into out/test/headless/
//                    (tool/copy_terminal.js)
//   vscode unit      its unit tests, mocha over what compile wrote
//   vscode webview   the compiled widget run in a headless Chrome through
//                    loadTwkModule and TwkSurface (tool/webview_check.cjs);
//                    skipped, and said so, without Chrome
//   vscode package   the .vsix (vsce), built there from what compile
//                    wrote, its file list held to what the extension
//                    needs and no more
//   vscode release   that .vsix copied to build/vscode/twk-vscode-<version>.vsix
//                    for the person to upload by hand, once package.json's
//                    version is the CHANGELOG's first section and git has
//                    nothing uncommitted under what it is built from
//
// The copy is .dart_tool/vscode/ at the root, never editors/vscode: the
// person runs the extension from editors/vscode/out, whose node_modules
// beside it an `npm ci` there deletes before it writes the new one, under a
// panel that opens meanwhile. Its depth is editors/vscode's, so what a test
// finds by __dirname (wire_golden.test.ts: the golden, six directories up
// from out/test/unit/core) is where it is in editors/vscode. Each step is
// skipped, and said so, where node or npm is not on the PATH.
import 'dart:convert';
import 'dart:io';

import 'package:xtask/xtask.dart';

import 'cpus.dart';
import 'verbs.dart';

/// The extension, relative to the root.
const vscodeSource = 'editors/vscode';

/// The gate's copy of it, relative to the root.
const vscodeGate = '.dart_tool/vscode';

/// What `vscode install` copies before `npm ci`: what it installs from.
const _manifests = ['package.json', 'package-lock.json'];

/// What `vscode compile` copies afresh each time: what tsc reads.
const _sources = ['src', 'tool', 'tsconfig.json', 'tsconfig.webview.json'];

/// The widget's entry point, relative to the root.
const terminalEntry = 'packages/twk_web/web/vscode_terminal.dart';

/// Where `vscode terminal` writes the widget's files, relative to the root:
/// where tool/copy_terminal.js reads them from, in the extension and in the
/// gate's copy alike.
const terminalOut = '.dart_tool/vscode-terminal';

/// The emulator without a page, relative to the root: what the extension's
/// unit tests run under node where the widget, which draws, cannot be.
const headlessEntry = 'packages/twk_web/web/headless_terminal.dart';

/// What `dart compile wasm` of [terminalEntry] and [headlessEntry] write that
/// the page and the unit tests load.
const terminalFiles = [
  'terminal.wasm',
  'terminal.mjs',
  'headless.wasm',
  'headless.mjs',
];

/// What `vscode package` copies besides the sources: what goes in the .vsix
/// and what vsce reads to make it.
const _packaged = [
  'package.json',
  'language-configuration.json',
  'syntaxes/tape.tmLanguage.json',
  'README.md',
  'CHANGELOG.md',
  'LICENSE',
  'icon.png',
  '.vscodeignore',
];

/// The .vsix `vscode package` writes, relative to the gate's copy.
const vsixName = 'twk-vscode.vsix';

/// Paths the .vsix must hold (vsce lowercases readme.md and changelog.md and
/// names the licence LICENSE.txt): the entry, the webview's scripts and the
/// widget's two files.
const vsixRequired = [
  'extension/out/vscode/extension.js',
  'extension/out/media/webview/main.js',
  'extension/out/media/webview/twk_surface.js',
  'extension/out/media/terminal/terminal.wasm',
  'extension/out/media/terminal/terminal.mjs',
  'extension/readme.md',
  'extension/changelog.md',
  'extension/LICENSE.txt',
  'extension/package.json',
  'extension/language-configuration.json',
  'extension/syntaxes/tape.tmLanguage.json',
];

/// What the .vsix must not hold: sources, tests, maps, the rest of
/// node_modules.
final vsixForbidden = RegExp(
  r'^extension/(src/|out/test/|tool/|DESIGN\.md|tsconfig|package-lock|'
  'node_modules/@types|node_modules/typescript|node_modules/mocha)'
  r'|\.map$',
);

/// Where `vscode release` puts the versioned .vsix, relative to the root.
const releaseOut = 'build/vscode';

/// What the .vsix is built from, relative to the root: `vscode release`
/// refuses while git has anything uncommitted under them.
const releaseSources = <String>[vscodeSource, 'packages'];

/// Why the extension at [version], with [changelog] its CHANGELOG.md, is
/// not ready for release; empty when it is. Its first `## ` section has to
/// be [version]'s: an `## Unreleased` above it, or no section of that
/// version, is a release whose notes are not written.
List<String> releaseProblems(String? version, String changelog) {
  if (version == null || !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) {
    return ['package.json has no version x.y.z (${version ?? 'none'})'];
  }
  final first = RegExp(
    r'^## (.+?)\s*$',
    multiLine: true,
  ).firstMatch(changelog)?.group(1);
  if (first == version) {
    return const [];
  }
  final found = first == null ? 'missing' : '"$first"';
  final why =
      "CHANGELOG.md's first section is $found, not \"$version\": "
      'close Unreleased as ## $version first';
  return [why];
}

/// Written beside the gate's node_modules when `npm ci` there succeeded:
/// the manifests it installed from, one after the other.
const _installed = 'node_modules/.xtask-installed';

/// The extension's checks: [c]'s first argument is the step (`install`,
/// `terminal`, `compile`, `unit`, `webview` or `package`), the rest go to its
/// program.
Future<int> vscode(VerbContext c, Cpus cpus) async {
  final step = c.args.isEmpty ? null : c.args.first;
  final rest = c.args.skip(1).toList();
  if (!const [
    'install',
    'terminal',
    'compile',
    'unit',
    'webview',
    'package',
    'release',
  ].contains(step)) {
    c.log(
      'vscode: give the step, install, terminal, compile, unit, webview, '
      'package or release',
    );
    return ExitCode.invalidFile;
  }
  if (step == 'terminal') {
    return _terminal(c, cpus);
  }
  if (step == 'release') {
    // not skipped without node: a release that did nothing must not pass
    return _release(c);
  }
  final missing = [
    for (final tool in ['node', 'npm'])
      if (c.which(tool) == null) tool,
  ];
  if (missing.isNotEmpty) {
    c.log(
      'vscode $step: skipped, no ${missing.join(' or ')} on the PATH '
      '(the extension in $vscodeSource is checked with node and npm)',
    );
    return ExitCode.success;
  }
  final source = Directory('${c.root}/$vscodeSource');
  final gate = Directory('${c.root}/$vscodeGate');
  switch (step) {
    case 'install':
      final missing = [
        for (final m in _manifests)
          if (!File('${source.path}/$m').existsSync()) '$vscodeSource/$m',
      ];
      if (missing.isNotEmpty) {
        c.log('no ${missing.join(' and ')}: nothing to install from');
        return ExitCode.invalidFile;
      }
      final wanted = _manifests
          .map((m) => File('${source.path}/$m').readAsStringSync())
          .join();
      final stamp = File('${gate.path}/$_installed');
      if (stamp.existsSync() && stamp.readAsStringSync() == wanted) {
        c.log('$vscodeGate: node_modules up to date with package-lock.json');
        return ExitCode.success;
      }
      gate.createSync(recursive: true);
      for (final m in _manifests) {
        File('${source.path}/$m').copySync('${gate.path}/$m');
      }
      c.log('$vscodeGate: npm ci');
      final code = await c.run(
        offBenchCore(c, cpus, ['npm', 'ci', '--no-audit', '--no-fund']),
        workingDirectory: vscodeGate,
      );
      if (code == ExitCode.success) {
        stamp
          ..createSync(recursive: true)
          ..writeAsStringSync(wanted);
      }
      return answer(code);
    case 'compile':
      if (!File('${gate.path}/$_installed').existsSync()) {
        c.log(
          'vscode compile: nothing installed in $vscodeGate; '
          'run vscode-install first',
        );
        return ExitCode.taskFailed;
      }
      for (final name in [..._sources, 'out']) {
        final there = '${gate.path}/$name';
        if (FileSystemEntity.typeSync(there) != FileSystemEntityType.notFound) {
          Directory(there).deleteSync(recursive: true);
        }
      }
      for (final name in _sources) {
        _copy('${source.path}/$name', '${gate.path}/$name');
      }
      c.log('$vscodeGate: npm run compile, $vscodeSource/src copied');
      final compiled = await c.run(
        offBenchCore(c, cpus, ['npm', 'run', 'compile', ...rest]),
        workingDirectory: vscodeGate,
      );
      if (compiled != ExitCode.success) {
        return answer(compiled);
      }
      return answer(
        await c.run(
          offBenchCore(c, cpus, ['npm', 'run', 'copy:terminal']),
          workingDirectory: vscodeGate,
        ),
      );
    case 'webview':
      return _webview(c, cpus, gate);
    case 'package':
      if (!Directory('${gate.path}/out/vscode').existsSync()) {
        c.log(
          'vscode package: no out/ in $vscodeGate; '
          'run vscode-compile first',
        );
        return ExitCode.taskFailed;
      }
      for (final name in _packaged) {
        final from = File('${source.path}/$name');
        if (!from.existsSync()) {
          c.log('vscode package: no $vscodeSource/$name');
          return ExitCode.invalidFile;
        }
        final to = File('${gate.path}/$name');
        to.parent.createSync(recursive: true);
        from.copySync(to.path);
      }
      c.log('$vscodeGate: npm run package -> $vsixName');
      final code = await c.run(
        offBenchCore(c, cpus, [
          'npm',
          'run',
          'package',
          '--',
          '--out',
          vsixName,
          ...rest,
        ]),
        workingDirectory: vscodeGate,
      );
      if (code != ExitCode.success) {
        return answer(code);
      }
      return answer(_checkVsix('${gate.path}/$vsixName', c));
    default:
      if (!Directory('${gate.path}/out/test/unit').existsSync()) {
        c.log(
          'vscode unit: no out/test/unit in $vscodeGate; '
          'run vscode-compile first',
        );
        return ExitCode.taskFailed;
      }
      c.log('$vscodeGate: mocha out/test/unit/**/*.test.js');
      return answer(
        await c.run(
          offBenchCore(c, cpus, [
            'node',
            'node_modules/mocha/bin/mocha.js',
            'out/test/unit/**/*.test.js',
            ...rest,
          ]),
          workingDirectory: vscodeGate,
        ),
      );
  }
}

/// `vscode terminal`: the widget and the headless emulator compiled by
/// dart2wasm into [terminalOut].
Future<int> _terminal(VerbContext c, Cpus cpus) async {
  final out = Directory('${c.root}/$terminalOut');
  if (out.existsSync()) {
    out.deleteSync(recursive: true);
  }
  out.createSync(recursive: true);
  for (final (entry, name) in [
    (terminalEntry, 'terminal'),
    (headlessEntry, 'headless'),
  ]) {
    c.log('$terminalOut: dart compile wasm $entry');
    final code = await c.run(
      offBenchCore(c, cpus, [
        'dart',
        'compile',
        'wasm',
        entry,
        '-o',
        '$terminalOut/$name.wasm',
      ]),
      workingDirectory: c.root,
    );
    if (code != ExitCode.success) {
      return answer(code);
    }
  }
  var bad = false;
  for (final name in terminalFiles) {
    final file = File('${out.path}/$name');
    if (!file.existsSync()) {
      c.log('vscode terminal: dart compile wasm wrote no $name');
      bad = true;
    } else {
      c.log('vscode terminal: $name, ${file.lengthSync()} bytes');
    }
  }
  return bad ? ExitCode.taskFailed : ExitCode.success;
}

/// `vscode webview`: tool/webview_check.cjs serves what compile wrote and
/// runs the page in a headless Chrome; skipped without Chrome.
Future<int> _webview(VerbContext c, Cpus cpus, Directory gate) async {
  if (!File('${gate.path}/out/media/terminal/terminal.wasm').existsSync()) {
    c.log(
      'vscode webview: no out/media/terminal in $vscodeGate; '
      'run vscode-compile first',
    );
    return ExitCode.taskFailed;
  }
  final chrome = findChrome(c);
  if (chrome == null) {
    c.log(
      'vscode webview: skipped, no Chrome (CHROME_EXECUTABLE, or one of '
      '${chromeNames.join(', ')} on the PATH)',
    );
    return ExitCode.success;
  }
  c.log('$vscodeGate: node tool/webview_check.cjs in $chrome');
  return answer(
    await c.run(
      offBenchCore(c, cpus, ['node', 'tool/webview_check.cjs', chrome]),
      workingDirectory: vscodeGate,
    ),
  );
}

/// `vscode release`: the .vsix `vscode package` checked, copied to
/// [releaseOut] under its version, with its size and SHA-256.
Future<int> _release(VerbContext c) async {
  final source = '${c.root}/$vscodeSource';
  final manifest = File('$source/package.json');
  final changelog = File('$source/CHANGELOG.md');
  if (!manifest.existsSync() || !changelog.existsSync()) {
    c.log('vscode release: no $vscodeSource/package.json or CHANGELOG.md');
    return ExitCode.invalidFile;
  }
  final json = jsonDecode(manifest.readAsStringSync());
  final version = json is Map<String, Object?> && json['version'] is String
      ? json['version']! as String
      : null;
  final problems = [
    ...releaseProblems(version, changelog.readAsStringSync()),
  ];
  final dirty = await c.capture([
    'git',
    'status',
    '--porcelain',
    '--',
    ...releaseSources,
  ], workingDirectory: c.root);
  if (dirty.exitCode != 0) {
    problems.add('git status failed: ${dirty.stderr.trim()}');
  } else if (dirty.stdout.trim().isNotEmpty) {
    problems.add(
      'uncommitted under ${releaseSources.join(', ')}:\n'
      '${dirty.stdout.trimRight()}',
    );
  }
  final vsix = File('${c.root}/$vscodeGate/$vsixName');
  if (!vsix.existsSync()) {
    problems.add('no $vscodeGate/$vsixName: vscode-package did not build it');
  }
  if (problems.isNotEmpty) {
    for (final p in problems) {
      c.log('vscode release: $p');
    }
    return ExitCode.taskFailed;
  }
  final out = '$releaseOut/twk-vscode-$version.vsix';
  final to = File('${c.root}/$out');
  to.parent.createSync(recursive: true);
  vsix.copySync(to.path);
  final sum = await c.capture(['sha256sum', out], workingDirectory: c.root);
  final sha = sum.exitCode == 0 ? sum.stdout.split(' ').first : 'not computed';
  c.log('vscode release: $out, ${to.lengthSync()} bytes, sha256 $sha');
  c.log('vscode release: upload it by hand (Marketplace, Open VSX)');
  return ExitCode.success;
}

/// Copies the file or directory [from] to [to], which is not there yet.
void _copy(String from, String to) {
  if (FileSystemEntity.isDirectorySync(from)) {
    Directory(to).createSync(recursive: true);
    for (final e in Directory(from).listSync(followLinks: false)) {
      // listSync's paths use the platform's separator: backslashes on Windows
      _copy(e.path, '$to/${e.path.split(RegExp(r'[/\\]')).last}');
    }
  } else {
    File(from).copySync(to);
  }
}

/// Lists the files of the .vsix at [vsix] (`unzip -Z1`, else python's
/// zipfile) and holds them to [vsixRequired] and [vsixForbidden].
int _checkVsix(String vsix, VerbContext c) {
  final lines = _listZip(vsix);
  if (lines == null) {
    c.log('vscode package: cannot list $vsix (needs unzip or python3)');
    return ExitCode.taskFailed;
  }
  var bad = false;
  for (final need in vsixRequired) {
    if (!lines.contains(need)) {
      c.log('vscode package: $need is not in the .vsix');
      bad = true;
    }
  }
  for (final l in lines.where(vsixForbidden.hasMatch)) {
    c.log('vscode package: $l must not be in the .vsix');
    bad = true;
  }
  c.log(
    'vscode package: $vsix, ${File(vsix).lengthSync()} bytes, '
    '${lines.length} files${bad ? ', checks failed' : ''}',
  );
  return bad ? ExitCode.taskFailed : ExitCode.success;
}

List<String>? _listZip(String vsix) {
  for (final argv in [
    ['unzip', '-Z1', vsix],
    [
      'python3',
      '-c',
      r'import sys,zipfile;print("\n".join(zipfile.ZipFile(sys.argv[1]).namelist()))',
      vsix,
    ],
  ]) {
    try {
      final r = Process.runSync(argv.first, argv.skip(1).toList());
      if (r.exitCode == 0) {
        return (r.stdout as String)
            .split('\n')
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty)
            .toList();
      }
    } on ProcessException {
      continue;
    }
  }
  return null;
}
