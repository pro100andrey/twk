// The repository's xtask checks (xtask.yaml, tool/xtask.dart and its verbs
// in tool/xtask/): the per-package tasks run over a tree of their own —
// xtask.yaml copied into a pub workspace whose members are two fake
// packages under packages/, `good` and `bad` (a lint the analyzer reports
// as an info, a file `dart format` would change, a test/ without
// package:test), beside a template outside the workspace, resolved by
// itself, and a directory without a pubspec.yaml — and the verbs' own
// logic against fakes.
import 'dart:io';

import 'package:pub_semver/pub_semver.dart';
import 'package:test/test.dart';
import 'package:twk_test/twk_test.dart' show runProcess;
import 'package:xtask/xtask.dart';
import 'package:xtask_kit/xtask_kit.dart'
    show AlreadyServed, releaseTag, releaseTagPattern;

import '../../tool/xtask/bench.dart';
import '../../tool/xtask/cpus.dart';
import '../../tool/xtask/pub_check.dart';
import '../../tool/xtask/verbs.dart';
import '../../tool/xtask/vscode.dart';

void main() {
  group('over a tree of packages', () {
    late Directory tree;
    final entry = File('tool/xtask.dart').absolute.path;

    void write(String path, String text) => File('${tree.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);

    String pubspec(String name) => 'name: $name\nenvironment:\n  sdk: ^3.6.0\n';

    // a template, as twk_dev's are: a package of its own, no member
    const template = 'packages/twk_dev/templates/app';

    setUpAll(() {
      tree = Directory.systemTemp.createTempSync('xtask_checks');
      File('xtask.yaml').copySync('${tree.path}/xtask.yaml');
      write(
        'pubspec.yaml',
        '${pubspec('root')}workspace:\n'
            '  - packages/good\n'
            '  - packages/bad\n',
      );
      // what the `plugin` task analyzes
      write('tool/xtask.dart', 'void main() {}\n');
      write(
        'packages/good/pubspec.yaml',
        '${pubspec('good')}resolution: workspace\n',
      );
      write('packages/good/lib/good.dart', 'int answer() => 42;\n');
      write(
        'packages/bad/pubspec.yaml',
        '${pubspec('bad')}resolution: workspace\n',
      );
      write('$template/pubspec.yaml', pubspec('app'));
      write('$template/lib/app.dart', 'int answer() => 42;\n');
      write(
        'packages/bad/analysis_options.yaml',
        'linter:\n  rules:\n    - prefer_single_quotes\n',
      );
      write('packages/bad/lib/bad.dart', 'String  name( ) =>"bad";\n');
      write('packages/bad/test/bad_test.dart', 'void main() {}\n');
      write('packages/notes/README.md', 'not a package\n');
    });
    tearDownAll(() => tree.deleteSync(recursive: true));

    Future<ProcessResult> xtask(
      List<String> args, {
      Map<String, String> env = const {},
    }) => runProcess(
      Platform.resolvedExecutable,
      [entry, ...args],
      workingDirectory: tree.path,
      // its output as on a terminal of a developer's, not GitHub's groups
      environment: {'GITHUB_ACTIONS': '', ...env},
    );

    String out(ProcessResult res) => '${res.stdout}${res.stderr}';

    test('analyze runs in every package with a pubspec.yaml after pub get, '
        'and a failure fails the task with its output', () async {
      final res = await xtask(['pkg-analyze', '--keep-going']);
      expect(res.exitCode, 1, reason: out(res));
      expect(
        res.stdout,
        stringContainsInOrder([
          // the workspace's one resolution, then the template's own
          '── get ──',
          'Got dependencies!',
          '$template: dart pub get',
          'packages/bad: dart analyze --fatal-infos',
          'info - lib/bad.dart:1:',
          'prefer_single_quotes',
          'packages/good: dart analyze --fatal-infos',
          'No issues found!',
          '$template: dart analyze --fatal-infos',
          'No issues found!',
          'error: task `pkg-analyze` at `packages/bad/pubspec.yaml`',
          'failed with exit code 1',
        ]),
      );
      expect(res.stdout, isNot(contains('notes')));
      // the members resolve at the root only
      expect(res.stdout, isNot(contains('packages/good: dart pub get')));
    });

    test('format fails on a file it would change, naming it', () async {
      final res = await xtask(['pkg-format', '--keep-going']);
      expect(res.exitCode, 1, reason: out(res));
      expect(
        res.stdout,
        stringContainsInOrder([
          'packages/bad: dart format',
          'Changed lib/bad.dart',
          'packages/good: dart format',
          'error: task `pkg-format` at `packages/bad/pubspec.yaml`',
        ]),
      );
    });

    test('tests run in the packages that have a test/, the others skipped '
        'and said so', () async {
      final res = await xtask(['pkg-test', '--keep-going']);
      expect(res.exitCode, 1, reason: out(res));
      expect(
        res.stdout,
        stringContainsInOrder([
          'packages/bad: dart test',
          'Could not find package `test`',
          'packages/good: skipped, no test/',
          'error: task `pkg-test` at `packages/bad/pubspec.yaml`',
        ]),
      );
      expect(res.stdout, isNot(contains('packages/good: dart test')));
    });

    for (final task in ['pkg-analyze', 'pkg-test']) {
      test('--only packages narrows $task', () async {
        final res = await xtask([task, '--only', 'packages=packages/good/*']);
        expect(res.exitCode, 0, reason: out(res));
        expect(res.stdout, contains('packages/good: '));
        expect(res.stdout, contains('1 of 3 members'));
        expect(res.stdout, isNot(contains('packages/bad')));
      });
    }

    test('--only with a pattern no package matches is refused', () async {
      final res = await xtask([
        'pkg-format',
        '--only',
        'packages=packages/good/*,packages/nope/*',
      ]);
      expect(res.exitCode, 2, reason: out(res));
      expect(res.stdout, contains('`packages/nope/*`'));
      expect(res.stdout, isNot(contains('packages/good: dart format')));
    });

    test('a template whose pub get fails is not analyzed', () async {
      const broken = 'packages/twk_dev/templates/broken';
      write(
        '$broken/pubspec.yaml',
        '${pubspec('broken')}dependencies:\n  gone:\n    path: ../gone\n',
      );
      addTearDown(
        () => Directory('${tree.path}/$broken').deleteSync(recursive: true),
      );
      final res = await xtask([
        'pkg-analyze',
        '--keep-going',
        '--only',
        'packages=$broken/*',
      ]);
      expect(res.exitCode, 1, reason: out(res));
      expect(
        res.stdout,
        contains('error: task `pkg-get` at `$broken/pubspec.yaml`'),
      );
      expect(res.stdout, isNot(contains('broken: dart analyze')));
    });
    // each test starts xtask and dart programs: under a loaded machine
    // (the fleet's handovers at once, group: true) 30 seconds is not enough
  }, timeout: const Timeout.factor(4));

  test("the repository's xtask.yaml is valid, its verbs registered", () async {
    final res = await runProcess(Platform.resolvedExecutable, [
      'tool/xtask.dart',
      '--validate',
    ], group: true);
    expect(res.exitCode, 0, reason: '${res.stdout}${res.stderr}');
    expect(res.stdout, contains('nothing wrong'));
  });

  group('cpus', () {
    test('lists parse and print as taskset takes them', () {
      expect(parseCpuList('0-10,12-22\n'), {
        for (var c = 0; c <= 22; c++)
          if (c != 11) c,
      });
      expect(parseCpuList('11,23'), {11, 23});
      expect(parseCpuList('3-1'), isNull);
      expect(parseCpuList('a'), isNull);
      expect(formatCpuList({0, 1, 2, 3, 5, 7, 8}), '0-3,5,7-8');
      expect(formatCpuList(parseCpuList('0-10,12-22')!), '0-10,12-22');
    });

    test('the spare CPUs leave out the bench core and its sibling', () {
      final cpus = Cpus(
        allowed: parseCpuList('0-23'),
        siblings: (c) => c == 23 ? {11, 23} : null,
      );
      expect(formatCpuList(cpus.spare(23)!), '0-10,12-22');
      expect(cpus.spare(30), isNull, reason: 'not online');
      final pinned = Cpus(allowed: {23}, siblings: (c) => {11, 23});
      expect(pinned.spare(23), isNull, reason: 'nothing left');
      expect(Cpus.benchCpu(const {}), 23);
      expect(Cpus.benchCpu(const {'BENCH_CPU': '7'}), 7);
    });
  });

  group('verbs', () {
    final cpus = Cpus(
      allowed: parseCpuList('0-23'),
      siblings: (c) => c == 23 ? {11, 23} : null,
    );

    ({
      VerbContext context,
      List<List<String>> ran,
      List<String> log,
      List<String> shown,
    })
    fake(
      List<String> args, {
      Map<String, String> env = const {},
      Set<String> installed = const {'taskset', 'flock'},
      String report = '',
      String? root,
    }) {
      final ran = <List<String>>[];
      final log = <String>[];
      final shown = <String>[];
      return (
        context: VerbContext(
          args: args,
          env: env,
          root: root ?? Directory.current.path,
          workingDirectory: root ?? Directory.current.path,
          log: log.add,
          start: (argv, {workingDirectory}) async {
            ran.add(argv);
            return 0;
          },
          locate: (name, {workingDirectory}) =>
              installed.contains(name) ? '/usr/bin/$name' : null,
          collect: (argv, {workingDirectory, timeout}) async {
            ran.add(argv);
            return (exitCode: 0, stdout: report, stderr: '');
          },
          // as the engine's: each line through log as it comes, then kept
          relay: (argv, {workingDirectory, timeout}) async {
            ran.add(argv);
            for (final line in report.split('\n').where((l) => l.isNotEmpty)) {
              shown.add(line);
              log.add(line);
            }
            return (exitCode: 0, stdout: report, stderr: '');
          },
        ),
        ran: ran,
        log: log,
        shown: shown,
      );
    }

    test('spare runs off the bench core where taskset is there', () async {
      final f = fake(['dart', 'test']);
      expect(await spare(f.context, cpus), 0);
      expect(f.ran.single, ['taskset', '-c', '0-10,12-22', 'dart', 'test']);

      final bare = fake(['dart', 'test'], installed: const {});
      await spare(bare.context, cpus);
      expect(bare.ran.single, ['dart', 'test']);
    });

    test('publish takes one package, uploads nothing where a check before '
        'the upload fails, and skips a version pub.dev serves', () async {
      Future<Set<String>> none(String registry, String package) async => {};
      for (final args in [
        <String>[],
        ['packages/twk', 'packages/twk_core'],
      ]) {
        final f = fake(args);
        expect(await publish(f.context, probe: none), ExitCode.invalidFile);
        expect(f.ran, isEmpty);
      }
      // the dry run lists no files: what would go up is not known
      final f = fake(['packages/twk_core']);
      expect(await publish(f.context, probe: none), ExitCode.taskFailed);
      expect(
        f.ran,
        anyElement(equals(['dart', 'pub', 'publish', '--dry-run'])),
      );
      expect(f.ran, isNot(anyElement(contains('--force'))));
      // the version of its pubspec served already: nothing else asked
      final version = RegExp(r'^version: (\S+)$', multiLine: true).firstMatch(
        File('packages/twk_core/pubspec.yaml').readAsStringSync(),
      )![1]!;
      final out = fake(['packages/twk_core']);
      expect(
        await publish(out.context, probe: (_, _) async => {version}),
        ExitCode.success,
      );
      expect(out.ran, isEmpty);
    });

    test('a package is published to be skipped where pub.dev serves it, '
        'tagged <name>-v<version>, and waited for', () {
      final package = released('packages/twk_core');
      expect(package.directory, 'packages/twk_core');
      expect(package.alreadyServed, AlreadyServed.skip);
      expect(package.tag, releaseTagPattern);
      expect(releaseTag(package.tag!, 'twk_core', '0.2.0'), 'twk_core-v0.2.0');
      // the next package's check resolves its dev dependencies by version
      expect(package.waitUntilServed, isTrue);
    });

    test('tag-release is a verb, and a task', () {
      expect(verbs().keys, contains('tag-release'));
      expect(
        File('xtask.yaml').readAsStringSync(),
        contains('  tag-release:\n'),
      );
    });

    test('package runs in the package of the path it is given', () {
      final root = Directory.current.path;
      expect(packageOf(root, 'packages/twk/pubspec.yaml'), 'packages/twk');
      expect(packageOf(root, 'packages/twk/test'), 'packages/twk');
      expect(packageOf(root, 'nowhere/test'), isNull);
    });

    test('group-tests writes the entries and gives dart test them, keeping '
        'its own options', () async {
      final root = Directory.systemTemp.createTempSync('group_tests');
      addTearDown(() => root.deleteSync(recursive: true));
      File('${root.path}/packages/p/pubspec.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync('name: p\n');
      File('${root.path}/packages/p/test/a_test.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('\nvoid main() {}\n');
      final f = fake([
        'packages/p',
        '--groups=2',
        '--shuffle=1',
        '--reporter=x',
      ], root: root.path);
      expect(await groupTests(f.context, cpus), 0);
      expect(f.ran.single.sublist(3), [
        'dart',
        'test',
        '--file-reporter=json:.dart_tool/test_groups/times.json',
        '--reporter=x',
        '.dart_tool/test_groups/group_0_test.dart',
      ]);
      expect(
        File(
          '${root.path}/packages/p/.dart_tool/test_groups/group_0_test.dart',
        ).readAsStringSync(),
        contains("group('test/a_test.dart', f0.main);"),
      );
      expect(f.log.first, 'packages/p: 1 files in 1 groups, 0 apart');
    });

    test('tests runs dart test in a package with a test/ and skips one '
        'without, saying so', () async {
      final f = fake(['packages/twk/pubspec.yaml', '--reporter=x']);
      expect(await tests(f.context, cpus), 0);
      expect(f.ran.single, [
        'taskset',
        '-c',
        '0-10,12-22',
        'dart',
        'test',
        '--reporter=x',
      ]);

      final none = fake(['tool/frame_scenarios/pubspec.yaml']);
      expect(await tests(none.context, cpus), 0);
      expect(none.ran, isEmpty);
      expect(none.log.single, 'tool/frame_scenarios: skipped, no test/');
    });

    test('browser runs the tests in the Chrome found, CHROME_EXECUTABLE '
        'first, and skips, saying so, where there is none', () async {
      const args = ['packages/twk_web', 'test/browser/'];
      final found = fake(
        args,
        installed: const {'taskset', 'env', 'chromium', 'google-chrome'},
      );
      expect(await browser(found.context, cpus), 0);
      expect(found.ran.single, [
        'taskset',
        '-c',
        '0-10,12-22',
        'env',
        'CHROME_EXECUTABLE=/usr/bin/google-chrome',
        // Chrome's text is grayscale: left to itself it draws subpixel text
        // where fontconfig names no order (a CI runner), and the pixel
        // tests read its fringes as ink
        'FONTCONFIG_FILE=${Directory.current.path}/tool/xtask/chrome_fonts.conf',
        'dart',
        'test',
        '-p',
        'chrome',
        '--compiler',
        'dart2wasm',
        '--reporter=failures-only',
        'test/browser/',
      ]);

      final named = fake(
        args,
        env: const {'CHROME_EXECUTABLE': 'chromium'},
        installed: const {'env', 'chromium', 'google-chrome'},
      );
      await browser(named.context, cpus);
      expect(named.ran.single[1], 'CHROME_EXECUTABLE=/usr/bin/chromium');

      for (final (env, why) in [
        (const <String, String>{}, 'none of google-chrome-stable'),
        (const {'CHROME_EXECUTABLE': '/no/chrome'}, '/no/chrome is not there'),
      ]) {
        final none = fake(args, env: env, installed: const {'env'});
        expect(await browser(none.context, cpus), 0);
        expect(none.ran, isEmpty);
        expect(none.log.single, contains('skipped, no Chrome'));
        expect(none.log.single, contains(why));
      }
    });

    test('bench runs locked, pinned, against HEAD or BENCH_BASELINE', () async {
      final f = fake(const [], report: _report());
      expect(await bench(f.context, cpus), 0);
      expect(f.ran.single, [
        'flock',
        defaultBenchLock,
        'taskset',
        '-c',
        '23',
        'dart',
        'run',
        'tool/bench.dart',
        '--baseline=HEAD',
      ]);

      final g = fake(
        ['--only=wrap'],
        env: const {'BENCH_BASELINE': 'abc123', 'BENCH_LOCK': '/tmp/x.lock'},
        installed: const {'flock'},
        report: _report(),
      );
      await bench(g.context, cpus);
      expect(g.ran.single, [
        'flock',
        '/tmp/x.lock',
        'dart',
        'run',
        'tool/bench.dart',
        '--baseline=abc123',
        '--only=wrap',
      ]);
      expect(g.log.first, contains('not pinned'));

      final h = fake(const ['--baseline=v1'], report: _report(bytes: 'wrap'));
      expect(await bench(h.context, cpus), 1);
      expect(h.ran.single.where((a) => a.startsWith('--baseline=')), [
        '--baseline=v1',
      ]);
    });

    test(
      'bench shows the report as it comes, once, then the verdict',
      () async {
        final f = fake(const [], report: _report(bytes: 'wrap'));
        expect(await bench(f.context, cpus), 1);
        final lines = _report(
          bytes: 'wrap',
        ).split('\n').where((l) => l.isNotEmpty);
        expect(f.shown, lines, reason: 'shown as it came, through tee');
        expect(f.log.first, isNot(contains('when it ends')));
        expect(f.log.skip(1).toList(), [
          ...lines,
          'bench: more bytes per frame in wrap',
        ]);
      },
    );
  });

  group('vscode', () {
    final cpus = Cpus(
      allowed: parseCpuList('0-23'),
      siblings: (c) => c == 23 ? {11, 23} : null,
    );
    const spare = ['taskset', '-c', '0-10,12-22'];
    late Directory root;

    void write(String path, String text) => File('${root.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    String read(String path) => File('${root.path}/$path').readAsStringSync();
    bool there(String path) =>
        FileSystemEntity.typeSync('${root.path}/$path') !=
        FileSystemEntityType.notFound;

    setUp(() {
      root = Directory.systemTemp.createTempSync('xtask_vscode');
      write('$vscodeSource/package.json', '{"name": "x"}\n');
      write('$vscodeSource/package-lock.json', '{"lockfileVersion": 3}\n');
      write('$vscodeSource/tsconfig.json', '{}\n');
      write('$vscodeSource/tsconfig.webview.json', '{}\n');
      write('$vscodeSource/src/core/wire.ts', 'export {};\n');
      write('$vscodeSource/tool/copy_terminal.js', '// copies\n');
      // what the person runs the extension from: no step touches it
      write('$vscodeSource/out/vscode/extension.js', 'theirs\n');
      write('$vscodeSource/node_modules/@xterm/xterm/x.js', 'theirs\n');
    });
    tearDown(() => root.deleteSync(recursive: true));

    /// Runs the step [args], the programs it starts answering [answer].
    Future<({int code, List<List<String>> ran, List<String> log})> step(
      List<String> args, {
      Set<String> installed = const {'taskset', 'node', 'npm'},
      int answer = 0,
    }) async {
      final ran = <List<String>>[];
      final log = <String>[];
      final code = await vscode(
        VerbContext(
          args: args,
          env: const {},
          root: root.path,
          workingDirectory: root.path,
          log: log.add,
          start: (argv, {workingDirectory}) async {
            ran.add([...argv, 'in $workingDirectory']);
            return answer;
          },
          locate: (name, {workingDirectory}) =>
              installed.contains(name) ? '/usr/bin/$name' : null,
        ),
        cpus,
      );
      return (code: code, ran: ran, log: log);
    }

    tearDown(() {
      expect(read('$vscodeSource/out/vscode/extension.js'), 'theirs\n');
      expect(read('$vscodeSource/node_modules/@xterm/xterm/x.js'), 'theirs\n');
    });

    test('every step is skipped, said so, without node or npm', () async {
      for (final s in ['install', 'compile', 'unit', 'webview', 'package']) {
        for (final installed in [
          const {'npm'},
          const {'node'},
        ]) {
          final r = await step([s], installed: installed);
          expect(r.code, 0);
          expect(r.ran, isEmpty);
          expect(r.log.single, contains('vscode $s: skipped, no '));
          expect(r.log.single, contains('on the PATH'));
        }
      }
      expect(there(vscodeGate), isFalse);
    });

    test('install without the manifests says which are missing and runs '
        'nothing', () async {
      File('${root.path}/$vscodeSource/package-lock.json').deleteSync();
      final r = await step(['install']);
      expect(r.code, isNot(0));
      expect(r.ran, isEmpty);
      expect(
        r.log.single,
        'no $vscodeSource/package-lock.json: nothing to '
        'install from',
      );
    });

    test('install runs npm ci in the copy, once per package-lock.json, '
        'and again after one that failed', () async {
      final first = await step(['install']);
      expect(first.code, 0);
      expect(first.ran.single, [
        ...spare,
        'npm',
        'ci',
        '--no-audit',
        '--no-fund',
        'in $vscodeGate',
      ]);
      expect(read('$vscodeGate/package-lock.json'), '{"lockfileVersion": 3}\n');

      final again = await step(['install']);
      expect(again.ran, isEmpty);
      expect(again.log.single, contains('up to date'));

      write('$vscodeSource/package-lock.json', '{"lockfileVersion": 4}\n');
      final failed = await step(['install'], answer: 3);
      expect(failed.code, 1);
      expect(failed.ran, hasLength(1));
      final retried = await step(['install']);
      expect(retried.ran, hasLength(1), reason: 'the failed one is no stamp');
      expect(read('$vscodeGate/package-lock.json'), '{"lockfileVersion": 4}\n');
    });

    test('compile copies the sources afresh, then npm run compile there and '
        'copies the widget into out/; it needs install first', () async {
      final early = await step(['compile']);
      expect(early.code, 1);
      expect(early.log.single, contains('run vscode-install first'));

      await step(['install']);
      write('$vscodeGate/src/gone.ts', 'stale\n');
      write('$vscodeGate/out/gone.js', 'stale\n');
      final r = await step(['compile']);
      expect(r.code, 0);
      expect(r.ran, [
        [...spare, 'npm', 'run', 'compile', 'in $vscodeGate'],
        [...spare, 'npm', 'run', 'copy:terminal', 'in $vscodeGate'],
      ]);
      expect(read('$vscodeGate/tool/copy_terminal.js'), '// copies\n');
      expect(read('$vscodeGate/src/core/wire.ts'), 'export {};\n');
      expect(there('$vscodeGate/tsconfig.webview.json'), isTrue);
      expect(there('$vscodeGate/src/gone.ts'), isFalse);
      expect(there('$vscodeGate/out'), isFalse, reason: 'tsc writes it anew');

      final broken = await step(['compile'], answer: 2);
      expect(broken.code, 1);
      expect(broken.ran, hasLength(1), reason: 'no widget copied after tsc');
    });

    test(
      'terminal compiles the widget and the emulator without a page with '
      'dart2wasm, needing no node, and fails where it wrote no module',
      () async {
        final r = await step(['terminal'], installed: const {'taskset'});
        expect(r.ran, [
          for (final (entry, name) in [
            (terminalEntry, 'terminal'),
            (headlessEntry, 'headless'),
          ])
            [
              ...spare,
              'dart',
              'compile',
              'wasm',
              entry,
              '-o',
              '$terminalOut/$name.wasm',
              'in ${root.path}',
            ],
        ]);
        expect(r.code, 1);
        expect(
          r.log,
          contains(
            'vscode terminal: dart compile wasm wrote no '
            'terminal.wasm',
          ),
        );
        expect((await step(['terminal'], answer: 1)).code, 1);
      },
    );

    test('webview needs the compile, is skipped without Chrome and otherwise '
        'runs the check in the copy with it', () async {
      final early = await step(['webview']);
      expect(early.code, 1);
      expect(early.log.single, contains('run vscode-compile first'));

      write('$vscodeGate/out/media/terminal/terminal.wasm', '\n');
      final none = await step(['webview']);
      expect(none.code, 0);
      expect(none.ran, isEmpty);
      expect(none.log.single, contains('vscode webview: skipped, no Chrome'));

      final r = await step(
        ['webview'],
        installed: const {'taskset', 'node', 'npm', 'google-chrome-stable'},
      );
      expect(r.ran.single, [
        ...spare,
        'node',
        'tool/webview_check.cjs',
        '/usr/bin/google-chrome-stable',
        'in $vscodeGate',
      ]);
    });

    test("unit runs mocha over the compile's out/test/unit", () async {
      final early = await step(['unit']);
      expect(early.code, 1);
      expect(early.log.single, contains('run vscode-compile first'));

      write('$vscodeGate/out/test/unit/core/wire_golden.test.js', '\n');
      final r = await step(['unit', '--grep', 'golden']);
      expect(r.code, 0);
      expect(r.ran.single, [
        ...spare,
        'node',
        'node_modules/mocha/bin/mocha.js',
        'out/test/unit/**/*.test.js',
        '--grep',
        'golden',
        'in $vscodeGate',
      ]);
      expect((await step(['unit'], answer: 1)).code, 1);
    });

    test('package needs compile first and the files of the Marketplace page; '
        'it copies them, runs npm run package there and holds the .vsix '
        'to a list', () async {
      final early = await step(['package']);
      expect(early.code, 1);
      expect(early.log.single, contains('run vscode-compile first'));

      write('$vscodeGate/out/vscode/extension.js', '\n');
      final bare = await step(['package']);
      expect(bare.code, ExitCode.invalidFile);
      expect(
        bare.log.single,
        'vscode package: no $vscodeSource/language-configuration.json',
      );
      expect(bare.ran, isEmpty);

      for (final f in [
        'language-configuration.json',
        'syntaxes/tape.tmLanguage.json',
        'README.md',
        'CHANGELOG.md',
        'LICENSE',
        'icon.png',
        '.vscodeignore',
      ]) {
        write('$vscodeSource/$f', '$f\n');
      }
      final r = await step(['package']);
      expect(r.ran.single, [
        ...spare,
        'npm',
        'run',
        'package',
        '--',
        '--out',
        vsixName,
        'in $vscodeGate',
      ]);
      expect(read('$vscodeGate/README.md'), 'README.md\n');
      expect(read('$vscodeGate/.vscodeignore'), '.vscodeignore\n');
      expect(
        read('$vscodeGate/syntaxes/tape.tmLanguage.json'),
        'syntaxes/tape.tmLanguage.json\n',
      );
      // the fake npm wrote no .vsix to list
      expect(r.code, 1);
      expect(r.log.last, contains('cannot list'));
      expect((await step(['package'], answer: 1)).code, 1);
    });

    test('a step it does not know is refused', () async {
      expect((await step(['test'])).code, ExitCode.invalidFile);
      expect((await step(const [])).code, ExitCode.invalidFile);
    });

    group('release', () {
      Future<({int code, List<List<String>> ran, List<String> log})> release({
        String status = '',
      }) async {
        final ran = <List<String>>[];
        final log = <String>[];
        final code = await vscode(
          VerbContext(
            args: const ['release'],
            env: const {},
            root: root.path,
            workingDirectory: root.path,
            log: log.add,
            start: (argv, {workingDirectory}) async {
              ran.add(argv);
              return 0;
            },
            locate: (name, {workingDirectory}) => null,
            collect: (argv, {workingDirectory, timeout}) async {
              ran.add(argv);
              return argv.first == 'git'
                  ? (exitCode: 0, stdout: status, stderr: '')
                  : (exitCode: 0, stdout: 'abc123  x\n', stderr: '');
            },
          ),
          cpus,
        );
        return (code: code, ran: ran, log: log);
      }

      void ready() {
        write('$vscodeSource/package.json', '{"version": "0.2.0"}\n');
        write(
          '$vscodeSource/CHANGELOG.md',
          '# Changelog\n\n## 0.2.0\n\n- New.\n\n## 0.1.0\n',
        );
        write('$vscodeGate/$vsixName', 'zip');
      }

      test('copies the checked .vsix under its version, without node, and '
          'prints its size and sha256', () async {
        ready();
        final r = await release();
        expect(r.code, 0, reason: r.log.join('\n'));
        expect(read('$releaseOut/twk-vscode-0.2.0.vsix'), 'zip');
        expect(r.ran.first, [
          'git',
          'status',
          '--porcelain',
          '--',
          ...releaseSources,
        ]);
        expect(
          r.log.first,
          'vscode release: $releaseOut/twk-vscode-0.2.0.vsix, 3 bytes, '
          'sha256 abc123',
        );
      });

      test('refuses an open Unreleased, uncommitted sources and a missing '
          '.vsix, naming each, and writes nothing', () async {
        ready();
        write(
          '$vscodeSource/CHANGELOG.md',
          '# Changelog\n\n## Unreleased\n\n- New.\n\n## 0.2.0\n',
        );
        File('${root.path}/$vscodeGate/$vsixName').deleteSync();
        final r = await release(status: ' M editors/vscode/src/a.ts\n');
        expect(r.code, isNot(0));
        expect(r.log, [
          contains('first section is "Unreleased", not "0.2.0"'),
          allOf(
            contains('uncommitted under'),
            contains('editors/vscode/src/a.ts'),
          ),
          contains('vscode-package did not build it'),
        ]);
        expect(there(releaseOut), isFalse);
      });
    });

    test("releaseProblems wants package.json's version as the first "
        'section', () {
      expect(
        releaseProblems('1.2.3', '# C\n\n## 1.2.3\n\n## 1.2.2\n'),
        isEmpty,
      );
      expect(releaseProblems('1.2.3', '# C\n'), [
        contains('first section is missing'),
      ]);
      expect(releaseProblems('1.2.3', '## 1.2.2\n'), [
        contains('not "1.2.3"'),
      ]);
      expect(releaseProblems(null, '## 1.2.3\n'), [
        contains('no version x.y.z'),
      ]);
      expect(releaseProblems('1.2', '## 1.2\n'), [
        contains('no version x.y.z'),
      ]);
    });
  });

  group('the bench report', () {
    test('more bytes per frame fail', () {
      final r = judgeReport(_report(bytes: 'typing, wrap'));
      expect(r.failed, isTrue);
      expect(r.notes, ['bench: more bytes per frame in typing, wrap']);
    });

    test('slower fails when the sibling was idle', () {
      final r = judgeReport(_report(slower: 'wrap ×1.08'));
      expect(r.failed, isTrue);
      expect(r.notes.single, contains('slower by more than 5 %: wrap ×1.08'));
    });

    test('slower is noted, not failed, when the times do not count', () {
      const busy =
          'pinned to CPU 23 · sibling CPU 11 busy up to 31.0% — busy: the '
          'times are not reliable';
      for (final noise in [
        busy,
        'not pinned to a core: expect noise (taskset -c N)',
      ]) {
        final r = judgeReport(_report(slower: 'wrap ×1.08', noise: noise));
        expect(r.failed, isFalse, reason: noise);
        expect(r.notes.single, contains('do not count'));
      }
    });

    test('more instructions:u fail, even where the times do not count', () {
      const busy =
          'pinned to CPU 23 · sibling CPU 11 busy up to 31.0% — busy: the '
          'times are not reliable';
      for (final noise in [
        busy,
        'pinned to CPU 23 · sibling CPU 11 busy up to 0.4%',
        'not pinned to a core: expect noise (taskset -c N)',
      ]) {
        final r = judgeReport(
          _report(instructions: 'wrap ×1.03, keys ×1.05', noise: noise),
        );
        expect(r.failed, isTrue, reason: noise);
        expect(
          r.notes.first,
          'bench: more instructions:u by more than 2 %: '
          'wrap ×1.03, keys ×1.05',
        );
      }
    });

    test('instructions:u within the limit pass and are said to', () {
      final r = judgeReport(_report(instructions: 'none'));
      expect(r.failed, isFalse);
      expect(r.notes, [
        'bench: no more bytes, no more instructions:u, none slower',
      ]);
    });

    test('instructions:u not counted: noted, the times judge', () {
      const why =
          'perf_event_open failed: EACCES (perf_event_paranoid too '
          'high, or a container) — wall time only';
      final ok = judgeReport(_report(uncounted: why));
      expect(ok.failed, isFalse);
      expect(ok.notes, ['bench: instructions:u not counted: $why']);
      final slow = judgeReport(_report(uncounted: why, slower: 'wrap ×1.08'));
      expect(slow.failed, isTrue);
      expect(slow.notes.first, 'bench: instructions:u not counted: $why');
      expect(slow.notes.last, contains('slower by more than 5 %'));
    });

    test('nothing worse passes; no baseline compares nothing', () {
      final quiet = judgeReport(_report());
      expect(quiet.failed, isFalse);
      expect(quiet.notes, ['bench: no more bytes, none slower']);
      expect(judgeReport('twk_core frame benchmark\n').notes, [
        'bench: no baseline, nothing compared',
      ]);
    });
  });

  group('pub check', () {
    test('publish_to: none is private, in any quoting', () {
      expect(isPrivate('name: a\npublish_to: none\n'), isTrue);
      expect(isPrivate("name: a\npublish_to: 'none' # not yet\n"), isTrue);
      expect(isPrivate('name: a\n# publish_to: none\n'), isFalse);
      expect(isPrivate('name: a\nversion: 0.1.0\n'), isFalse);
    });

    test('the dry run fails on an error, not on a warning', () {
      const files = '├── lib\n│   └── a.dart (<1 KB)\n';
      final warned = validationOf(
        '${files}Validating package...\n'
        'Package validation found the following potential issue:\n'
        '* Please add a `CHANGELOG.md` to your package.\n'
        '\n'
        'Package has 1 warning.\n',
        exitCode: 65,
      );
      expect(warned.hasErrors, isFalse);
      expect(warned.lines.first, 'Validating package...');
      expect(warned.lines, isNot(contains(contains('a.dart'))));

      final refused = validationOf(
        'Validating package...\n'
        'Package validation found the following error:\n'
        '* Use the hosted source for "twk_core", not the path source.\n'
        "Sorry, your package is missing a requirement and can't be "
        'published yet.\n',
      );
      expect(refused.hasErrors, isTrue);

      // failed before validating: what it said is no warning count
      final broken = validationOf(
        'Resolving dependencies...\n'
        'Because twk depends on twk_core ^9.0.0 which does not match any '
        'versions, version solving failed.\n',
        exitCode: 1,
      );
      expect(broken.hasErrors, isTrue);
      expect(validationOf('Package has 0 warnings.\n').hasErrors, isFalse);
    });

    test('code git tracks that the archive leaves out', () {
      // twk_dev's `.pubignore` once said `templates/`, which took
      // lib/src/templates/ out with the templates' sources
      expect(
        unshippedCode(
          ['lib/a.dart', 'bin/b.dart', 'README.md'],
          ['lib/a.dart', 'lib/src/templates/t.g.dart', 'bin/b.dart'],
        ),
        ['lib/src/templates/t.g.dart'],
      );
      expect(unshippedCode(['lib/a.dart'], ['lib/a.dart']), isEmpty);
    });

    test("screenshots need libwebp's tools, and only screenshots", () {
      const shots = 'name: a\nscreenshots:\n  - path: a.png\n';
      expect(screenshotTools(shots, (_) => false), [
        'cwebp',
        'webpinfo',
        'gif2webp',
      ]);
      expect(screenshotTools(shots, (tool) => tool != 'webpinfo'), [
        'webpinfo',
      ]);
      expect(screenshotTools('name: a\n', (_) => false), isEmpty);
    });

    test("pana's report: the score, and what lost points", () {
      final score = PanaScore.parse(
        'Resolving dependencies...\n'
        '${_pana(docs: '### [*] 10/10 points: 20% or more of the public '
            'API has dartdoc comments\n\n'
            '### [x] 0/10 points: Package has an example\n\n'
            '<details>\n<summary>\nNo example found.\n</summary>\n')}',
      )!;
      expect(score.granted, 150);
      expect(score.unpublished, isNull);
      expect(score.lines, [
        'pana: 150/160 points',
        '  10/20 Provide documentation',
        '    - 0/10 points: Package has an example',
        '      No example found.',
        '  140/140 Everything else',
      ]);
      expect(PanaScore.parse('Resolving dependencies...\n'), isNull);
    });

    test('a dependency pana cannot resolve is named', () {
      for (final at in ['https://pub.dev', '"../twk_core"']) {
        final score = PanaScore.parse(
          _pana(
            docs:
                '### [x] 0/10 points: dartdoc\n\nBecause twk depends on '
                "twk_core which doesn't exist (could not find package "
                'twk_core at $at), version solving failed.',
          ),
        )!;
        expect(score.unpublished, 'twk_core', reason: at);
      }
    });

    test("a package's dependencies of this repository by a version, its "
        'dev ones too, not those by a path or of pub.dev only', () {
      expect(
        repositoryDependencies(
          'name: twk_lints\n'
          'dependencies:\n'
          '  analyzer: ^14.7.0\n'
          '  twk_core: ^0.1.0\n'
          'dev_dependencies:\n'
          '  test: ^1.33.0\n'
          '  twk: ^0.1.0\n'
          '  twk_test:\n'
          '    path: ../twk_test\n'
          'dependency_overrides:\n'
          '  twk_term: ^0.1.0\n',
          {'twk', 'twk_core', 'twk_test', 'twk_term'},
        ),
        ['twk_core', 'twk'],
      );
    });

    test('constraints and versions are judged as pub_semver judges them', () {
      const constraints = [
        '^0.4.0-dev.1',
        '^1.2.0',
        '^0.0.3',
        '^1.2.0-beta',
        '<2.0.0',
        '<=2.0.0',
        '<2.0.0-dev.5',
        '>=1.0.0-dev <2.0.0',
        '>=1.0.0 <2.0.0',
        '>=2.0.0-dev.0 <2.0.0',
        '>1.0.0-dev.2',
        '>1.0.0',
        '0.2.0-dev.1',
        '0.2.0',
        '>=1.0.0-dev <2.0.0-dev',
        '<1.0.0-0',
        '>=0.0.1 <0.0.2',
      ];
      const versions = [
        '0.0.3',
        '0.0.4',
        '0.2.0-dev.1',
        '0.2.0',
        '0.2.1',
        '0.4.0-dev.1',
        '0.4.0-dev.2',
        '0.4.0',
        '0.4.1-dev.1',
        '1.0.0-dev',
        '1.0.0-dev.2',
        '1.0.0-dev.10',
        '1.0.0',
        '1.2.0-beta',
        '1.2.0-beta.1',
        '1.2.0',
        '1.5.0-beta.1',
        '2.0.0-0',
        '2.0.0-dev',
        '2.0.0-dev.1',
        '2.0.0-dev.5',
        '2.0.0',
        '2.0.1-dev',
      ];
      for (final c in constraints) {
        final range = VersionConstraint.parse(c);
        for (final v in versions) {
          expect(
            anySatisfies(c, [v]),
            range.allows(Version.parse(v)),
            reason: '$c allows $v',
          );
        }
      }
    });

    test('the version a dependency pins is read, and looked for among the '
        "registry's", () {
      expect(anySatisfies('^0.1.0', ['0.1.1']), isTrue);
      expect(anySatisfies('^0.1.0', ['0.2.0', '0.0.9']), isFalse);
      expect(anySatisfies('^1.2.3', ['1.9.0']), isTrue);
      expect(anySatisfies('^1.2.3', ['2.0.0', '1.2.2']), isFalse);
      expect(anySatisfies('^0.0.3', ['0.0.4']), isTrue);
      expect(anySatisfies('^0.0.3', ['0.1.0']), isFalse);
      expect(anySatisfies('">=1.2.3 <2.0.0"', ['1.5.0']), isTrue);
      expect(anySatisfies('>=1.2.3 <2.0.0', ['2.0.0']), isFalse);
      expect(anySatisfies('0.2.0', ['0.2.0']), isTrue);
      expect(anySatisfies('0.2.0', ['0.2.1']), isFalse);
      expect(anySatisfies('^0.2.0', ['0.3.0-dev.1']), isFalse);
      // a pre-release inside the range is allowed, as pub allows it
      expect(anySatisfies('^0.4.0-dev.1', ['0.4.0-dev.1']), isTrue);
      expect(anySatisfies('^0.4.0-dev.1', ['0.4.0-dev.2']), isTrue);
      expect(anySatisfies('^0.4.0-dev.2', ['0.4.0-dev.1']), isFalse);
      expect(anySatisfies('^0.4.0-dev.1', ['0.4.0']), isTrue);
      expect(anySatisfies('^0.4.0-dev.1', ['0.4.1-dev.1']), isTrue);
      expect(anySatisfies('>=1.0.0-dev <2.0.0', ['1.0.0-dev']), isTrue);
      expect(anySatisfies('>=1.0.0 <2.0.0', ['1.0.0-dev']), isFalse);
      expect(anySatisfies('^1.2.0', ['1.5.0-beta.1']), isTrue);
      expect(anySatisfies('^1.2.0', ['2.0.0-dev.1']), isFalse);
      expect(anySatisfies('<2.0.0', ['2.0.0-dev.1']), isFalse);
      expect(anySatisfies('<=2.0.0', ['2.0.0-dev.1']), isTrue);
      expect(anySatisfies('<2.0.0-dev.5', ['2.0.0-dev.1']), isTrue);
      expect(anySatisfies('>=2.0.0-dev.0 <2.0.0', ['2.0.0-dev.1']), isTrue);
      expect(anySatisfies('0.2.0-dev.1', ['0.2.0']), isFalse);
      expect(anySatisfies('0.2.0-dev.1', ['0.2.0-dev.1']), isTrue);
      expect(anySatisfies('0.2.0-dev.10', ['0.2.0-dev.9']), isFalse);
      expect(anySatisfies('>0.2.0-dev.9', ['0.2.0-dev.10']), isTrue);
      expect(anySatisfies('any', const []), isTrue);
      expect(
        repositoryPins(
          'dependencies:\n  twk: ^0.1.0 # x\n  b:\n    path: ../b\n',
          {'twk', 'b'},
        ),
        {'twk': '^0.1.0'},
      );
      expect(
        publishedVersions(
          '{"name":"b","versions":[{"version":"0.1.0"},{"version":"0.1.1"}]}',
        ),
        {'0.1.0', '0.1.1'},
      );
      expect(publishedVersions('not json'), isNull);
      expect(publishedVersions('{"error":1}'), isNull);
    });

    test('--scored fails where the version a package pins is not on pub.dev, '
        'with the fetcher injected', () async {
      final root = Directory.systemTemp.createTempSync('pub_check');
      addTearDown(() => root.deleteSync(recursive: true));
      File('${root.path}/packages/a/pubspec.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync('name: a\ndependencies:\n  b: ^0.2.0\n');
      File('${root.path}/packages/b/pubspec.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync('name: b\n');
      Future<int> check(String versions, List<String> log) => pubCheck(
        VerbContext(
          args: const ['--scored', 'packages/a'],
          env: const {},
          root: root.path,
          workingDirectory: root.path,
          log: log.add,
          start: (argv, {workingDirectory}) async => 0,
          locate: (name, {workingDirectory}) => null,
          collect: (argv, {workingDirectory, timeout}) async => (
            exitCode: 0,
            stdout: argv.first == 'curl'
                ? '{"versions":[$versions]}'
                : argv.contains('list')
                ? 'pana 0.23.19\n'
                : '',
            stderr: '',
          ),
        ),
        Cpus(allowed: parseCpuList('0-3'), siblings: (_) => null),
      );
      // b exists on pub.dev, but only at 0.1.0 and 0.1.5, ^0.2.0 asks for more
      final log = <String>[];
      expect(
        await check('{"version":"0.1.0"},{"version":"0.1.5"}', log),
        ExitCode.taskFailed,
      );
      expect(
        log,
        contains(startsWith('packages/a: not scored, it depends on b ^0.2.0')),
      );
      // a pre-release pinned and published is found
      File('${root.path}/packages/a/pubspec.yaml').writeAsStringSync(
        'name: a\ndependencies:\n  b: ^0.4.0-dev.1\n',
      );
      final pre = <String>[];
      await check('{"version":"0.4.0-dev.1"}', pre);
      expect(pre, contains('packages/a: pana'));
      File('${root.path}/packages/a/pubspec.yaml').writeAsStringSync(
        'name: a\ndependencies:\n  b: ^0.2.0\n',
      );
      // at the pinned version it goes on to pana, which here says nothing
      final both = <String>[];
      await check('{"version":"0.1.0"},{"version":"0.2.3"}', both);
      expect(both, contains('packages/a: pana'));
    });

    test('--scored fails a package pana cannot score, its dependencies of '
        'this repository not on pub.dev yet', () async {
      final root = Directory.systemTemp.createTempSync('pub_check');
      addTearDown(() => root.deleteSync(recursive: true));
      File('${root.path}/packages/a/pubspec.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync('name: a\ndependencies:\n  b: ^0.1.0\n');
      File('${root.path}/packages/b/pubspec.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync('name: b\n');
      Future<int> check(List<String> args, List<String> log) => pubCheck(
        VerbContext(
          args: args,
          env: const {},
          root: root.path,
          workingDirectory: root.path,
          log: log.add,
          start: (argv, {workingDirectory}) async => 0,
          locate: (name, {workingDirectory}) => null,
          collect: (argv, {workingDirectory, timeout}) async => (
            // pana activated; b not on pub.dev
            exitCode: argv.first == 'curl' ? 22 : 0,
            stdout: argv.contains('list') ? 'pana 0.23.19\n' : '',
            stderr: '',
          ),
        ),
        Cpus(allowed: parseCpuList('0-3'), siblings: (_) => null),
      );
      final log = <String>[];
      expect(await check(const ['packages/a'], log), ExitCode.success);
      expect(
        log,
        contains(startsWith('packages/a: not scored, it depends on b')),
      );
      final scored = <String>[];
      expect(
        await check(const ['--scored', 'packages/a'], scored),
        ExitCode.taskFailed,
      );
      expect(scored, contains('packages/a: --scored, and pana gave no score'));
    });

    test('a private package is failed, the rest still run', () async {
      final root = Directory.systemTemp.createTempSync('pub_check');
      addTearDown(() => root.deleteSync(recursive: true));
      File('${root.path}/packages/a/pubspec.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync('name: a\npublish_to: none\n');
      final ran = <List<String>>[];
      final log = <String>[];
      final code = await pubCheck(
        VerbContext(
          args: const ['packages/a'],
          env: const {},
          root: root.path,
          workingDirectory: root.path,
          log: log.add,
          start: (argv, {workingDirectory}) async => 0,
          locate: (name, {workingDirectory}) => null,
          collect: (argv, {workingDirectory, timeout}) async {
            ran.add(argv);
            return (exitCode: 0, stdout: '', stderr: '');
          },
        ),
        Cpus(allowed: parseCpuList('0-3'), siblings: (_) => null),
      );
      expect(code, ExitCode.taskFailed);
      expect(log, contains('packages/a: publish_to: none, so not publishable'));
      expect(ran, contains(equals(['dart', 'pub', 'publish', '--dry-run'])));
      expect(log.last, contains('pana skipped, not activated'));
    });
  });
  group('the release chain of xtask.yaml', () {
    // check-<name> needs [get, publish-<dependency>...]; the dependencies of
    // a package of this repository on the registry must be published
    // before its own check, reached through the needs of the others too.
    test('publishes every package after the ones it depends on', () {
      final yaml = File('xtask.yaml').readAsStringSync();
      final needs = <String, List<String>>{
        for (final m in RegExp(
          r'^  ((?:check|publish)-\w+):\n(?:    .*\n)*?    needs: \[(.*)\]',
          multiLine: true,
        ).allMatches(yaml))
          m[1]!: m[2]!.split(',').map((n) => n.trim()).toList(),
      };
      String task(String name, String kind) =>
          '$kind-${name == 'twk' ? 'twk' : name.substring('twk_'.length)}';
      Set<String> reached(String name, [Set<String>? seen]) {
        final out = seen ?? <String>{};
        for (final n in needs[name] ?? const <String>[]) {
          if (out.add(n)) {
            reached(n, out);
          }
        }
        return out;
      }

      final names = [
        for (final m
            in RegExp(
              r'^      - packages/(twk\w*)$',
              multiLine: true,
            ).allMatches(
              RegExp(
                r'^  pub-check:\n(?:.*\n)*?\n',
                multiLine: true,
              ).firstMatch(yaml)![0]!,
            ))
          m[1]!,
      ];
      expect(names, contains('twk_driver'));
      for (final name in names) {
        final pubspec = File('packages/$name/pubspec.yaml').readAsStringSync();
        final deps = repositoryDependencies(
          pubspec.split('dev_dependencies:').first,
          names.toSet(),
        );
        final before = reached(task(name, 'check'));
        expect(needs, contains(task(name, 'check')), reason: name);
        expect(needs[task(name, 'publish')], [task(name, 'check')]);
        for (final dep in deps) {
          expect(
            before,
            contains(task(dep, 'publish')),
            reason: '${task(name, 'check')} comes before $dep is published',
          );
        }
      }
    });
  });
}

/// pana's `--json` report with a documentation section of [docs] (its
/// Markdown, as JSON writes it) and one section holding the other points.
String _pana({required String docs}) {
  final granted = docs.contains('### [x]') ? 10 : 20;
  return '{"scores": {"grantedPoints": ${granted + 140}, "maxPoints": 160},\n'
      ' "report": {"sections": [\n'
      '  {"title": "Provide documentation", "grantedPoints": $granted,\n'
      '   "maxPoints": 20, "summary": ${_json(docs)}},\n'
      '  {"title": "Everything else", "grantedPoints": 140,\n'
      '   "maxPoints": 140, "summary": ""}]}}\n';
}

String _json(String text) =>
    '"${text.replaceAll('"', r'\"').replaceAll('\n', r'\n')}"';

/// The lines of a tool/bench.dart report against a baseline that
/// [judgeReport] reads.
String _report({
  String slower = 'none',
  String bytes = 'none',
  String noise = 'pinned to CPU 23 · sibling CPU 11 busy up to 0.4%',
  String? instructions,
  String? uncounted,
}) =>
    'twk_core frame benchmark · 200x60 · AOT · 5 rounds · Dart 3.13.5\n'
    '$noise · load 1.2 → 1.3\n'
    'before: HEAD · after: working tree\n'
    '\n'
    'slower by more than 5%: $slower\n'
    'more bytes per frame: $bytes\n'
    '${instructions == null ? '' : 'more instructions:u by more than 2%: '
              '$instructions\n'}'
    '${uncounted == null ? '' : 'instructions:u not counted: $uncounted\n'}';
