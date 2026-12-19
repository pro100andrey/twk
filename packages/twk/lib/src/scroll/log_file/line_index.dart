/// Where the lines of a file start, and how they are coloured there, kept
/// sparsely: [LineIndex].
library;

import 'dart:convert';
import 'dart:math' show min;
import 'dart:typed_data';

import '../../ansi/escapes.dart';
import '../../ansi/rendition.dart';
import '../../style/style.dart' show Style;

/// The lines of a file, found as its bytes are fed to it in order: the
/// offset at which every [stride]th line starts (a block of lines is the
/// [stride] lines from there), and the style the file's SGR sequences have
/// left on at that offset.
///
/// It is pure: it reads no file. A line ends at a line feed; a line
/// feed within an escape sequence ends the line all the same. 57.5 million
/// lines cost 1.7 MiB of offsets (8 bytes a block, held as doubles, which
/// are exact to 2^53 bytes and exist on every target: `Int64List` does not on
/// the web), and the styles a
/// reference each, 8 bytes more, to one shared object while the file sets
/// no color.
///
/// The styles are what makes a block read from its offset the colors
/// reading from the start would give it: the bytes of a slice with no
/// escape in them are only counted, at the speed of a loop over a byte
/// list; those of a slice with one are read as `AnsiStream` reads them
/// too (a color that is set and not reset stays on lines later), at the
/// speed of that (220 MiB/s where a color is set on every line of a file,
/// against 700 where none is). A sequence that a block boundary falls
/// within, which a line feed in it makes possible, is lost to the block
/// that follows, and one in its 8-bit form (U+009B for CSI) is not followed.
final class LineIndex {
  /// The lines in a block.
  static const stride = 256;

  var _offsets = Float64List(64);
  // the style at the start of each block; null is no style at all
  final _styles = <Style?>[null];
  var _blocks = 1;
  var _lines = 0;
  var _end = 0;
  var _lineStart = 0;

  // where in the slice fed each block start is, for the slice being fed
  final _cuts = <int>[];

  final _sgr = _Sgr();

  /// The lines ended: those with a line feed.
  int get lineCount => _lines;

  /// The bytes fed: where the next [feed] must be at.
  int get end => _end;

  /// The offset of the line being written, the one after the last line
  /// feed; [end] when it has no bytes yet.
  int get lineStart => _lineStart;

  /// The blocks whose offset is known: the block of the line being
  /// written has it when its first line has ended.
  int get blockCount => _blocks;

  /// The offset of the first line of block [n], below [blockCount].
  int offsetOfBlock(int n) {
    assert(n >= 0 && n < _blocks, 'a block known');
    return _offsets[n].toInt();
  }

  /// The style the file's sequences have left on at the first line of
  /// block [n], below [blockCount]; null for none set.
  Style? styleOfBlock(int n) {
    assert(n >= 0 && n < _blocks, 'a block known');
    return _styles[n];
  }

  /// Counts the lines in the first [count] bytes of [bytes], which are the
  /// file's from offset [at], which is [end].
  void feed(Uint8List bytes, int count, int at) {
    assert(at == _end, 'bytes in order');
    var lines = _lines;
    var escape = false;
    var lastLine = -1;
    _cuts.clear();
    for (var i = 0; i < count; i++) {
      final b = bytes[i];
      if (b == 10) {
        lastLine = i;
        if ((++lines & (stride - 1)) == 0) {
          if (_blocks == _offsets.length) {
            _offsets = Float64List(_blocks * 2)..setRange(0, _blocks, _offsets);
          }
          _offsets[_blocks++] = (at + i + 1).toDouble();
          _cuts.add(i + 1);
        }
      } else if (b == 27) {
        escape = true;
      }
    }
    _lines = lines;
    _end = at + count;
    if (lastLine >= 0) {
      _lineStart = at + lastLine + 1;
    }
    if (escape || _sgr.inSequence) {
      var from = 0;
      for (final cut in _cuts) {
        _sgr.read(bytes, from, cut);
        from = cut;
        _styles.add(_sgr.style);
      }
      _sgr.read(bytes, from, count);
    } else {
      final style = _sgr.style;
      for (var k = 0; k < _cuts.length; k++) {
        _styles.add(style);
      }
    }
  }

  /// Forgets everything fed, to start over at the start of a file.
  void reset() {
    _blocks = 1;
    _lines = 0;
    _end = 0;
    _lineStart = 0;
    _styles
      ..clear()
      ..add(null);
    _sgr.reset();
  }
}

/// The style the SGR sequences and links in the bytes it reads leave on.
final class _Sgr {
  _Sgr() {
    _reader = _newReader();
  }

  var _rendition = Rendition();
  late EscapeReader _reader;
  late ByteConversionSink _decoder = _newDecoder();
  Style? _held;

  bool get inSequence => _reader.inSequence;

  EscapeReader _newReader() => EscapeReader(
    text: (_) {},
    control: (_) {},
    csi: (params, last) {
      if (last == 0x6D) {
        _rendition.select(params);
      }
    },
    osc: (string) {
      if (string.startsWith('8;')) {
        final end = string.indexOf(';', 2);
        if (end >= 0) {
          _rendition.link(string.substring(end + 1));
        }
      }
    },
  );

  ByteConversionSink _newDecoder() => const Utf8Decoder(
    allowMalformed: true,
  ).startChunkedConversion(_ReaderSink(_reader));

  /// The style now, the same object while it is the same; null for none.
  Style? get style {
    final now = _rendition.style;
    if (now == const Style()) {
      return null;
    }
    final held = _held;
    return held != null && held == now ? held : _held = now;
  }

  /// Reads [bytes] from [from] to [to]: only the sequences, which are
  /// ASCII, not the text between them, which is skipped.
  void read(Uint8List bytes, int from, int to) {
    var i = from;
    while (i < to) {
      if (!_reader.inSequence) {
        while (i < to && bytes[i] != 0x1B) {
          i++;
        }
        if (i == to) {
          return;
        }
        if (_decoded) {
          // a character the skipped text cut is not the start of the next
          _decoder = _newDecoder();
          _decoded = false;
        }
      }
      final end = min(to, i + _piece);
      var ascii = true;
      for (var k = i; k < end; k++) {
        if (bytes[k] >= 0x80) {
          ascii = false;
          break;
        }
      }
      if (ascii) {
        _reader.read(String.fromCharCodes(bytes, i, end));
      } else {
        _decoded = true;
        _decoder.add(Uint8List.sublistView(bytes, i, end));
      }
      i = end;
    }
  }

  // the bytes read at a time from an escape: a sequence is a few
  static const _piece = 32;

  // whether the decoder has been given bytes since it was made
  var _decoded = false;

  void reset() {
    _rendition = Rendition();
    _reader = _newReader();
    _decoder = _newDecoder();
    _decoded = false;
    _held = null;
  }
}

final class _ReaderSink implements Sink<String> {
  _ReaderSink(this._reader);

  final EscapeReader _reader;

  @override
  void add(String data) => _reader.read(data);

  @override
  void close() {}
}
