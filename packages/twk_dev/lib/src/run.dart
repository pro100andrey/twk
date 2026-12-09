/// `twk run`: [RunCommand], and [HotRunner], which runs an app with hot
/// reload.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;
import 'package:twk/twk.dart' show DebugAids;
import 'package:twk_core/twk_core.dart' show LocalAddress;
import 'package:twk_driver/twk_driver.dart';
import 'package:vm_service/utils.dart';
import 'package:vm_service/vm_service.dart';

import 'completion.dart';
import 'project.dart';

/// `twk run`: runs an app with hot reload ([HotRunner]) in this terminal,
/// which the app has to itself.
final class RunCommand extends Command<int> with Completes {
  /// `twk run`; [started] is given the runner of each run of the command
  /// before it starts the app.
  RunCommand({this.started});

  /// What is given the [HotRunner] of a run before it starts the app: what
  /// watches it, as a test waits for [HotRunner.reloadsHeld]. Null, nothing
  /// is.
  final void Function(HotRunner runner)? started;

  // what follows the file is the app's
  @override
  final argParser = ArgParser(allowTrailingOptions: false)
    ..addFlag(
      'asserts',
      defaultsTo: true,
      help:
          'Run the app with asserts on (--enable-asserts), for the '
          "framework's checks and overflow warnings. --no-asserts runs it "
          'as it ships, for measuring; the app then logs a line saying '
          'asserts are off.',
    )
    ..addFlag(
      'watch-deps',
      defaultsTo: true,
      help:
          'Reload on a change in the lib/ of the path dependencies and '
          'workspace members of the package too (the pub cache excluded). '
          '--no-watch-deps watches the package and the file only.',
    )
    ..addMultiOption(
      'debug',
      valueHelp: 'aids',
      help:
          "Turn on twk's debug aids, added to the TWK_DEBUG the app is run "
          'with (the debug keys are always on): ${DebugAids.known.join(', ')}.',
    )
    ..addFlag(
      'screen-reader',
      negatable: false,
      help: 'Run the app in its screen-reader mode (TWK_SCREEN_READER=1).',
    )
    ..addFlag(
      'plain',
      negatable: false,
      help:
          'Run the app writing plain text, with no escape sequences '
          '(TWK_PLAIN=1).',
    );

  @override
  Positionals get positionals => const Positionals.files(glob: '*.dart');

  @override
  String get name => 'run';

  @override
  String get invocation => 'twk run <file> [<arguments>...]';

  @override
  String get description =>
      'Run an app with hot reload, in this terminal.\n\n'
      'Starts the app in <file> with the VM service, the arguments after '
      'it its own, and leaves it this terminal. Watches the lib/ of the '
      'package <file> is in, of its path dependencies and <file>: when a '
      '.dart file changes, reloads '
      'the sources and has the app rebuild every widget, each State kept. '
      'In the app Ctrl+G h reloads and Ctrl+G H restarts it; what a reload '
      "did goes to the app's log, its console opening when it failed. "
      "Ends when the app does, with the app's exit code. While the app "
      'runs, the address of its VM service is in the .dart_tool/twk/run '
      'of the project of the current directory, where `twk inspect` finds '
      'it.';

  @override
  Future<int> run() async {
    final rest = argResults!.rest;
    if (rest.isEmpty) {
      usageException('No file to run.');
    }
    final debug = argResults!.multiOption('debug');
    final unknown = [
      for (final aid in debug)
        if (!DebugAids.known.contains(aid)) aid,
    ];
    if (unknown.isNotEmpty) {
      usageException(
        'Unknown debug aid ${unknown.join(', ')}: --debug takes '
        '${DebugAids.known.join(', ')}.',
      );
    }
    final file = rest.first;
    if (!File(file).existsSync()) {
      stderr.writeln('twk run: no file $file');
      return 1;
    }
    final runner = HotRunner(
      file,
      rest.sublist(1),
      asserts: argResults!.flag('asserts'),
      debug: debug,
      screenReader: argResults!.flag('screen-reader'),
      plain: argResults!.flag('plain'),
      watchDeps: argResults!.flag('watch-deps'),
    );
    started?.call(runner);
    return runner.run();
  }
}

/// Runs the app in [entry] with [arguments] in a process of its own, with
/// the VM service on, and hot reloads it until it ends.
///
/// The app has the terminal: its stdin, stdout and stderr are this
/// process's, which writes nothing to them while the app runs. What it
/// says goes to the app's log instead (`ext.twk.log`): an error opens the
/// app's console. The app's debug keys are on (`TWK_DEBUG=keys`), and
/// its asserts, unless [asserts] is false.
///
/// When a `.dart` file in the `lib/` of the package [entry] is in, or of a
/// path dependency or workspace member of it ([watchDeps]), or
/// [entry] itself, changes ([debounce] after the last change), or the app
/// asks for it (Ctrl+G h, the event `twk.reload`), the sources are
/// reloaded (`reloadSources`) and the app rebuilds and repaints all of
/// itself (`ext.twk.reassemble`), its states kept. Code that a reload can't
/// change — `main`, what ran already — takes a restart: Ctrl+G H (the
/// event `twk.restart`) ends the app (SIGTERM, which has it put the
/// terminal back, then SIGKILL after [patience]) and starts it again.
///
/// The WebSocket address of the VM service of the app running is in
/// [serviceFile], a line, for `twk inspect`; the file goes once the last
/// app has ended, unless another `twk run` wrote it since.
final class HotRunner {
  /// A runner of the app whose `main` is in the file [entry], given
  /// [arguments].
  HotRunner(
    String entry,
    this.arguments, {
    this.asserts = true,
    this.debug = const [],
    this.screenReader = false,
    this.plain = false,
    this.watchDeps = true,
  }) : entry = p.normalize(p.absolute(entry)),
       package = projectOf(p.dirname(entry)),
       serviceFile = serviceFileOf(projectOf(null)),
       _deps = watchDeps ? pathDependencyLibs(projectOf(p.dirname(entry))) : {};

  /// The file of the app's `main`, absolute.
  final String entry;

  /// The app's command line arguments.
  final List<String> arguments;

  /// Whether the app runs with asserts on (`--enable-asserts`), which the
  /// framework's checks and overflow warnings need.
  final bool asserts;

  /// The debug aids asked for, added to the `TWK_DEBUG` of this process's
  /// environment and to `keys`.
  final List<String> debug;

  /// Whether the app runs in its screen-reader mode (`TWK_SCREEN_READER=1`).
  final bool screenReader;

  /// Whether the app writes plain text (`TWK_PLAIN=1`).
  final bool plain;

  /// Whether the `lib/` of the path dependencies and workspace members of
  /// the package are watched too ([pathDependencyLibs]).
  final bool watchDeps;

  // the lib/ directories watched besides the package's, by package name
  final Map<String, String> _deps;

  /// The `lib/` directories of the path dependencies watched besides the
  /// package's own, by package name: none with [watchDeps] false.
  Map<String, String> get watchedDependencies => Map.unmodifiable(_deps);

  /// The directory of the package [entry] is in.
  final String package;

  /// Where the address of the app's VM service is while it runs:
  /// [serviceFileOf] the project of the current directory.
  final String serviceFile;

  // the address written to the service file, until it is removed
  String? _published;

  // the write of the service file, while it is out
  Future<void>? _publishing;

  /// How long after the last change of a file the sources are reloaded.
  static const debounce = Duration(milliseconds: 100);

  /// How long an app is given to end before it is killed.
  static const patience = Duration(seconds: 5);

  /// How often the VM's service info is looked for while the app starts.
  static const _poll = Duration(milliseconds: 50);

  // the app running, null between two
  _App? _app;

  // the app is to be restarted
  var _restart = Completer<void>();

  // the exit code this process ends with once the app ended: 128 and the
  // signal that stops it
  int? _stopping;

  Timer? _debounced;

  // a reload runs; another one is wanted after it
  var _reloading = false;
  var _again = false;

  // a reload was asked for while no app had a binding to take it: the
  // next one to register the binding's extensions gets it, since what
  // changed may be newer than the sources it was compiled from
  var _pending = false;

  /// An event each time a reload was asked for — a file changed
  /// ([debounce] after the last change), or the app asked — while no app
  /// had a binding to take it: the reload is held for the next app whose
  /// binding registers its extensions, since what changed may be newer
  /// than the sources that app was compiled from. For what has to know
  /// that a change was seen before an app could take it, as a test does;
  /// closed once [run] has ended.
  Stream<void> get reloadsHeld => _held.stream;
  final _held = StreamController<void>.broadcast();

  /// The pid of the app running, or starting: null before the first and
  /// between two. For what has to know which process the app is, as a
  /// test that checks it ended does.
  int? get appPid => _app?.process.pid;

  /// Runs the app, starting it again when asked, until it ends, this
  /// process is stopped or [stop] is called; returns the app's exit code,
  /// or 128 and the number of the signal that stopped this process (143,
  /// SIGTERM's, after [stop]). Called again, returns what the first call
  /// does.
  Future<int> run() => _ran ??= _run();
  Future<int>? _ran;

  /// Ends the app this runs, or is starting, as SIGTERM sent to this
  /// process does — SIGTERM to the app, then SIGKILL after [patience] —
  /// and completes once [run] has ended, the app with it. Before [run],
  /// [run] then starts no app and returns 143.
  ///
  /// It ends the process this runner started for the app, through its
  /// [Process], and nothing else: a test's tear-down calls it to leave no
  /// app running, however the test ended.
  Future<void> stop() async {
    _stop(128 + 15);
    await _ran;
  }

  Future<int> _run() async {
    final temp = await Directory.systemTemp.createTemp('twk_run_');
    final info = File(p.join(temp.path, 'service.json'));
    final watches = _watch();
    final signals = [
      for (final (signal, number) in [
        (ProcessSignal.sigint, 2),
        if (!Platform.isWindows) ...[
          (ProcessSignal.sighup, 1),
          (ProcessSignal.sigterm, 15),
        ],
      ])
        signal.watch().listen((_) => _stop(128 + number)),
    ];
    try {
      while (_stopping == null) {
        final app = _app = await _start(info);
        if (_stopping != null) {
          // stopped while it started, when there was no app to end
          unawaited(_end(app.process));
        }
        final restart = _restart = Completer<void>();
        final code = await Future.any<int?>([
          app.process.exitCode,
          restart.future.then((_) => null),
        ]);
        if (restart.isCompleted) {
          await _end(app.process);
        }
        _app = null;
        await app.close();
        if (code != null && !restart.isCompleted) {
          // a signal that ended the app as a shell gives it
          return _stopping ?? (code < 0 ? 128 - code : code);
        }
      }
      return _stopping!;
    } finally {
      _debounced?.cancel();
      for (final s in [...watches, ...signals]) {
        await s.cancel();
      }
      await _unpublish();
      await temp.delete(recursive: true);
      await _held.close();
    }
  }

  /// Starts the app, its VM service's address going to [info], and
  /// connects to the service in the background.
  Future<_App> _start(File info) async {
    if (info.existsSync()) {
      info.deleteSync();
    }
    final aids = {
      ...(Platform.environment['TWK_DEBUG'] ?? '').split(','),
      ...debug,
      'keys',
    }..remove('');
    final process = await Process.start(
      _dart,
      [
        'run',
        if (asserts) '--enable-asserts',
        '--enable-vm-service=0',
        '--no-serve-devtools',
        // no word of the service on the app's terminal
        '-DSILENT_VM_SERVICE=true',
        '--write-service-info=${info.uri}',
        entry,
        ...arguments,
      ],
      mode: ProcessStartMode.inheritStdio,
      environment: {
        'TWK_DEBUG': aids.join(','),
        if (screenReader) 'TWK_SCREEN_READER': '1',
        if (plain) 'TWK_PLAIN': '1',
      },
    );
    final app = _App(process);
    unawaited(_connect(app, info));
    return app;
  }

  /// The `dart` command this one runs on, or the one on the PATH.
  static String get _dart {
    final vm = Platform.resolvedExecutable;
    return p.basenameWithoutExtension(vm) == 'dart' ? vm : 'dart';
  }

  /// Connects to [app]'s VM service once it says where it listens in
  /// [info], and listens for the service extensions its isolates register
  /// and the events it posts.
  Future<void> _connect(_App app, File info) async {
    Uri? uri;
    while (uri == null && !app.ended) {
      try {
        final json =
            jsonDecode(info.readAsStringSync()) as Map<String, Object?>;
        uri = Uri.parse(json['uri']! as String);
      } on Object {
        // not written yet, or not all of it
        await Future<void>.delayed(_poll);
      }
    }
    if (uri == null) {
      return;
    }
    try {
      // the address twk inspect connects to, as VmAppClient.connect makes
      // it; the app runs on, and is reloaded, without it
      await _publish('${convertToWebSocketUrl(serviceProtocolUrl: uri)}');
    } on Object catch (e) {
      app.unpublished = '$e';
    }
    try {
      final service = app.service = await VmAppClient.connect(uri)
        ..onExtensionEvent.listen((event) {
          switch (event.extensionKind) {
            case 'twk.reload':
              unawaited(_reload());
            case 'twk.restart' when !_restart.isCompleted:
              _restart.complete();
          }
        });
      await service.streamListen(EventStreams.kExtension);
      // for as long as the service is there
      await watchExtensions(service, (id, rpc) => _added(app, id, rpc));
    } on Object {
      // the app ended meanwhile
    }
  }

  /// Writes [address] to [serviceFile], whole or not at all. The address
  /// carries the VM service's auth code, which lets whoever has it
  /// evaluate code in the app: the file is readable by its owner only
  /// (mode 0600, in a directory of 0700 where this made it; on Windows the
  /// directory's permissions apply), private before the address goes in.
  /// Nothing is written once this runner stops; one write at a time, in
  /// order. Where it fails, an address an earlier app published is
  /// removed: it is of an app that is gone.
  Future<void> _publish(String address) {
    if (_stopping != null) {
      return Future<void>.value();
    }
    final before = _publishing;
    return _publishing = () async {
      try {
        await before;
      } on Object {
        // said by the call that waited for it
      }
      if (_stopping != null) {
        return;
      }
      try {
        await writeServiceFile(serviceFile, address);
      } on Object {
        _removeIfOurs();
        rethrow;
      }
      _published = address;
    }();
  }

  /// Removes [serviceFile] if it has the address written last, once a
  /// write that is out has landed (or failed).
  Future<void> _unpublish() async {
    try {
      await _publishing;
    } on Object {
      // not written
    }
    _removeIfOurs();
  }

  /// Removes [serviceFile] if it has the address written last, which is
  /// then forgotten.
  void _removeIfOurs() {
    final address = _published;
    _published = null;
    final file = File(serviceFile);
    try {
      if (address != null && file.readAsStringSync().trim() == address) {
        file.deleteSync();
      }
    } on Object {
      // gone already, or not ours (not even text)
    }
  }

  /// The isolate [id] of [app] registered the service extension [rpc]:
  /// the binding's isolate is the one reloaded, and is told what this
  /// does.
  void _added(_App app, String id, String rpc) {
    switch (rpc) {
      case 'ext.twk.reassemble':
        app.isolate = id;
        if (_pending) {
          _pending = false;
          unawaited(_reload());
        }
      case 'ext.twk.log':
        final deps = _deps.isEmpty
            ? ''
            : ', and the lib/ of the path dependencies ${_deps.keys.join(', ')}';
        unawaited(
          app.log(
            'hot reload: watching ${_shown(p.join(package, 'lib'))} and '
            '${_shown(entry)}$deps; Ctrl+G h reloads, Ctrl+G H restarts',
          ),
        );
        final unpublished = app.unpublished;
        if (unpublished != null) {
          unawaited(
            app.log(
              'twk inspect can not find this app: '
              '${_shown(serviceFile)} not written ($unpublished)',
              level: 'warning',
            ),
          );
        }
    }
  }

  /// [path] relative to the current directory when it is in it.
  static String _shown(String path) =>
      p.isWithin(p.current, path) ? p.relative(path) : path;

  /// Watches the `lib/` of [package] and of its path dependencies, and
  /// [entry]: a change of a `.dart` file reloads the sources [debounce]
  /// after the last one.
  List<StreamSubscription<FileSystemEvent>> _watch() {
    final lib = Directory(p.join(package, 'lib'));
    bool dart(String path) => path.endsWith('.dart');
    bool isEntry(String path) => p.equals(path, entry);
    return [
      for (final dir in [if (lib.existsSync()) lib.path, ..._deps.values])
        _watching(dir, recursive: true, (e) {
          if (dart(e.path) || dart(_destination(e))) {
            _changed();
          }
        }),
      if (!lib.existsSync() || !p.isWithin(lib.path, entry))
        _watching(p.dirname(entry), (e) {
          if (isEntry(e.path) || isEntry(_destination(e))) {
            _changed();
          }
        }),
    ];
  }

  /// Watches [dir], giving each event to [onEvent]. A directory that goes
  /// while the app runs (a branch switch, `git clean`) ends the watch of
  /// that one directory, as an error or as the end of its stream, said once
  /// in the app's log, not the session. It is not watched again when it
  /// comes back (that would take a watch of its parent for each one): the
  /// log line says so.
  StreamSubscription<FileSystemEvent> _watching(
    String dir,
    void Function(FileSystemEvent) onEvent, {
    bool recursive = false,
  }) {
    late final StreamSubscription<FileSystemEvent> sub;
    var said = false;
    void gone(String why) {
      if (said) {
        return;
      }
      said = true;
      unawaited(sub.cancel());
      _warn(
        'hot reload: no longer watching ${_shown(dir)} ($why); restart '
        'twk run to watch it again',
      );
    }

    return sub = Directory(dir)
        .watch(recursive: recursive)
        .listen(
          onEvent,
          onError: (Object error) => gone('$error'),
          onDone: () => gone('the directory is gone'),
        );
  }

  /// [text] in the app's log as a warning, when there is an app and its
  /// connection takes it.
  void _warn(String text) {
    final app = _app;
    if (app == null) {
      return;
    }
    unawaited(() async {
      try {
        await app.log(text, level: 'warning');
      } on Object {
        // the connection is closed: the app is going
      }
    }());
  }

  static String _destination(FileSystemEvent e) =>
      e is FileSystemMoveEvent ? e.destination ?? '' : '';

  void _changed() {
    _debounced?.cancel();
    _debounced = Timer(debounce, () => unawaited(_reload()));
  }

  /// Reloads the sources of the app, one reload at a time: one asked for
  /// meanwhile runs after it.
  Future<void> _reload() async {
    if (_reloading) {
      _again = true;
      return;
    }
    _reloading = true;
    try {
      do {
        _again = false;
        await _reloadOnce();
      } while (_again);
    } finally {
      _reloading = false;
    }
  }

  Future<void> _reloadOnce() async {
    final app = _app;
    final service = app?.service;
    final isolate = app?.isolate;
    if (app == null || service == null || isolate == null) {
      _pending = true;
      if (!_held.isClosed) {
        _held.add(null);
      }
      return;
    }
    final time = Stopwatch()..start();
    try {
      final report = await service.reloadSources(isolate);
      if (report.success != true) {
        await app.log(
          'hot reload failed',
          level: 'error',
          error: _reasons(report),
        );
        return;
      }
      await service.callServiceExtension(
        'ext.twk.reassemble',
        isolateId: isolate,
      );
      final details = report.json?['details'];
      final loaded = details is Map ? details['loadedLibraryCount'] : null;
      await app.log(
        'hot reload: ${loaded == 1 ? '1 library' : '$loaded libraries'} '
        'in ${time.elapsedMilliseconds} ms',
      );
    } on Object {
      // the app went away meanwhile
    }
  }

  /// Why the reload [report] failed: the messages of its notices, the
  /// compiler's errors.
  static String _reasons(ReloadReport report) {
    final notices = report.json?['notices'];
    return [
      if (notices is List)
        for (final notice in notices)
          if (notice is Map && notice['message'] is String)
            notice['message'] as String,
    ].join('\n');
  }

  /// Stops this process with [code] once the app has ended.
  void _stop(int code) {
    _stopping ??= code;
    final app = _app;
    if (app != null) {
      unawaited(_end(app.process));
    }
  }

  /// Ends [process]: SIGTERM, then SIGKILL after [patience].
  static Future<void> _end(Process process) async {
    process.kill();
    try {
      await process.exitCode.timeout(patience);
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      await process.exitCode;
    }
  }
}

/// An app [HotRunner] started, and its VM service once connected.
final class _App {
  _App(this.process) {
    unawaited(process.exitCode.then((_) => ended = true));
  }

  final Process process;

  var ended = false;

  /// Why its address could not be written to the service file, said in
  /// its log; null where it was.
  String? unpublished;

  VmService? service;

  /// The isolate of the binding, which registered its service extensions
  /// (`ext.twk.*`), once it did: the one reloaded.
  String? isolate;

  /// Adds the record [message] to the app's log, at [level], with [error].
  Future<void> log(
    String message, {
    String level = 'info',
    String? error,
  }) async {
    try {
      await service!.callServiceExtension(
        'ext.twk.log',
        isolateId: isolate,
        args: {'message': message, 'level': level, 'error': ?error},
      );
    } on Object {
      // the app went away
    }
  }

  Future<void> close() async {
    ended = true;
    await service?.dispose();
  }
}

/// Writes [address] to [serviceFile] whole or not at all, private to its
/// owner before the address goes in ([LocalAddress.writePrivate]).
Future<void> writeServiceFile(String serviceFile, String address) =>
    LocalAddress.writePrivate(serviceFile, '$address\n');

/// The file `twk run` writes the address of its app's VM service to, for
/// `twk inspect`: `run` in the `.dart_tool/twk` of [project]
/// ([LocalAddress.directoryOf]).
String serviceFileOf(String project) => LocalAddress.fileOf('run', project);
