/// DECRQCRA for the esctest host: the checksum of a rectangle of cells,
/// answered by the host from the emulator's cells, because the emulator
/// itself does not speak DECRQCRA (a rectangle operation, not spoken).
library;

import 'dart:convert';

import 'package:twk_term/twk_term.dart';

/// A DECRQCRA request found in a byte stream.
final class Decrqcra {
  /// A request with the raw [params] (`Pid;Pp;Pt;Pl;Pb;Pr`, parts maybe empty).
  const Decrqcra(this.params);

  /// The parameters, each an int or null where empty.
  final List<int?> params;

  /// The request id.
  int get id => params.isNotEmpty ? params[0] ?? 0 : 0;

  /// The reply to this request for [t]: `DCS id ! ~ XXXX ST`, the sum of the
  /// code points of the cells of the rectangle, 16 bits (xterm 334 and later:
  /// an empty cell counts as a space).
  String reply(TerminalEmulator t) {
    int p(int i, int dflt) {
      final v = i < params.length ? params[i] : null;
      return v == null || v == 0 ? dflt : v;
    }

    final top = p(2, 1).clamp(1, t.height);
    final left = p(3, 1).clamp(1, t.width);
    final bottom = p(4, t.height).clamp(1, t.height);
    final right = p(5, t.width).clamp(1, t.width);
    var sum = 0;
    for (var y = top - 1; y < bottom; y++) {
      for (var x = left - 1; x < right; x++) {
        final s = t.cellText(x, y);
        if (s.isEmpty) {
          // The blank or a trailing half: a space for an empty cell.
          sum += t.cellAt(x, y) == 0 ? 0x20 : 0;
          continue;
        }
        for (final r in s.runes) {
          sum += r;
        }
      }
    }
    final hex = (sum & 0xffff).toRadixString(16).toUpperCase().padLeft(4, '0');
    return '\x1bP$id!~$hex\x1b\\';
  }
}

/// Finds `CSI Pid ; ... * y` in a byte stream fed in pieces.
final class DecrqcraScanner {
  var _state = 0; // 0 ground, 1 ESC, 2 CSI params, 3 CSI '*'
  final _buf = StringBuffer();

  /// Scans [bytes]; the requests found, each with the index just after it.
  List<(int, Decrqcra)> scan(List<int> bytes) {
    final out = <(int, Decrqcra)>[];
    for (var i = 0; i < bytes.length; i++) {
      final b = bytes[i];
      switch (_state) {
        case 0:
          if (b == 0x1b) {
            _state = 1;
          }
        case 1:
          if (b == 0x5b) {
            _state = 2;
            _buf.clear();
          } else {
            _state = b == 0x1b ? 1 : 0;
          }
        case 2:
          if (b >= 0x30 && b <= 0x3b) {
            _buf.writeCharCode(b);
          } else if (b == 0x2a) {
            _state = 3;
          } else {
            _state = b == 0x1b ? 1 : 0;
          }
        case 3:
          if (b == 0x79) {
            out.add((
              i + 1,
              Decrqcra([
                for (final s in _buf.toString().split(';')) int.tryParse(s),
              ]),
            ));
            _state = 0;
          } else {
            _state = b == 0x1b ? 1 : 0;
          }
      }
    }
    return out;
  }
}

/// UTF-8 of [s].
List<int> bytesOf(String s) => utf8.encode(s);
