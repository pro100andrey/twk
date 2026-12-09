/// The text of an editable document as pieces of two buffers: [PieceTable].
library;

import 'dart:typed_data';

/// Text as a sequence of pieces, each a range of the text it began as or of
/// what was typed since, so that an edit splits a piece and adds one, and no
/// text is moved.
///
/// An edit costs the pieces there are (the offsets of a piece are found by a
/// binary search over a prefix array made again after an edit), and the
/// pieces are merged where they touch and made one buffer again past
/// [compactAt], so the table does not grow with the edits.
final class PieceTable {
  /// A table of [text].
  PieceTable(String text) : _original = text, length = text.length {
    if (text.isNotEmpty) {
      _pieces.add(_Piece(0, 0, text.length));
    }
  }

  /// How many pieces make a table copy its text into one.
  static const compactAt = 1024;

  String _original;
  var _added = Uint16List(256);
  var _addedLength = 0;
  final _pieces = <_Piece>[];

  // where each piece starts, and past the last the length; null after an edit
  Int32List? _offsets;

  /// The length of the text in code units.
  int length;

  /// How many pieces the text is in.
  int get pieceCount => _pieces.length;

  Int32List get _starts {
    var offsets = _offsets;
    if (offsets == null) {
      offsets = Int32List(_pieces.length + 1);
      var at = 0;
      for (var i = 0; i < _pieces.length; i++) {
        offsets[i] = at;
        at += _pieces[i].length;
      }
      offsets[_pieces.length] = at;
      _offsets = offsets;
    }
    return offsets;
  }

  // the index of the piece that [offset] (below the length) is in
  int _pieceAt(int offset) {
    final starts = _starts;
    var low = 0;
    var high = _pieces.length - 1;
    while (low < high) {
      final mid = (low + high + 1) >> 1;
      if (starts[mid] <= offset) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    return low;
  }

  String _part(_Piece p, int from, int to) => p.added
      ? String.fromCharCodes(_added, p.start + from, p.start + to)
      : _original.substring(p.start + from, p.start + to);

  /// The code unit at [offset].
  int codeUnitAt(int offset) {
    RangeError.checkValidIndex(offset, this, 'offset', length);
    final i = _pieceAt(offset);
    final p = _pieces[i];
    final at = p.start + offset - _starts[i];
    return p.added ? _added[at] : _original.codeUnitAt(at);
  }

  /// The text from [start] up to [end].
  String substring(int start, int end) {
    RangeError.checkValidRange(start, end, length);
    if (start == end) {
      return '';
    }
    var i = _pieceAt(start);
    final starts = _starts;
    final first = _pieces[i];
    final from = start - starts[i];
    if (end <= starts[i] + first.length) {
      return _part(first, from, end - starts[i]);
    }
    final out = StringBuffer(_part(first, from, first.length));
    for (i++; ; i++) {
      final p = _pieces[i];
      if (end <= starts[i] + p.length) {
        out.write(_part(p, 0, end - starts[i]));
        return out.toString();
      }
      out.write(_part(p, 0, p.length));
    }
  }

  /// Replaces the text from [start] up to [end] with [text].
  void replace(int start, int end, String text) {
    RangeError.checkValidRange(start, end, length);
    if (start != end) {
      final a = _cut(start);
      final b = _cut(end);
      _pieces.removeRange(a, b);
      _offsets = null;
      length -= end - start;
    }
    if (text.isNotEmpty) {
      _insert(_cut(start), text);
      length += text.length;
    }
    if (_pieces.length > compactAt) {
      _merge();
      if (_pieces.length > compactAt ~/ 2) {
        _flatten();
      }
    }
  }

  // makes [offset] where a piece starts and gives its index (the number of
  // pieces for the end)
  int _cut(int offset) {
    if (offset >= length) {
      return _pieces.length;
    }
    final i = _pieceAt(offset);
    final at = offset - _starts[i];
    if (at == 0) {
      return i;
    }
    final p = _pieces[i];
    _pieces[i] = _Piece(p.buffer, p.start, at);
    _pieces.insert(i + 1, _Piece(p.buffer, p.start + at, p.length - at));
    _offsets = null;
    return i + 1;
  }

  void _insert(int index, String text) {
    final n = text.length;
    if (_addedLength + n > _added.length) {
      var size = _added.length * 2;
      while (size < _addedLength + n) {
        size *= 2;
      }
      _added = Uint16List(size)..setRange(0, _addedLength, _added);
    }
    for (var i = 0; i < n; i++) {
      _added[_addedLength + i] = text.codeUnitAt(i);
    }
    final start = _addedLength;
    _addedLength += n;
    if (index > 0) {
      // what is typed on where the last typing ended goes on that piece
      final before = _pieces[index - 1];
      if (before.added && before.start + before.length == start) {
        _pieces[index - 1] = _Piece(1, before.start, before.length + n);
        _offsets = null;
        return;
      }
    }
    _pieces.insert(index, _Piece(1, start, n));
    _offsets = null;
  }

  // joins the pieces that continue each other
  void _merge() {
    var at = 0;
    for (var i = 1; i < _pieces.length; i++) {
      final a = _pieces[at];
      final b = _pieces[i];
      if (a.buffer == b.buffer && a.start + a.length == b.start) {
        _pieces[at] = _Piece(a.buffer, a.start, a.length + b.length);
      } else {
        _pieces[++at] = b;
      }
    }
    _pieces.length = at + 1;
    _offsets = null;
  }

  // the whole text as one buffer again
  void _flatten() {
    final text = substring(0, length);
    _original = text;
    _addedLength = 0;
    _pieces.clear();
    if (text.isNotEmpty) {
      _pieces.add(_Piece(0, 0, text.length));
    }
    _offsets = null;
  }
}

final class _Piece {
  const _Piece(this.buffer, this.start, this.length);

  // 0 the text the table began as, 1 what was typed since
  final int buffer;
  final int start;
  final int length;

  bool get added => buffer == 1;
}
