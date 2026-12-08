/// The clipboard's OSC 52, written as a stream: [ClipboardPolicy] says how
/// large it may be on the wire, [ClipboardWriter] encodes the text written
/// to it into that sequence in chunks, refusing whole when it grows over.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'sequences.dart' show Multiplexer;

/// What a copy to the clipboard (OSC 52) may be on the wire.
///
/// A terminal drops an OSC 52 over its limit whole (xterm's is 100000 bytes
/// of base64 and its input buffer 74994 bytes; kitty's, foot's and tmux's
/// are no larger), so a bigger one only costs the bytes, and part of a copy
/// would put something else on the clipboard than what was selected: a copy
/// over the limit is refused whole.
final class ClipboardPolicy {
  /// A policy of [maxOsc52WireBytes].
  const ClipboardPolicy({this.maxOsc52WireBytes = 74000})
    : assert(maxOsc52WireBytes > 0, 'a limit of at least a byte');

  /// The policy of 74000 bytes: under xterm's ceiling with room for the
  /// wrapper of a multiplexer, holding some 55 KB of text (a third less than
  /// the base64 of it).
  static const standard = ClipboardPolicy();

  /// The most bytes of the whole sequence as it is written: base64 and
  /// framing, the wrapper of a multiplexer and, in tmux, the plain copy
  /// that goes first included. Not bytes of text: 3 bytes of UTF-8 make 4
  /// of base64, and tmux sends the sequence twice.
  final int maxOsc52WireBytes;

  @override
  bool operator ==(Object other) =>
      other is ClipboardPolicy && other.maxOsc52WireBytes == maxOsc52WireBytes;

  @override
  int get hashCode => maxOsc52WireBytes.hashCode;

  @override
  String toString() => 'ClipboardPolicy(maxOsc52WireBytes: $maxOsc52WireBytes)';
}

const _alphabet =
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

// the pieces of text the encoder is given at a time
const _slice = 4096;

/// Encodes the text written to it as OSC 52, which puts it on the system
/// clipboard, wrapped for [multiplexer] as `passthroughSequence` wraps it,
/// without the text, its UTF-8 or its base64 ever being whole anywhere:
/// each piece written is encoded to UTF-8, then base64, into one buffer
/// that holds the base64 and is never larger than [policy] lets the wire
/// be. The wire bytes are counted as they grow; once they are over
/// [ClipboardPolicy.maxOsc52WireBytes] the writer is [refused], drops what
/// comes after it and holds nothing, and [finish] answers null: nothing is
/// to be written, never a part of a copy.
///
/// ```dart
/// final writer = ClipboardWriter();
/// writer.write('hello ');
/// writer.write('world');
/// final wire = writer.finish(); // the bytes to write, or null if refused
/// ```
final class ClipboardWriter implements StringSink {
  /// A writer for [multiplexer] under [policy].
  ClipboardWriter({
    this.multiplexer = Multiplexer.none,
    this.policy = ClipboardPolicy.standard,
  }) {
    _utf8 = utf8.encoder.startChunkedConversion(_Bytes(this));
  }

  /// The multiplexer the sequence is wrapped for.
  final Multiplexer multiplexer;

  /// The limit of the sequence.
  final ClipboardPolicy policy;

  late final StringConversionSink _utf8;
  var _buffer = Uint8List(0);
  // base64 characters in the buffer, the bytes of UTF-8 so far, and the up
  // to two of them that wait for their group of three
  var _length = 0;
  var _bytes = 0;
  var _pending = 0;
  var _pendingCount = 0;
  var _refused = false;
  var _finished = false;
  var _largest = 0;

  /// Whether nothing was written yet that has a byte of UTF-8.
  bool get isEmpty => _bytes == 0 && !_refused;

  /// Whether the sequence is over the limit; what is written is dropped.
  bool get refused => _refused;

  /// The size of the largest buffer the writer allocated, a text piece, a
  /// chunk of UTF-8 or the base64's, whichever was: what the memory a copy
  /// needs is in proportion to, not the text's length.
  int get peakBufferBytes => _largest;

  void _noteSize(int size) {
    if (size > _largest) {
      _largest = size;
    }
  }

  // the bytes of the whole sequence for [chars] characters of base64
  int _wireLength(int chars) => switch (multiplexer) {
    Multiplexer.none => 9 + chars,
    // the plain one, and the wrapped one with its two ESC doubled
    Multiplexer.tmux => 29 + 2 * chars,
    // pieces of 252 bytes, 4 of framing each, the sequence ending in BEL
    Multiplexer.screen => 8 + chars + 4 * ((8 + chars + 251) ~/ 252),
  };

  @override
  void write(Object? object) {
    final s = '$object';
    for (var i = 0; i < s.length && !_refused; i += _slice) {
      final end = i + _slice < s.length ? i + _slice : s.length;
      _noteSize(end - i);
      _utf8.addSlice(s, i, end, false);
    }
  }

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) {
    var first = true;
    for (final o in objects) {
      if (!first) {
        write(separator);
      }
      first = false;
      write(o);
    }
  }

  @override
  void writeCharCode(int charCode) => write(String.fromCharCode(charCode));

  @override
  void writeln([Object? object = '']) {
    write(object);
    write('\n');
  }

  void _bytesOf(List<int> chunk) {
    if (_refused) {
      return;
    }
    _noteSize(chunk.length);
    for (final b in chunk) {
      _pending = _pending << 8 | b;
      _bytes++;
      if (++_pendingCount == 3) {
        _put(_pending >> 18 & 63);
        _put(_pending >> 12 & 63);
        _put(_pending >> 6 & 63);
        _put(_pending & 63);
        _pending = 0;
        _pendingCount = 0;
      }
    }
    // what is needed at the least, whatever comes after
    if (_wireLength((_bytes + 2) ~/ 3 * 4) > policy.maxOsc52WireBytes) {
      _refuse();
    }
  }

  void _put(int sextet) => _putChar(_alphabet.codeUnitAt(sextet));

  void _putChar(int char) {
    if (_length == _buffer.length) {
      final bigger = Uint8List(_length == 0 ? 1024 : _length * 2)
        ..setRange(0, _length, _buffer);
      _buffer = bigger;
      _noteSize(bigger.length);
    }
    _buffer[_length++] = char;
  }

  void _refuse() {
    _refused = true;
    _buffer = Uint8List(0);
    _length = 0;
  }

  /// The sequence to write, as bytes, or null when it is [refused]. The
  /// writer takes no more text after it.
  Uint8List? finish() {
    if (_finished) {
      throw StateError('ClipboardWriter.finish called twice');
    }
    _finished = true;
    if (!_refused) {
      _utf8.close();
    }
    if (!_refused && _pendingCount > 0) {
      // the last, short group, padded
      final bits = _pending << (8 * (3 - _pendingCount));
      _put(bits >> 18 & 63);
      _put(bits >> 12 & 63);
      if (_pendingCount == 2) {
        _put(bits >> 6 & 63);
        _putChar(0x3D); // =
      } else {
        _putChar(0x3D);
        _putChar(0x3D);
      }
    }
    if (_refused || _wireLength(_length) > policy.maxOsc52WireBytes) {
      _refuse();
      return null;
    }
    final out = Uint8List(_wireLength(_length));
    _noteSize(out.length);
    var at = 0;
    void put(String s) {
      for (var i = 0; i < s.length; i++) {
        out[at++] = s.codeUnitAt(i);
      }
    }

    void sequence({required bool bel, required bool doubled}) {
      put(doubled ? '\x1b\x1b]52;c;' : '\x1b]52;c;');
      out.setRange(at, at + _length, _buffer);
      at += _length;
      put(
        bel
            ? '\x07'
            : doubled
            ? '\x1b\x1b\\'
            : '\x1b\\',
      );
    }

    switch (multiplexer) {
      case Multiplexer.none:
        sequence(bel: false, doubled: false);
      case Multiplexer.tmux:
        sequence(bel: false, doubled: false);
        put('\x1bPtmux;');
        sequence(bel: false, doubled: true);
        put('\x1b\\');
      case Multiplexer.screen:
        // the sequence in pieces of 252 bytes, each in its own DCS
        final total = 8 + _length;
        final inner = Uint8List(total)
          ..setRange(0, 7, '\x1b]52;c;'.codeUnits)
          ..setRange(7, 7 + _length, _buffer)
          ..[total - 1] = 7;
        for (var i = 0; i < total; i += 252) {
          final end = i + 252 < total ? i + 252 : total;
          put('\x1bP');
          out.setRange(at, at + end - i, inner, i);
          at += end - i;
          put('\x1b\\');
        }
    }
    _buffer = Uint8List(0);
    return out;
  }
}

final class _Bytes implements Sink<List<int>> {
  _Bytes(this._writer);
  final ClipboardWriter _writer;

  @override
  void add(List<int> data) => _writer._bytesOf(data);

  @override
  void close() {}
}
