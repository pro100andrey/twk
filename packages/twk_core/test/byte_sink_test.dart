import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/src/byte_sink.dart';

void main() {
  test('the view is reused while the length is the same', () {
    final sink = ByteSink(8)..ascii('abc');
    final a = sink.view;
    expect(String.fromCharCodes(a), 'abc');
    expect(identical(sink.view, a), isTrue);
    sink
      ..reset()
      ..ascii('xyz');
    expect(String.fromCharCodes(sink.view), 'xyz');
    sink.ascii('0123456789'); // grows: a new buffer, a new view
    expect(String.fromCharCodes(sink.view), 'xyz0123456789');
  });

  test('grows from any initial capacity', () {
    for (final capacity in [0, 1, 3]) {
      final sink = ByteSink(capacity)
        ..ascii('hello')
        ..decimal(12345);
      expect(String.fromCharCodes(sink.view), 'hello12345');
    }
  });

  // the size of the memory behind the sink, as its view sees it
  int capacityOf(ByteSink sink) {
    sink.byte(0); // an empty view is no view of the buffer
    final capacity = sink.view.buffer.lengthInBytes;
    sink.length--;
    return capacity;
  }

  test('a buffer a peak grew shrinks after a run of small frames', () {
    final sink = ByteSink();
    final initial = capacityOf(sink);
    sink.bytes(Uint8List(4 << 20));
    expect(capacityOf(sink), greaterThanOrEqualTo(4 << 20));
    for (var i = 0; i < 200; i++) {
      sink
        ..reset()
        ..ascii('a small frame');
    }
    expect(capacityOf(sink), initial);
    expect(String.fromCharCodes(sink.view), 'a small frame');
  });

  test('a frame near the capacity keeps the buffer', () {
    final sink = ByteSink()..bytes(Uint8List(1 << 20));
    final big = capacityOf(sink);
    for (var i = 0; i < 500; i++) {
      sink
        ..reset()
        ..bytes(Uint8List(big ~/ 3)); // above a quarter of it
    }
    expect(capacityOf(sink), big);
  });

  test('steady frames reallocate nothing, before or after a peak', () {
    final sink = ByteSink()..bytes(Uint8List(5000));
    // a mark in the memory behind the sink survives while it is the same
    Uint8List memory() => sink.view.buffer.asUint8List();
    memory()[memory().length - 1] = 0xAB;
    bool kept() => memory()[memory().length - 1] == 0xAB;
    for (var i = 0; i < 300; i++) {
      sink
        ..reset()
        ..bytes(Uint8List(5000));
    }
    expect(kept(), isTrue);
    sink
      ..reset()
      ..bytes(Uint8List(1 << 20));
    memory()[memory().length - 1] = 0xAB;
    for (var i = 0; i < 63; i++) {
      sink
        ..reset()
        ..bytes(Uint8List(5000));
    }
    // not yet a full run of small frames: the buffer is still the grown one
    expect(kept(), isTrue);
  });

  test('never shrinks below the capacity it was made with', () {
    final sink = ByteSink(1 << 10)..bytes(Uint8List(1 << 20));
    for (var i = 0; i < 200; i++) {
      sink.reset();
    }
    sink.ascii('x');
    expect(capacityOf(sink), 1 << 10);
    final empty = ByteSink(0)..bytes(Uint8List(1 << 20));
    for (var i = 0; i < 200; i++) {
      empty.reset();
    }
    empty.ascii('x');
    expect(capacityOf(empty), lessThanOrEqualTo(64));
  });
}
