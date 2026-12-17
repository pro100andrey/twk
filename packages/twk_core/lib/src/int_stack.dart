// A stack of ints in a typed list: a growable `List<int>` boxes each
// element under dart2wasm.
import 'dart:typed_data';

/// Non-negative ints below 2^31, last in first out.
final class IntStack extends Iterable<int> {
  var _items = Int32List(16);
  var _length = 0;

  @override
  int get length => _length;

  @override
  bool get isEmpty => _length == 0;

  @override
  bool get isNotEmpty => _length != 0;

  /// [value] on top.
  void add(int value) {
    if (_length == _items.length) {
      _items = Int32List(_length * 2)..setRange(0, _length, _items);
    }
    _items[_length++] = value;
  }

  /// The top, taken off.
  int removeLast() => _items[--_length];

  /// None left.
  void clear() => _length = 0;

  @override
  Iterator<int> get iterator => _items.take(_length).iterator;
}
