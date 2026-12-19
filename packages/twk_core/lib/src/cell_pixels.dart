/// The size of a cell in pixels: its bound and the division that gets it,
/// and the notifier of its changes. A leaf both the terminal's layers and
/// the input parser import.
library;

import 'dart:async';

/// The most pixels a cell holds in either direction: the most a pty's size
/// holds (`Pty.resize` refuses more).
const maxCellPixels = 0xffff;

/// Whether [pixels] is a size a cell may have: above 0 and at most
/// [maxCellPixels].
bool isCellPixels(int pixels) => pixels > 0 && pixels <= maxCellPixels;

/// The size of a cell that [pixels] (a window's or text area's side) make
/// over [cells] of the grid: `pixels ~/ cells`, or 0 where that is no cell
/// size ([isCellPixels]). [cells] must not be 0.
int cellPixelsOver(int pixels, int cells) {
  final v = pixels ~/ cells;
  return isCellPixels(v) ? v : 0;
}

/// Tells a stream the cell's size when it is not the one told last.
final class CellPixelsNotifier {
  final _changes = StreamController<(int, int)?>.broadcast();

  // what the stream last told, or the size at the start
  (int, int)? _told;

  /// The sizes, each told once, null for none.
  Stream<(int, int)?> get changes => _changes.stream;

  /// Takes [now] as the size told already, without telling it.
  void start((int, int)? now) {
    _told = now;
  }

  /// Tells [changes] [now] if it is not the size told last; nothing once
  /// [closed].
  void tell((int, int)? now, {required bool closed}) {
    if (now != _told) {
      _told = now;
      if (!closed) {
        _changes.add(now);
      }
    }
  }

  /// Closes [changes].
  Future<void> close() => _changes.close();
}
