/// The tools of `twk mcp`: [appTools], which drive one twk app through
/// twk_driver's `Session` and answer with the screen after each action.
library;

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:twk/clock.dart' show Clock, SystemClock;
import 'package:twk/twk.dart' show Element, ElementFinder;
import 'package:twk_driver/twk_driver.dart';

import '../project.dart' show projectOf;
import 'jsonrpc.dart';

/// The tools that drive an app, sharing the one app they run: at most one
/// at a time.
List<McpTool> appTools({AppLauncher? launcher, Clock? clock}) {
  final host = AppHost(launcher ?? const AppLauncher(), clock: clock);
  return [
    _Tool(
      'start_app',
      'Starts a twk app in a pseudo-terminal and returns its first screen. '
          'The app runs on time the server moves: nothing in it fires until '
          'a tool moves the clock (press and type move it to the frame the '
          'input asked for, wait_for and elapse move it further). One app '
          'at a time; stop_app ends it.',
      {
        'program': _str("The app's main Dart file."),
        'arguments': {
          'type': 'array',
          'items': {'type': 'string'},
          'description': 'Arguments for the app.',
        },
        'width': _int('Columns of the terminal (80).'),
        'height': _int('Rows of the terminal (24).'),
      },
      required: ['program'],
      host.start,
    ),
    _Tool(
      'screen',
      'The screen as of the last frame, and where the app stands.',
      {},
      (_) => host.answer(),
    ),
    _Tool(
      'tree',
      "The app's widget tree as indented text: each node's type, id, key, "
          "size and properties. The ids are what a finder's `node` takes.",
      {
        'depth': _int(
          "Levels to show below the app's root; the whole tree when not "
          'given.',
        ),
      },
      host.tree,
    ),
    _Tool(
      'find',
      'The nodes a finder matches: type, id, key, text, and the cells it '
          'occupies on the screen.',
      {'finder': _finder},
      required: ['finder'],
      host.find,
    ),
    _Tool(
      'press',
      'Presses keys, as key bindings name them, apart by spaces '
          '("ctrl+s", "shift+tab", "g g", "enter"). Answers the screen of '
          'the frame that took the last key in. Pressing the key that quits '
          'ends the app: the answer says it exited and with which code.',
      {'keys': _str('The keys, e.g. "down down enter".')},
      required: ['keys'],
      (args) => host.act((s) => s.press(_text(args, 'keys'))),
    ),
    _Tool(
      'type',
      'Types text, as the characters in one write.',
      {'text': _str('The text.')},
      required: ['text'],
      (args) => host.act((s) => s.type(_text(args, 'text'))),
    ),
    _Tool(
      'tap',
      'Clicks the one node a finder matches, after checking that a click '
          'there reaches it: it fails saying what covers it, or that '
          'nothing there takes a click, rather than clicking nothing.',
      {'finder': _finder},
      required: ['finder'],
      (args) => host.act((s) => s.tap(_finderOf(args))),
    ),
    _Tool(
      'wait_for',
      "Moves the app's time on, timer to timer, until the screen has the "
          'text (or, with `absent`, no longer has it). It fails with the '
          'reason: "not within" the budget, with the timers that wait; or '
          '"never", at once, when the app is quiet and nothing will change '
          'the screen by itself (more waiting does not help). Real I/O (a '
          'socket, a file, a process) is invisible to the clock: pass '
          '`io_ms` to wait for it in real time.',
      {
        'text': _str('Text the screen is to have.'),
        'absent': _str('Text the screen is to no longer have.'),
        'budget_ms': _int("How far the app's time may move (10000)."),
        'io_ms': _int('Real milliseconds to wait for I/O in a quiet app.'),
      },
      host.waitFor,
    ),
    _Tool(
      'elapse',
      "Moves the app's time on by a span, firing the timers that fall in "
          'it, and answers the screen then.',
      {'ms': _int("Milliseconds of the app's time.")},
      required: ['ms'],
      host.elapse,
    ),
    _Tool(
      'hot_reload',
      "Reloads the app's sources and has it rebuild every widget, each "
          'State kept, as `twk run` does; answers the screen after. Fails '
          "with the compiler's reasons when the reload does.",
      {},
      (_) => host.hotReload(),
    ),
    _Tool(
      'logs',
      "The app's log records since the last call (or the start), one per "
          'line: time, level, message. Only the last 50 records are kept, so '
          'call often enough.',
      {},
      (_) async => host.logs(),
    ),
    _Tool(
      'stop_app',
      'Ends the app and reports what it left behind (the terminal not '
          'back in cooked mode, the alternate screen not left, the cursor '
          'hidden) when it had exited by itself.',
      {},
      (_) => host.stop(),
      onEnd: host.end,
    ),
  ];
}

int _intOf(JsonMap args, String name, int fallback) {
  final v = args[name];
  if (v == null) {
    return fallback;
  }
  if (v is int) {
    return v;
  }
  throw DriverError('"$name" is an integer');
}

String _text(JsonMap args, String name) {
  final v = args[name];
  if (v is String) {
    return v;
  }
  throw DriverError('"$name" is a string, and is needed');
}

/// A `node` of a finder is the app's to resolve: here it only has to
/// serialise back to the id the `tree` gave.
Element? _nodeId(int id) =>
    throw StateError('node $id is resolved by the app, not the server');

ElementFinder _finderOf(JsonMap args) {
  try {
    return ElementFinder.fromJson(args['finder'], nodeOf: _nodeId);
  } on FormatException catch (e) {
    throw DriverError('"finder": ${e.message}');
  }
}

JsonMap _str(String description) => {
  'type': 'string',
  'description': description,
};

JsonMap _int(String description) => {
  'type': 'integer',
  'description': description,
};

final JsonMap _finder = {
  'type': 'object',
  'description':
      'A finder, as JSON: {"text": "Save"} (a Text whose whole text is '
      'that), {"textContaining": "ave"}, {"textMatches": {"source": '
      '"Sa.e", "caseSensitive": true}}, {"type": "Button"}, {"key": '
      '{"value": "ok"}}, {"node": 42} (an id from tree or find), '
      '{"descendant": <finder>, "of": <finder>}, {"ancestor": <finder>, '
      '"of": <finder>}, and {"first": <finder>}, {"last": <finder>}, '
      '{"at": 2, "of": <finder>} to pick among several. A finder that '
      'matches none or more than one node fails.',
};

final class _Tool extends McpTool {
  _Tool(
    this.name,
    this.description,
    JsonMap properties,
    this._run, {
    List<String> required = const [],
    this.onEnd,
  }) : inputSchema = {
         'type': 'object',
         'properties': properties,
         if (required.isNotEmpty) 'required': required,
       };

  @override
  final String name;

  @override
  final String description;

  @override
  final JsonMap inputSchema;

  final Future<McpResult> Function(JsonMap args) _run;

  /// What the tool lets go of when the server ends.
  final Future<void> Function()? onEnd;

  @override
  Future<void> end() async => onEnd?.call();

  @override
  Future<McpResult> call(JsonMap arguments) async {
    try {
      return await _run(arguments);
    } on QuietApp catch (e) {
      // the driver's words are for a Dart caller: here the option is an
      // argument of the tool
      return McpResult.error(e.messageUsing('io_ms'));
    } on DriverError catch (e) {
      return McpResult.error(e.message);
    }
  }
}

/// How an app is started: a seam for a test's own ports.
class AppLauncher {
  /// The real one, or one over [spawner], the port that spawns the program
  /// (a test's own), where given.
  const AppLauncher({this.spawner});

  /// The port that spawns the program; the pseudo-terminal one where null.
  final ProcessPort? spawner;

  /// The session of [spec], its app's service given to [attached]: the
  /// extension calls and the VM's.
  ///
  /// [abandoned] is completed when the caller gives the launch up (the server
  /// ends while it is out): what the launch has spawned, or spawns after,
  /// is killed then, and the launch fails. The launch's future settles
  /// only after that kill has.
  Future<Session> start(
    ProcessSpec spec,
    void Function(AppClient app, VmQueries vm) attached,
    Completer<void> abandoned,
  ) async {
    final process = AbandonedWith(abandoned, inner: spawner);
    try {
      return await Session.start(
        spec,
        timeout: const Duration(seconds: 90),
        ports: SessionPorts(
          process: process,
          connect: (uri) async {
            final service = await VmAppClient.connect(uri);
            final client = await VmAppClient.attach(service, '$uri');
            attached(client, client);
            return client;
          },
        ),
      );
    } finally {
      // the launch is over: the kill of an abandoning to come is not its
      // business, and a kill that is under way is waited for
      await process.release();
    }
  }
}

/// A process port whose process is killed when [_abandoned] completes
/// before the launch is done with it: a launch slower than the server's
/// patience at its end leaves no program behind.
final class AbandonedWith implements ProcessPort {
  /// A port over [inner] (the real pseudo-terminal one where null).
  AbandonedWith(this._abandoned, {ProcessPort? inner})
    : _inner = inner ?? PtyProcessPort();

  /// Completed by whoever gives the launch up; read here by `isCompleted`,
  /// which is true the moment it is completed (a future's `then` is not
  /// run until a microtask later).
  final Completer<void> _abandoned;
  final ProcessPort _inner;
  var _killed = Future<void>.value();
  var _released = false;

  bool get _gone => !_released && _abandoned.isCompleted;

  /// Ends this port's part in the launch: the program is not killed by an
  /// abandoning after it (the shared signal of the server's end, which a
  /// later launch may raise), but is by one before it. Completes when the
  /// kill that came before is done, failed or not; at once where none did.
  Future<void> release() {
    if (_gone) {
      return _killed;
    }
    _released = true;
    return Future<void>.value();
  }

  @override
  Future<Launched> spawn(ProcessSpec spec) async {
    final launched = await _inner.spawn(spec);
    if (_gone) {
      await _kill(launched);
      throw const DriverError('the launch was abandoned');
    }
    _killed = _abandoned.future.then(
      (_) => _released ? null : _kill(launched),
    );
    return launched;
  }

  static Future<void> _kill(Launched launched) async {
    try {
      await launched.kill();
    } on Object {
      // gone already
    }
  }
}

/// The app the tools drive.
final class AppHost {
  /// A host that starts apps by [_launcher].
  ///
  /// The calls to the app that the session does not make are bound by the
  /// session's own patience ([Session.timeout]) on [clock].
  AppHost(this._launcher, {Clock? clock}) : _clock = clock ?? SystemClock();

  static const _endPatience = Duration(seconds: 10);

  /// How long the end waits for an abandoned launch's kill to be done.
  static const _killPatience = Duration(seconds: 3);

  final AppLauncher _launcher;
  final Clock _clock;
  Session? _session;

  /// Set when the server ends: a launch that completes after it stops its
  /// own app, nobody is left to stop it.
  var _ended = false;

  /// The launch that is out, done when its app is in [_session] or stopped.
  Future<void>? _launching;

  /// Completes when the end gives up waiting for [_launching].
  final _abandon = Completer<void>();
  AppClient? _app;
  VmQueries? _vm;
  var _given = 0;

  Session _open() =>
      _session ??
      (throw const DriverError('no app is running: start_app starts one'));

  /// Starts the app [args] name and answers its first screen.
  Future<McpResult> start(JsonMap args) async {
    if (_session != null) {
      throw const DriverError(
        'an app is running already: stop_app ends it first',
      );
    }
    final program = p.normalize(p.absolute(_text(args, 'program')));
    if (!File(program).existsSync()) {
      throw DriverError('no such file: $program');
    }
    final arguments = args['arguments'];
    if (arguments != null &&
        !(arguments is List && arguments.every((a) => a is String))) {
      throw const DriverError('"arguments" is a list of strings');
    }
    final project = projectOf(p.dirname(program));
    final width = _intOf(args, 'width', 80);
    final height = _intOf(args, 'height', 24);
    if (width <= 0 || height <= 0) {
      throw const DriverError('"width" and "height" must be positive integers');
    }
    final spec = ProcessSpec(
      program,
      arguments: [...?(arguments as List?)?.cast<String>()],
      workingDirectory: project,
      width: width,
      height: height,
    );
    final launched = Completer<void>();
    _launching = launched.future;
    try {
      final Session session;
      try {
        session = await _launcher.start(spec, (app, vm) {
          _app = app;
          _vm = vm;
        }, _abandon);
      } on Object {
        _forgetClient();
        rethrow;
      }
      if (_ended) {
        // the server ended while this launch was out: its end found no app
        _forgetClient();
        try {
          await session.close();
        } on Object {
          // gone, or going
        }
        throw const DriverError('the server ended while the app started');
      }
      _session = session;
      _given = 0;
    } finally {
      launched.complete();
      _launching = null;
    }
    return answer();
  }

  /// The log records since the last call: the session's tail of the
  /// app's `twk.log` events (the last 50), less what the last call gave. A
  /// call that comes after more than that many new records has lost the
  /// oldest.
  McpResult logs() {
    final session = _open();
    final tail = session.log;
    final count = session.logCount;
    // the records are numbered: what is new is what came after the count
    // of the last call, the newest the tail still holds if more came
    final newer = count - _given;
    final fresh = tail.sublist(
      newer >= tail.length ? 0 : tail.length - (newer < 0 ? 0 : newer),
    );
    _given = count;
    return McpResult(fresh.isEmpty ? 'no log records' : fresh.join('\n'));
  }

  /// Ends the app and reports what it left behind.
  Future<McpResult> stop() async {
    final session = _open();
    final CloseReport report;
    try {
      report = await session.close();
    } finally {
      // a close that threw leaves nothing to stop again
      _forget();
    }
    final problems = report.problems.isEmpty
        ? ''
        : '\nleft behind: ${report.problems.join('; ')}';
    return McpResult(
      report.exitedByItself
          ? 'the app had exited (${report.exitCode})$problems'
          : 'the app was stopped',
    );
  }

  /// Ends the app that is running when the server ends, and says nothing.
  ///
  /// A launch that is out is waited for, to stop its app, for [_endPatience];
  /// one still out then is abandoned: the program it spawned is killed.
  Future<void> end() async {
    _ended = true;
    final launching = _launching;
    if (launching != null) {
      await _waitFor(launching, _endPatience);
      if (_launching != null) {
        // the launch outlasts the patience: its program is killed, not
        // left to run with nobody to stop it; the kill is waited for
        if (!_abandon.isCompleted) {
          _abandon.complete();
        }
        await _waitFor(launching, _killPatience);
      }
    }
    if (_session != null) {
      try {
        await stop();
      } on Object {
        // gone, or going: nothing is left to stop
      }
    }
  }

  /// Returns when [what] is done or [patience] has passed, as [_clock]
  /// counts it.
  Future<void> _waitFor(Future<void> what, Duration patience) async {
    final over = Completer<void>();
    final timer = _clock.timer(patience, over.complete);
    try {
      await Future.any([what, over.future]);
    } finally {
      timer.cancel();
    }
  }

  void _forget() {
    _session = null;
    _forgetClient();
  }

  void _forgetClient() {
    _app = null;
    _vm = null;
  }

  /// [call], or its failure after the session's patience: an app whose
  /// event loop is blocked while its service stays open would hold every
  /// later request, stop_app among them, as the tools are served one at a
  /// time. A call that answers late is let go.
  Future<T> _bounded<T>(Session session, String what, Future<T> call) {
    final done = Completer<T>();
    // the call is let go, not cancelled: a reload may still land
    final late = what == 'reloadSources'
        ? '; the reload may still take effect, stop_app to be sure'
        : '';
    final timer = _clock.timer(session.timeout, () {
      if (!done.isCompleted) {
        done.completeError(
          DriverError(
            'no answer to $what within ${session.timeout}; the app has '
            'not answered (is its event loop blocked?): stop_app ends it'
            '$late',
          ),
        );
      }
    });
    unawaited(
      call.then(
        (v) {
          if (!done.isCompleted) {
            done.complete(v);
          }
        },
        onError: (Object e, StackTrace st) {
          if (!done.isCompleted) {
            done.completeError(e, st);
          }
        },
      ),
    );
    return done.future.whenComplete(timer.cancel);
  }

  /// The screen of [step], and the line that says where the app stands.
  Future<McpResult> _after(DriverStep step) =>
      _report(step.frame, step.screen, step.exit);

  Future<McpResult> _report(int frame, String text, ExitResult? exit) async {
    final session = _open();
    final screen = StringBuffer(text.trimRight());
    if (exit != null) {
      return McpResult(
        '$screen\n--\n${exit.message}; the screen is its last. '
        'stop_app reports what it left behind.',
      );
    }
    final status = await session.clock.status();
    return McpResult('$screen\n--\n${_line(frame, status)}');
  }

  static String _line(int frame, ClockStatus status) {
    final quiet = status.quiet;
    final String state;
    if (quiet == null) {
      state = 'not driven';
    } else if (quiet) {
      state =
          'quiet (no timer, no frame asked for; it will not change by '
          'itself)';
    } else {
      final next = status.nextDue;
      state = next == null
          ? 'not quiet (work in flight)'
          : 'not quiet (next timer in '
                '${((next - status.time) / 1e6).toStringAsFixed(3)} s)';
    }
    return 'frame $frame, input read ${status.inputRead} bytes, $state';
  }

  /// The screen now, and where the app stands.
  Future<McpResult> answer() async {
    final session = _open();
    if (session.ended) {
      final exit = await session.exitCode;
      return McpResult(
        '${session.screenText.trimRight()}\n--\nthe app exited ($exit)',
      );
    }
    return _report(session.frame, session.screenText, null);
  }

  /// Runs [action] on the session and answers the screen after it.
  Future<McpResult> act(
    Future<DriverStep> Function(Session session) action,
  ) async {
    final session = _open();
    return _after(await action(session));
  }

  /// Moves the app's time until the screen is as [args] say.
  Future<McpResult> waitFor(JsonMap args) async {
    final session = _open();
    final text = args['text'];
    final absent = args['absent'];
    if ((text is String) == (absent is String)) {
      throw const DriverError('wait_for takes "text" or "absent", one');
    }
    final budgetMs = _intOf(args, 'budget_ms', 10000);
    if (budgetMs < 0) {
      throw const DriverError('"budget_ms" must not be negative');
    }
    final io = args['io_ms'];
    final ioMs = io == null ? null : _intOf(args, 'io_ms', 0);
    if (ioMs != null && ioMs < 0) {
      throw const DriverError('"io_ms" must not be negative');
    }
    final step = await session.waitFor(
      text is String
          ? (screen) => screen.contains(text)
          : (screen) => !screen.contains(absent! as String),
      budget: Duration(milliseconds: budgetMs),
      io: ioMs == null ? null : Duration(milliseconds: ioMs),
      what: text is String ? 'screen with "$text"' : 'screen without "$absent"',
      near: text is String ? text : null,
    );
    return _after(step);
  }

  /// Moves the app's time on by [args]'s `ms`.
  Future<McpResult> elapse(JsonMap args) async {
    final session = _open();
    final ms = _intOf(args, 'ms', -1);
    if (ms < 0) {
      throw const DriverError('"ms" is a number of milliseconds, not negative');
    }
    if (!session.driven) {
      throw const DriverError("the app does not run on the server's time");
    }
    final status = await session.clock.advance(Duration(milliseconds: ms));
    return _after(await _caughtUp(session, status.frame));
  }

  /// The step of the app once it has run [frame], as the server has seen it.
  Future<DriverStep> _caughtUp(Session session, int frame) => session.waitFor(
    (_) => session.frame >= frame,
    what: 'frame $frame',
    budget: const Duration(seconds: 1),
  );

  /// Reloads the app's sources and has it reassemble.
  Future<McpResult> hotReload() async {
    final session = _open();
    final app = _app!;
    final vm = _vm!;
    final before = session.frame;
    final report = await _bounded(
      session,
      'reloadSources',
      vm.vm('reloadSources'),
    );
    if (report['success'] != true) {
      final notices = report['notices'];
      final reasons = [
        if (notices is List)
          for (final n in notices)
            if (n is Map && n['message'] is String) n['message'] as String,
      ].join('\n');
      throw DriverError(
        'hot reload failed${reasons.isEmpty ? '' : ':\n$reasons'}',
      );
    }
    final answer = await _bounded(
      session,
      'reassemble',
      app.call('reassemble'),
    );
    final frame = answer['frame'] as int? ?? before;
    final due = answer['frameDue'] as int?;
    var step = await _caughtUp(session, frame);
    if (due != null && session.driven) {
      final status = await session.clock.advanceTo(due);
      step = await _caughtUp(session, status.frame);
    }
    final details = report['details'];
    final loaded = details is Map ? details['loadedLibraryCount'] : null;
    final result = await _after(step);
    return McpResult(
      'hot reload: ${loaded ?? '?'} libraries loaded\n${result.text}',
    );
  }

  /// The nodes the finder of [args] matches.
  Future<McpResult> find(JsonMap args) async {
    final session = _open();
    final found = await session.find(_finderOf(args));
    if (found.isEmpty) {
      return const McpResult('no node matches');
    }
    return McpResult(
      [
        '${found.length} ${found.length == 1 ? 'node' : 'nodes'}:',
        for (final f in found) _described(f),
      ].join('\n'),
    );
  }

  static String _described(FoundNode f) {
    final cells = f.rect == null ? 'not laid out' : 'cells ${f.rect}';
    return '${f.describe}, $cells${f.shown == null ? ', not shown' : ''}';
  }

  /// The widget tree, to the depth of [args].
  Future<McpResult> tree(JsonMap args) async {
    final session = _open();
    final depth = args['depth'];
    if (depth != null && (depth is! int || depth < 0)) {
      throw const DriverError('"depth" is a number of levels, not negative');
    }
    return McpResult(
      treeText(
        await _bounded(session, 'tree', _app!.call('tree')),
        depth: depth as int?,
      ),
    );
  }
}
