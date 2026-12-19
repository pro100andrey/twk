/// The numbers of the lines shown of a file, in order: [LineList].
library;

import 'dart:typed_data';

/// Line numbers, ascending, in chunks of [chunk] entries that are never
/// copied as the list grows: 4 bytes a number, however many.
final class LineList {
  /// The entries of a chunk (64 KiB).
  static const int chunk = 1 << 14;

  final _chunks = <Uint32List>[];
  var _length = 0;

  /// The numbers held.
  int get length => _length;

  /// The number at [index].
  int operator [](int index) {
    assert(index >= 0 && index < _length, 'an entry held');
    return _chunks[index >> 14][index & (chunk - 1)];
  }

  /// The last number held.
  int get last => this[_length - 1];

  /// Appends [number], which is more than the last.
  void add(int number) {
    assert(_length == 0 || number > last, 'ascending');
    if ((_length & (chunk - 1)) == 0 && (_length >> 14) == _chunks.length) {
      _chunks.add(Uint32List(chunk));
    }
    _chunks[_length >> 14][_length & (chunk - 1)] = number;
    _length++;
  }

  /// Drops the last number.
  void removeLast() {
    assert(_length > 0, 'a number to drop');
    _length--;
  }

  /// Drops every number.
  void clear() {
    _chunks.clear();
    _length = 0;
  }

  /// The index of the first number that is [number] or more: [length]
  /// when there is none.
  int lowerBound(int number) {
    var lo = 0;
    var hi = _length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (this[mid] < number) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }
}
