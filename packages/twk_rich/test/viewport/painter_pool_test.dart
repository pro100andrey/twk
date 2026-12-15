import 'dart:math';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_rich/twk_rich.dart';

void main() {
  test('takes a slot per pane and gives the same ones back for a key', () {
    final pool = PainterPool(capacity: 4)..beginFrame();
    final a = pool.take('a', 2);
    expect(a.slots, hasLength(2));
    expect(pool.size, 2);
    expect(identical(pool.take('a', 2), a), isTrue);
    expect(pool.size, 2);
    pool.take('a', 3);
    expect(pool.size, 3);
  });

  test('drops the least recently used past the capacity after a frame, and '
      'never what the frame used', () {
    final pool = PainterPool(capacity: 3)..beginFrame();
    for (var i = 0; i < 10; i++) {
      pool.take(i, 1);
    }
    pool.trim();
    // all ten were taken in this frame: none is dropped
    expect(pool.size, 10);
    pool
      ..beginFrame()
      ..take(8, 1)
      ..take(9, 1)
      ..trim();
    expect(pool.size, 3);
    expect(pool.contains(7), isTrue);
    expect(pool.contains(8), isTrue);
    expect(pool.contains(9), isTrue);
    expect(pool.contains(0), isFalse);
  });

  test('shared, an owner trims only what it took: what another took, in '
      'its frame or off it, stays until that owner is released', () {
    final a = Object();
    final b = Object();
    final pool = PainterPool(capacity: 1)
      ..beginFrame(a)
      ..take('a1', 1)
      ..take('a2', 1)
      ..beginFrame(b)
      // a's take off its frame (a selection placing an item) is still a's
      ..take('a3', 1, owner: a)
      ..take('b1', 1)
      ..trim()
      ..beginFrame(b)
      ..take('b2', 1)
      ..trim();
    expect(pool.contains('a1'), isTrue);
    expect(pool.contains('a2'), isTrue);
    expect(pool.contains('a3'), isTrue);
    expect(pool.contains('b1'), isFalse);
    pool
      ..release(a)
      ..beginFrame(b)
      ..take('b2', 1)
      ..trim();
    expect(pool.contains('a1'), isFalse);
    expect(pool.contains('a3'), isFalse);
    expect(pool.size, 1);
  });

  test('a taken item becomes the most recently used', () {
    final pool = PainterPool(capacity: 2)
      ..beginFrame()
      ..take('x', 1)
      ..take('y', 1)
      ..take('z', 1)
      ..beginFrame()
      ..take('x', 1)
      ..trim();
    expect(pool.contains('x'), isTrue);
    expect(pool.contains('y'), isFalse);
    expect(pool.contains('z'), isTrue);
  });

  test('peak is the most painters held at once', () {
    final pool = PainterPool(capacity: 1)
      ..beginFrame()
      ..take(1, 2)
      ..take(2, 2);
    expect(pool.peak, 4);
    pool
      ..beginFrame()
      ..evict(1)
      ..evict(2);
    expect(pool.size, 0);
    expect(pool.peak, 4);
    expect((pool..resetPeak()).peak, 0);
  });

  test('a painter of a dropped item is given to the next one, forgetting '
      'its text, so its buffers are not made again', () {
    final pool = PainterPool(capacity: 1)..beginFrame();
    final old = pool.take('a', 1).slots.single;
    old.painter.spans = [('x' * 1000, const Pen())];
    old.laidWidth = 40;
    pool
      ..beginFrame()
      ..take('b', 1)
      ..trim();
    expect(pool.contains('a'), isFalse);
    pool
      ..beginFrame()
      ..take('c', 1);
    final next = pool.take('c', 1).slots.single;
    expect(next, same(old));
    expect(next.pane, isNull);
    expect(next.laidWidth, -1);
    expect(next.painter.spans, isEmpty);
    expect(pool.size, 2);
  });

  test('evict and a shrinking item give their slots to the next ones', () {
    final pool = PainterPool()..beginFrame();
    final a = pool.take('a', 2).slots.toList();
    pool
      ..evict('a')
      ..beginFrame();
    final b = pool.take('b', 2).slots;
    expect(b, containsAll(a));
    final c = pool.take('b', 1);
    pool.take('b', 2);
    expect(c.slots, hasLength(2));
    expect(pool.size, 2);
  });

  test('trims as a list of keys by recency would, whatever is taken, peeked, '
      'evicted and trimmed', () {
    final r = Random(3);
    for (var round = 0; round < 50; round++) {
      final capacity = 1 + r.nextInt(8);
      final pool = PainterPool(capacity: capacity);
      // the model: keys with their panes, the least recently taken first,
      // and those the frame took
      final order = <String>[];
      final panes = <String, int>{};
      var frame = <String>{};
      int held() => panes.values.fold(0, (a, b) => a + b);
      pool.beginFrame();
      for (var step = 0; step < 300; step++) {
        final key = 'k${r.nextInt(14)}';
        switch (r.nextInt(10)) {
          case < 6:
            final n = 1 + r.nextInt(3);
            pool.take(key, n);
            order
              ..remove(key)
              ..add(key);
            panes[key] = n;
            frame.add(key);
          case 6:
            expect(pool.peek(key) != null, panes.containsKey(key));
          case 7:
            pool.evict(key);
            order.remove(key);
            panes.remove(key);
            frame.remove(key);
          default:
            pool.trim();
            var count = held();
            for (final k in order.toList()) {
              if (count <= capacity || frame.contains(k)) {
                break;
              }
              count -= panes.remove(k)!;
              order.remove(k);
            }
            pool.beginFrame();
            frame = {};
        }
        expect(pool.size, held(), reason: 'round $round step $step');
        for (var k = 0; k < 14; k++) {
          expect(pool.contains('k$k'), panes.containsKey('k$k'));
        }
      }
    }
  });
}
