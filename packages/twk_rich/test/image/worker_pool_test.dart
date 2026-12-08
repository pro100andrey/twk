// The image worker pool: jobs on long-lived isolates, cancelled by their
// holder, an idle shutdown on the app's clock, and no isolate left once the
// pool or the cache that owns it is disposed.
import 'dart:async';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/image.dart';
import 'package:twk_test/twk_test.dart';

int twice(int x) => x * 2;

Never boom(int x) => throw StateError('boom $x');

Object sumBytes(Object packed) {
  final bytes = unpackBytes(packed);
  return bytes.fold<int>(0, (a, b) => a + b);
}

Object echoBytes(Object packed) => packBytes(unpackBytes(packed));

Future<void> exited(ImageWorkerPool pool) =>
    Future.wait(pool.workerExits).then((_) {});

/// Whether a future has completed, as of the last time it was looked at.
final class Done {
  Done(Future<void> future) {
    unawaited(future.then((_) => done = true));
  }

  var done = false;
}

void main() {
  test('no isolate is spawned before a job', () async {
    final pool = ImageWorkerPool();
    addTearDown(pool.dispose);
    expect(pool.liveWorkers, 0);
    expect(pool.workerExits, isEmpty);
    expect(await pool.run(twice, 21).result, 42);
    expect(pool.liveWorkers, 1);
  });

  test('bytes cross by transfer, a task that throws fails its job', () async {
    final pool = ImageWorkerPool();
    addTearDown(pool.dispose);
    final bytes = Uint8List.fromList([1, 2, 3, 250]);
    expect(await pool.run(sumBytes, packBytes(bytes)).result, 256);
    final back = await pool.run(echoBytes, packBytes(bytes)).result;
    expect(unpackBytes(back!), bytes);
    await expectLater(
      pool.run(boom, 7).result,
      throwsA(
        isA<WorkerError>().having(
          (e) => e.message,
          'message',
          contains('boom 7'),
        ),
      ),
    );
    // the worker lives on after a task that threw
    expect(await pool.run(twice, 1).result, 2);
  });

  test('a job still queued when cancelled never runs; a superseded one '
      'running gives no result', () async {
    final pool = ImageWorkerPool();
    addTearDown(pool.dispose);
    final first = pool.run(twice, 1);
    final queued = pool.run(twice, 2);
    final other = pool.run(twice, 3);
    queued.cancel();
    expect(queued.cancelled, isTrue);
    expect(await queued.result, isNull);
    // the one running is let go of as well: its result is dropped
    first.cancel();
    expect(await first.result, isNull);
    expect(await other.result, 6);
  });

  test('two workers take two jobs at once, each its own isolate', () async {
    final pool = ImageWorkerPool(workers: 2);
    addTearDown(pool.dispose);
    final a = pool.run(twice, 1);
    final b = pool.run(twice, 2, affinity: 1);
    final c = pool.run(twice, 3);
    expect([await a.result, await b.result, await c.result], [2, 4, 6]);
    expect(pool.liveWorkers, 2);
    expect(pool.workerExits, hasLength(2));
  });

  test('dispose ends every isolate (the exit ports say so), drops what '
      'was queued and refuses new jobs', () async {
    final pool = ImageWorkerPool(workers: 2);
    final a = pool.run(twice, 1);
    final b = pool.run(twice, 2);
    await a.result;
    await b.result;
    final late = pool.run(twice, 4);
    final ended = pool.dispose();
    expect(pool.disposed, isTrue);
    expect(await late.result, isNull);
    await ended;
    expect(pool.liveWorkers, 0);
    expect(pool.workerExits, hasLength(2));
    await exited(pool); // both have exited
    expect(() => pool.run(twice, 5), throwsStateError);
    await pool.dispose(); // again: nothing
  });

  test('disposed at once, with no job done: nothing is left spawned', () async {
    final pool = ImageWorkerPool(workers: 2);
    final job = pool.run(twice, 1);
    await pool.dispose();
    expect(await job.result, isNull);
    await exited(pool);
    expect(pool.liveWorkers, 0);
  });

  test('an inline pool runs the task where it is given', () async {
    final pool = ImageWorkerPool.inline();
    final job = pool.run(twice, 4);
    expect(job.isDone, isTrue);
    expect(await job.result, 8);
    expect(pool.workerExits, isEmpty);
    await expectLater(pool.run(boom, 1).result, throwsStateError);
  });

  testTwk('with the apps timers, the isolates end after the idle time '
      'and the next job spawns them again', (t) async {
    await t.pumpWidget(const Text('x'));
    final pool = ImageWorkerPool(
      idleAfter: const Duration(seconds: 5),
      startTimer: t.binding.startTimer,
    );
    addTearDown(pool.dispose);
    await waitUntil(
      () async => await pool.run(twice, 1).result == 2,
      'the first job',
      between: t.pump,
    );
    expect(pool.liveWorkers, 1);
    final first = pool.workerExits.single;
    await t.pump(const Duration(seconds: 4));
    expect(pool.liveWorkers, 1, reason: 'not idle for long enough');
    await t.pump(const Duration(seconds: 2));
    expect(pool.liveWorkers, 0);
    final firstGone = Done(first);
    await waitUntil(
      () => firstGone.done,
      'the idle isolate to exit',
      between: t.pump,
    );
    await waitUntil(
      () async => await pool.run(twice, 5).result == 10,
      'a job after the shutdown',
      between: t.pump,
    );
    expect(pool.workerExits, hasLength(2));
    await pool.dispose();
  });

  testTwk('a job in a pool of the app starts the idle time over', (t) async {
    await t.pumpWidget(const Text('x'));
    final pool = ImageWorkerPool(
      idleAfter: const Duration(seconds: 5),
      startTimer: t.binding.startTimer,
    );
    addTearDown(pool.dispose);
    await waitUntil(
      () async => await pool.run(twice, 1).result == 2,
      'the first job',
      between: t.pump,
    );
    await t.pump(const Duration(seconds: 4));
    await waitUntil(
      () async => await pool.run(twice, 2).result == 4,
      'the second job',
      between: t.pump,
    );
    await t.pump(const Duration(seconds: 4));
    expect(pool.liveWorkers, 1, reason: 'the timer starts over at a job');
    await pool.dispose();
  });

  group('lifecycle', () {
    testTwk('the cache disposes its pool: no isolate is left', (t) async {
      final pool = ImageWorkerPool(workers: 2);
      final cache = ImageDecodeCache(pool: pool);
      await pool.run(twice, 1).result;
      await pool.run(twice, 2, affinity: 1).result;
      await waitFor(cache.dispose(), 'the cache disposed');
      expect(pool.disposed, isTrue);
      expect(cache.disposed, isTrue);
      expect(pool.liveWorkers, 0);
      await waitFor(exited(pool), 'every isolate exited');
    });

    testTwk('a scope that owns its cache disposes it with the app', (
      t,
    ) async {
      final pool = ImageWorkerPool();
      final cache = ImageDecodeCache(pool: pool);
      await t.pumpWidget(
        ImageCacheScope(
          cache: cache,
          disposeCache: true,
          child: const Text('x'),
        ),
      );
      expect(pool.startTimer, isNotNull, reason: "the app's clock");
      await waitUntil(
        () async => await pool.run(twice, 1).result == 2,
        'a job',
        between: t.pump,
      );
      await t.pumpWidget(const Text('gone'));
      expect(cache.disposed, isTrue);
      final gone = Done(exited(pool));
      await waitUntil(
        () => gone.done && pool.liveWorkers == 0,
        'the isolate exit',
        between: t.pump,
      );
    });

    testTwk('a scope that does not own its cache leaves it', (t) async {
      final pool = ImageWorkerPool();
      final cache = ImageDecodeCache(pool: pool);
      addTearDown(cache.dispose);
      await t.pumpWidget(
        ImageCacheScope(cache: cache, child: const Text('x')),
      );
      await t.pumpWidget(const Text('gone'));
      expect(cache.disposed, isFalse);
      expect(pool.disposed, isFalse);
    });
  });
}
