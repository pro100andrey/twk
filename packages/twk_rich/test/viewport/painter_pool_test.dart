import 'package:test/test.dart';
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
}
