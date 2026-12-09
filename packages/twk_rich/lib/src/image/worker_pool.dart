/// @docImport 'cache.dart';
library;

import 'dart:async';

import 'worker_io.dart' if (dart.library.js_interop) 'worker_web.dart';

export 'worker_io.dart'
    if (dart.library.js_interop) 'worker_web.dart'
    show inWorker, packBytes, unpackBytes;

/// The function an app gives a pool to start its timers with: the idle
/// shutdown's. `AppBinding.startTimer` is one, so that the pool's time is
/// the app's clock, a test's fake clock too.
typedef WorkerTimers = Timer Function(Duration duration, void Function() run);

/// What a [PoolJob] fails with where its task threw in a worker: the error
/// and its stack, as text (an error object does not cross isolates as it
/// is).
final class WorkerError implements Exception {
  /// An error of [message] with the worker's [stack].
  const WorkerError(this.message, this.stack);

  /// What the task threw, as `toString` says.
  final String message;

  /// Where, as text.
  final String stack;

  @override
  String toString() => 'WorkerError: $message\n$stack';
}

/// A job given to an [ImageWorkerPool]: its [result] when it has run, and
/// [cancel], which stops it where it has not started and drops its result
/// where it has.
final class PoolJob<R> {
  PoolJob._(this._pool, this._task, this._arg, this.affinity);

  final ImageWorkerPool _pool;
  final Function _task;
  final Object? _arg;

  /// The worker this job prefers (modulo their number): jobs of the same
  /// number reach the same worker while it is free, which keeps what it
  /// decoded for the next.
  final int affinity;

  final _done = Completer<R?>();
  var _started = false;
  var _cancelled = false;

  /// The task's return value; null where the job was cancelled or the pool
  /// disposed first. Completes with the error where the task threw (a
  /// [WorkerError] for one that ran in a worker).
  Future<R?> get result => _done.future;

  /// Whether it was cancelled ([cancel], or the pool's dispose).
  bool get cancelled => _cancelled;

  /// Whether it is done: it ran, failed or was cancelled.
  bool get isDone => _done.isCompleted;

  /// Stops the job: its [result] is null, whatever a worker running it
  /// makes of it.
  void cancel() {
    if (_cancelled || _done.isCompleted) {
      return;
    }
    _cancelled = true;
    if (!_started) {
      _pool._queue.remove(this);
    }
    _done.complete(null);
    _pool._settled();
  }
}

/// A few long-lived isolates that decode, scale and encode images, so that
/// none of it runs on the isolate the app draws on. Where there are no
/// isolates (a browser) or for [ImageWorkerPool.inline], the task runs at
/// once on the caller's.
///
/// Handed to an [ImageDecodeCache] (`ImageDecodeCache(pool: pool)`), which
/// owns it from then on: it is disposed with the cache, as an
/// [ImageCacheScope] made to own it ends. No pool is made on its own and no
/// isolate is spawned before the first job; a pool given [startTimer] shuts
/// its isolates after [idleAfter] without a job (and spawns them again for
/// the next), and [dispose] ends them whenever it is called. A pool that
/// is never disposed and has no timers keeps its isolates for as long as
/// the process.
///
/// A task is a top-level or static function, its argument and result
/// anything a `SendPort` takes; bytes go zero-copy through [packBytes] and
/// [unpackBytes].
///
/// ```dart
/// final pool = ImageWorkerPool(workers: 2);
/// final cache = ImageDecodeCache(pool: pool);
/// // ... at the end:
/// cache.dispose();
/// ```
final class ImageWorkerPool {
  /// A pool of up to [workers] isolates, spawned as jobs come. [startTimer]
  /// (`AppBinding.startTimer`) starts the timer that ends them [idleAfter]
  /// after the last job; without it they stay until [dispose].
  ImageWorkerPool({
    this.workers = 1,
    this.idleAfter = const Duration(seconds: 30),
    this.startTimer,
  }) : assert(workers >= 1, 'a pool has a worker'),
       _inline = !hasIsolates;

  /// A pool that runs every task at once on the isolate that gives it, as
  /// a browser does: for a test of what is done with a result, or an app
  /// that wants no isolates.
  ImageWorkerPool.inline()
    : workers = 1,
      idleAfter = Duration.zero,
      _inline = true;

  /// How many isolates it spawns at most.
  final int workers;

  /// How long without a job ends the isolates, where [startTimer] is set.
  final Duration idleAfter;

  /// Starts the idle timer; may be given later, by whoever knows the app's
  /// clock, where it is not set.
  WorkerTimers? startTimer;

  final bool _inline;
  final _queue = <PoolJob<Object?>>[];
  final _lanes = <WorkerLane?>[];
  final _busy = <bool>[];
  var _disposed = false;
  Timer? _idle;
  final _exits = <Future<void>>[];

  /// Whether the pool runs tasks on the caller's isolate.
  bool get isInline => _inline;

  /// Whether [dispose] was called.
  bool get disposed => _disposed;

  /// How many isolates are spawned and not ended.
  int get liveWorkers => _lanes.where((l) => l != null).length;

  /// Completes, for each isolate the pool spawned, when it has exited (what
  /// the isolate's exit port says): a test waits on them to show none is
  /// left.
  List<Future<void>> get workerExits => List.unmodifiable(_exits);

  /// Gives [task] with [arg] to a worker.
  ///
  /// Throws a [StateError] after [dispose].
  PoolJob<R> run<A, R>(R Function(A) task, A arg, {int affinity = 0}) {
    if (_disposed) {
      throw StateError('The image worker pool is disposed');
    }
    final job = PoolJob<R>._(this, task, arg, affinity);
    _idle?.cancel();
    _idle = null;
    if (_inline) {
      job._started = true;
      try {
        job._done.complete(task(arg));
      } on Object catch (e, s) {
        job._done.completeError(e, s);
      }
      return job;
    }
    _queue.add(job as PoolJob<Object?>);
    _pump();
    return job;
  }

  void _pump() {
    while (_queue.isNotEmpty) {
      final job = _queue.first;
      final lane = _laneFor(job.affinity);
      if (lane == null) {
        return; // all busy: the next to finish pumps again
      }
      _queue.removeAt(0);
      _dispatch(job, lane);
    }
  }

  // the index of a free lane, the job's own if it is free; null for none
  int? _laneFor(int affinity) {
    while (_lanes.length < workers) {
      _lanes.add(null);
      _busy.add(false);
    }
    final own = affinity % workers;
    if (!_busy[own]) {
      return own;
    }
    for (var l = 0; l < workers; l++) {
      if (!_busy[l]) {
        return l;
      }
    }
    return null;
  }

  void _dispatch(PoolJob<Object?> job, int index) {
    final lane = _lanes[index] ??= _spawn(index);
    _busy[index] = true;
    job._started = true;
    unawaited(
      lane
          .run(job._task, job._arg)
          .then(
            (value) {
              if (!job._done.isCompleted) {
                job._done.complete(value);
              }
            },
            onError: (Object e, StackTrace s) {
              if (job._done.isCompleted) {
                return;
              }
              if (_disposed) {
                job._done.complete(null);
              } else {
                job._done.completeError(e, s);
              }
            },
          )
          .whenComplete(() {
            if (index < _busy.length) {
              _busy[index] = false;
            }
            if (!_disposed) {
              _pump();
              _settled();
            }
          }),
    );
  }

  WorkerLane _spawn(int index) {
    final lane = spawnLane();
    _exits.add(lane.exited);
    return lane;
  }

  // a job ended or was dropped: with nothing queued or running, the idle
  // timer is armed
  void _settled() {
    if (_disposed || _inline || _idle != null) {
      return;
    }
    if (_queue.isNotEmpty || _busy.any((b) => b) || liveWorkers == 0) {
      return;
    }
    final start = startTimer;
    if (start == null) {
      return;
    }
    _idle = start(idleAfter, () {
      _idle = null;
      if (_queue.isEmpty && !_busy.any((b) => b)) {
        unawaited(_closeLanes());
      }
    });
  }

  Future<void> _closeLanes() {
    final ends = <Future<void>>[];
    for (var l = 0; l < _lanes.length; l++) {
      final lane = _lanes[l];
      if (lane != null) {
        _lanes[l] = null;
        _busy[l] = false;
        ends.add(lane.close());
      }
    }
    return Future.wait(ends);
  }

  /// Cancels the jobs not done and ends the isolates; the future completes
  /// when each has exited. The pool takes no job after it. Calling it again
  /// is nothing.
  Future<void> dispose() async {
    if (_disposed) {
      await Future.wait(_exits);
      return;
    }
    _disposed = true;
    _idle?.cancel();
    _idle = null;
    for (final job in [..._queue]) {
      job.cancel();
    }
    _queue.clear();
    await _closeLanes();
    await Future.wait(_exits);
  }
}
