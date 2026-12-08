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

// the largest block of the base64
const int _maxBlock = 64 * 1024;

/// Encodes the text written to it as OSC 52, which puts it on the system
/// clipboard, wrapped for [multiplexer] as `passthroughSequence` wraps it,
/// without the text, its UTF-8 or its base64 ever being whole anywhere:
/// each piece written is encoded to UTF-8, then base64, into blocks of at
/// most 64 KB that are never copied (so the base64 is held once, never
/// doubled by a growing buffer), their total never larger than [policy]
/// lets the wire be. The wire bytes are counted as they grow; once they are
/// over [ClipboardPolicy.maxOsc52WireBytes] the writer is [refused], drops what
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
  // the base64, in blocks that are never copied: the finished ones, and the
  // one being filled, [_at] characters of it
  final _blocks = <Uint8List>[];
  var _block = Uint8List(0);
  var _at = 0;
  // base64 characters so far, the bytes of UTF-8 so far, and the up to two
  // of them that wait for their group of three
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
    if (_at == _block.length) {
      if (_at > 0) {
        _blocks.add(_block);
      }
      _block = Uint8List(
        _length < 1024
            ? 1024
            : _length < _maxBlock
            ? _length
            : _maxBlock,
      );
      _at = 0;
      _noteSize(_block.length);
    }
    _block[_at++] = char;
    _length++;
  }

  void _refuse() {
    _refused = true;
    _blocks.clear();
    _block = Uint8List(0);
    _at = 0;
    _length = 0;
  }

  /// The sequence to write, as bytes, or null when it is [refused]. The
  /// writer takes no more text after it. One buffer the size of the wire:
  /// [finishChunks] is the same bytes without it.
  Uint8List? finish() {
    final chunks = finishChunks();
    if (chunks == null) {
      return null;
    }
    final out = Uint8List(_wireLength(_length));
    _noteSize(out.length);
    var at = 0;
    for (final c in chunks) {
      out.setRange(at, at += c.length, c);
    }
    return out;
  }

  /// The sequence to write, in order, as pieces of at most 64 KB that
  /// make the bytes [finish] answers, or null when it is [refused]. The
  /// pieces are the writer's blocks: the wire is never copied whole, and
  /// each piece is the receiver's (the screen's are made as they are taken).
  /// The writer takes no more text after it.
  Iterable<Uint8List>? finishChunks() {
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
    final base64 = [
      ..._blocks,
      if (_at > 0) Uint8List.sublistView(_block, 0, _at),
    ];
    _blocks.clear();
    _block = Uint8List(0);
    Uint8List ascii(String s) => Uint8List.fromList(s.codeUnits);
    List<Uint8List> sequence({required bool bel, required bool doubled}) => [
      ascii(doubled ? '\x1b\x1b]52;c;' : '\x1b]52;c;'),
      ...base64,
      ascii(
        bel
            ? '\x07'
            : doubled
            ? '\x1b\x1b\\'
            : '\x1b\\',
      ),
    ];
    return switch (multiplexer) {
      Multiplexer.none => sequence(bel: false, doubled: false),
      Multiplexer.tmux => [
        ...sequence(bel: false, doubled: false),
        ascii('\x1bPtmux;'),
        ...sequence(bel: false, doubled: true),
        ascii('\x1b\\'),
      ],
      Multiplexer.screen => _screenPieces(sequence(bel: true, doubled: false)),
    };
  }

  // the sequence in pieces of 252 bytes, each in its own DCS, 256 of them
  // to a chunk, made as the chunks are taken
  Iterable<Uint8List> _screenPieces(List<Uint8List> inner) sync* {
    var part = 0;
    var from = 0;
    var left = 8 + _length;
    while (left > 0) {
      final pieces = (left + 251) ~/ 252;
      final take = pieces < 256 ? pieces : 256;
      final chunk = Uint8List(
        left < take * 252 ? left + 4 * take : take * 256,
      );
      var at = 0;
      for (var k = 0; k < take; k++) {
        chunk[at++] = 0x1b;
        chunk[at++] = 0x50;
        var want = left < 252 ? left : 252;
        left -= want;
        while (want > 0) {
          final src = inner[part];
          final n = src.length - from < want ? src.length - from : want;
          chunk.setRange(at, at + n, src, from);
          at += n;
          from += n;
          want -= n;
          if (from == src.length) {
            part++;
            from = 0;
          }
        }
        chunk[at++] = 0x1b;
        chunk[at++] = 0x5c;
      }
      yield chunk;
    }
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
