import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'worker_pool.dart' show WorkerError;

/// Whether this platform has isolates to spawn.
const hasIsolates = true;

/// [bytes] handed to another isolate without a copy of them in the
/// message: `TransferableTypedData`.
Object packBytes(Uint8List bytes) => TransferableTypedData.fromList([bytes]);

/// The bytes [packed] holds ([packBytes]); takes them out of it, once.
Uint8List unpackBytes(Object packed) =>
    (packed as TransferableTypedData).materialize().asUint8List();

/// Whether the code runs in a worker spawned by [spawnLane], which may
/// keep what it made for the next job.
var inWorker = false;

/// One worker: an isolate that runs a task at a time.
abstract interface class WorkerLane {
  /// Runs [task] with [arg] and gives its result; fails with a
  /// [WorkerError] where the task threw, a [StateError] where the lane
  /// closes first.
  Future<Object?> run(Function task, Object? arg);

  /// Kills the isolate; completes when it has exited.
  Future<void> close();

  /// Completes when the isolate has exited, however.
  Future<void> get exited;
}

/// Spawns a worker isolate (in the root zone, so that a test's fake zone
/// holds none of its ports).
WorkerLane spawnLane() => _IsolateLane();

final class _IsolateLane implements WorkerLane {
  _IsolateLane() {
    Zone.root.run(_start);
  }

  final _replies = ReceivePort();
  final _exitPort = ReceivePort();
  final _ready = Completer<SendPort>();
  final _exited = Completer<void>();
  final _pending = <int, Completer<Object?>>{};
  Isolate? _isolate;
  var _next = 0;
  var _closed = false;

  void _start() {
    final init = ReceivePort();
    unawaited(
      init.first.then((port) {
        init.close();
        _ready.complete(port as SendPort);
      }),
    );
    _replies.listen(_onReply);
    _exitPort.listen((_) {
      _exitPort.close();
      _replies.close();
      for (final c in _pending.values) {
        if (!c.isCompleted) {
          c.completeError(StateError('The worker exited'));
        }
      }
      _pending.clear();
      if (!_exited.isCompleted) {
        _exited.complete();
      }
    });
    unawaited(
      Isolate.spawn(
        _entry,
        (init.sendPort, _replies.sendPort),
        onExit: _exitPort.sendPort,
        errorsAreFatal: false,
        debugName: 'twk_rich image worker',
      ).then((isolate) {
        _isolate = isolate;
        if (_closed) {
          isolate.kill(priority: Isolate.immediate);
        }
      }),
    );
  }

  void _onReply(Object? message) {
    final m = message! as List<Object?>;
    final c = _pending.remove(m[0]! as int);
    if (c == null) {
      return;
    }
    if (m[1]! as bool) {
      c.complete(m[2]);
    } else {
      c.completeError(WorkerError(m[2]! as String, m[3]! as String));
    }
  }

  @override
  Future<Object?> run(Function task, Object? arg) {
    if (_closed) {
      return Future<Object?>.error(StateError('The worker is closed'));
    }
    final id = _next++;
    final done = _pending[id] = Completer<Object?>();
    unawaited(
      _ready.future.then((port) {
        if (!_closed) {
          port.send([id, task, arg]);
        }
      }),
    );
    return done.future;
  }

  @override
  Future<void> close() {
    if (!_closed) {
      _closed = true;
      // not spawned yet: killed as soon as it is (see _start)
      _isolate?.kill(priority: Isolate.immediate);
    }
    return _exited.future;
  }

  @override
  Future<void> get exited => _exited.future;
}

void _entry((SendPort, SendPort) ports) {
  inWorker = true;
  final (init, replies) = ports;
  final commands = ReceivePort();
  init.send(commands.sendPort);
  commands.listen((message) {
    final m = message! as List<Object?>;
    final id = m[0]! as int;
    try {
      final result = Function.apply(m[1]! as Function, [m[2]]);
      replies.send([id, true, result]);
    } on Object catch (e, s) {
      replies.send([id, false, e.toString(), s.toString()]);
    }
  });
}
