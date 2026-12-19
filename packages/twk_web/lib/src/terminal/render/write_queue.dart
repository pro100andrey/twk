/// What a program writes, queued until the next frame and fed to the
/// emulator within a time budget, so that a flood of output never holds the
/// page for longer than a frame.
library;

import 'dart:typed_data';

import 'package:twk_core/twk_core.dart' show Clock;

/// Chunks of bytes to feed, in order.
///
/// A host [add]s what it receives and calls [drain] once a frame; [drain]
/// feeds slices of at most [slice] bytes until the queue is empty or the
/// [budget] of the clock is spent, and says which. A frame is then drawn
/// either way, so a flood shows as a screen that moves on, a frame at a
/// time, while the page stays alive.
final class WriteQueue {
  /// A queue feeding [_feed], timed by [_clock].
  WriteQueue(
    this._feed,
    this._clock, {
    this.budget = const Duration(milliseconds: 12),
    this.slice = 64 * 1024,
  });

  final void Function(Uint8List bytes) _feed;
  final Clock _clock;

  /// How long one [drain] may feed, at least one slice.
  final Duration budget;

  /// The most bytes fed at once.
  final int slice;

  final _chunks = <Uint8List>[];
  var _head = 0;
  var _offset = 0;
  var _pending = 0;

  /// How many bytes wait.
  int get pending => _pending;

  /// Whether nothing waits.
  bool get isEmpty => _pending == 0;

  /// Queues [bytes]; they are read until fed, so the caller leaves them be.
  void add(Uint8List bytes) {
    if (bytes.isEmpty) {
      return;
    }
    _chunks.add(bytes);
    _pending += bytes.length;
  }

  /// Feeds what the budget allows; true when nothing is left.
  bool drain() {
    final start = _clock.elapsedMicroseconds;
    final limit = budget.inMicroseconds;
    while (_head < _chunks.length) {
      final chunk = _chunks[_head];
      final end = _offset + slice < chunk.length
          ? _offset + slice
          : chunk.length;
      _feed(
        _offset == 0 && end == chunk.length
            ? chunk
            : Uint8List.sublistView(chunk, _offset, end),
      );
      _pending -= end - _offset;
      if (end == chunk.length) {
        _head++;
        _offset = 0;
      } else {
        _offset = end;
      }
      if (_clock.elapsedMicroseconds - start >= limit) {
        break;
      }
    }
    if (_head >= _chunks.length) {
      _chunks.clear();
      _head = 0;
      return true;
    }
    if (_head > 32) {
      _chunks.removeRange(0, _head);
      _head = 0;
    }
    return false;
  }
}
