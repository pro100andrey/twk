import 'dart:typed_data';

/// Whether this platform has isolates to spawn: it has none.
const hasIsolates = false;

/// [bytes] as they are: there is no other isolate to hand them to.
Object packBytes(Uint8List bytes) => bytes;

/// The bytes [packed] holds ([packBytes]).
Uint8List unpackBytes(Object packed) => packed as Uint8List;

/// Whether the code runs in a worker: never, tasks run where they are
/// given.
const inWorker = false;

/// One worker; there is none here, a pool of the platform runs inline.
abstract interface class WorkerLane {
  /// Runs [task] with [arg].
  Future<Object?> run(Function task, Object? arg);

  /// Ends the worker.
  Future<void> close();

  /// Completes when it has exited.
  Future<void> get exited;
}

/// Never called: a pool here is inline.
WorkerLane spawnLane() =>
    throw UnsupportedError('There are no isolates on this platform');
