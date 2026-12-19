// IntStack: ints last in, first out, in a typed list that grows.
import 'package:test/test.dart';
import 'package:twk_core/src/int_stack.dart';

void main() {
  test('empty at first; add and removeLast are last in, first out', () {
    final s = IntStack();
    expect((s.length, s.isEmpty, s.isNotEmpty), (0, true, false));
    s
      ..add(3)
      ..add(1)
      ..add(2);
    expect((s.length, s.isEmpty, s.isNotEmpty), (3, false, true));
    expect(s.removeLast(), 2);
    expect(s.removeLast(), 1);
    s.add(7);
    expect(s.removeLast(), 7);
    expect(s.removeLast(), 3);
    expect(s.isEmpty, isTrue);
  });

  test('it grows past its first room and keeps every element', () {
    final s = IntStack();
    for (var i = 0; i < 1000; i++) {
      s.add(i * 2097151);
    }
    expect(s.length, 1000);
    for (var i = 999; i >= 0; i--) {
      expect(s.removeLast(), i * 2097151);
    }
  });

  test('iterating reads bottom to top, and only what is in it', () {
    final s = IntStack();
    for (var i = 0; i < 40; i++) {
      s.add(i);
    }
    for (var i = 0; i < 10; i++) {
      s.removeLast();
    }
    expect(s.toList(), [for (var i = 0; i < 30; i++) i]);
    expect(s.last, 29);
  });

  test('clear empties it and the room is used again', () {
    final s = IntStack();
    for (var i = 0; i < 100; i++) {
      s.add(i);
    }
    s.clear();
    expect((s.length, s.isEmpty), (0, true));
    expect(s.toList(), isEmpty);
    s.add(5);
    expect(s.toList(), [5]);
  });

  test('the largest id a cell holds survives the typed list', () {
    final s = IntStack()..add(0x7FFFFFFF);
    expect(s.removeLast(), 0x7FFFFFFF);
  });
}
