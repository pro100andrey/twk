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
}
