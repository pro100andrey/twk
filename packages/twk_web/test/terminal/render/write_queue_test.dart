import 'dart:async';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart' show Clock;
import 'package:twk_web/src/terminal/render/write_queue.dart';

/// A clock that moves when told, and when asked what time it is.
final class _TickClock implements Clock {
  _TickClock(this.perRead);

  final int perRead;
  var now = 0;

  @override
  int get elapsedMicroseconds => now += perRead;

  @override
  Timer timer(Duration after, void Function() callback) =>
      throw UnimplementedError();

  @override
  Timer periodic(Duration every, void Function(Timer) callback) =>
      throw UnimplementedError();
}

void main() {
  Uint8List bytes(int n, [int fill = 1]) => Uint8List(n)..fillRange(0, n, fill);

  test('drain feeds everything queued, in order, and says it is done', () {
    final fed = <int>[];
    final q =
        WriteQueue(
            fed.addAll,
            _TickClock(1),
            budget: const Duration(seconds: 1),
          )
          ..add(Uint8List.fromList([1, 2]))
          ..add(Uint8List.fromList([3]));
    expect(q.pending, 3);
    expect(q.drain(), isTrue);
    expect(fed, [1, 2, 3]);
    expect(q.isEmpty, isTrue);
    expect(q.drain(), isTrue, reason: 'an empty queue is drained');
  });

  test('a chunk is fed whole when it fits a slice', () {
    final chunk = bytes(10);
    Uint8List? seen;
    WriteQueue((b) => seen = b, _TickClock(1))
      ..add(chunk)
      ..drain();
    expect(identical(seen, chunk), isTrue, reason: 'no copy');
  });

  test('a big chunk is fed in slices, and the budget stops between them', () {
    final sizes = <int>[];
    // the clock reads 6 ms later at each read, the budget is 12: a drain
    // reads it at its start and after each slice, and stops after two
    final q = WriteQueue(
      (b) => sizes.add(b.length),
      _TickClock(6000),
      slice: 100,
    )..add(bytes(450));
    expect(q.drain(), isFalse);
    expect(sizes, [100, 100]);
    expect(q.pending, 250);
    expect(q.drain(), isFalse);
    expect(q.drain(), isTrue);
    expect(sizes, [100, 100, 100, 100, 50]);
    expect(q.pending, 0);
  });

  test('at least one slice is fed whatever the budget', () {
    var n = 0;
    final q =
        WriteQueue(
            (_) => n++,
            _TickClock(1000000),
            budget: Duration.zero,
          )
          ..add(bytes(5))
          ..add(bytes(5));
    expect(q.drain(), isFalse);
    expect(n, 1);
  });

  test('empty chunks are dropped, and bytes added between drains follow', () {
    final fed = <int>[];
    final q = WriteQueue(fed.addAll, _TickClock(1))..add(Uint8List(0));
    expect(q.isEmpty, isTrue);
    q
      ..add(Uint8List.fromList([1]))
      ..drain()
      ..add(Uint8List.fromList([2]))
      ..drain();
    expect(fed, [1, 2]);
  });
}
