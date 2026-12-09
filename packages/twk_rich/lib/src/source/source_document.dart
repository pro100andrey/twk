/// Text kept as it came, with an index of its lines: [SourceDocument].
library;

import 'dart:convert';
import 'dart:typed_data';

import 'line_source.dart';

// Examples can assume:
// import 'dart:convert';

/// Source text read by line without being split.
///
/// One pass over the text builds the index, an [Int32List] of where each
/// line starts (four bytes a line); no line is a string until [line] is
/// asked for it, and the strings of the last [cacheLines] lines asked for
/// are kept. A line break is `\n` or `\r\n` (a `\r` before `\n` or at the
/// end of the text is not part of the line, any other is); text that ends
/// in one ends in an empty line, so there is always a line.
///
/// A document is [SourceDocument.fromString] or [SourceDocument.fromUtf8]:
/// the second keeps the bytes of a file as they were read and decodes the
/// lines in view, so a file of a hundred thousand lines costs its bytes and
/// 400 KB. Whichever it is made from, the offsets inside a line are UTF-16
/// code units of [line] (the index of a UTF-8 document is of bytes, kept to
/// itself), and a line of ASCII is read without a string: [lineLength],
/// [codeUnitAt], [lineHash] and [lineEquals] work on the text.
///
/// The text does not change; a document of other text is another one.
///
/// ```dart
/// final doc = SourceDocument.fromUtf8(utf8.encode('a\r\nб\n'));
/// doc.lineCount; // 3, the last empty
/// doc.line(1); // 'б'
/// doc.slice(0, 2); // 'a\r\nб', as it was
/// ```
final class SourceDocument implements LineSource {
  /// The lines of [text], their strings kept as far as [cacheLines].
  SourceDocument.fromString(String text, {this.cacheLines = defaultCacheLines})
    : _text = text,
      _bytes = null,
      _ascii = false {
    _starts = _indexString(text);
  }

  /// The lines of [bytes] as UTF-8, a malformed sequence read as U+FFFD.
  /// The bytes are not copied: they must not change.
  SourceDocument.fromUtf8(
    Uint8List bytes, {
    this.cacheLines = defaultCacheLines,
  }) : _text = null,
       _bytes = bytes,
       _ascii = _isAscii(bytes) {
    _starts = _indexBytes(bytes);
  }

  /// How many line strings a document keeps unless told.
  static const defaultCacheLines = 1024;

  /// How many line strings are kept at most.
  final int cacheLines;

  final String? _text;
  final Uint8List? _bytes;
  // whether the bytes are all below 0x80, so that a byte is a code unit
  final bool _ascii;

  // where each line starts, and past the last one the length + 1: the line
  // break every line is taken to end at
  late final Int32List _starts;

  final _cache = <int, String>{};
  var _made = 0;

  static bool _isAscii(Uint8List bytes) {
    var or = 0;
    for (var i = 0; i < bytes.length; i++) {
      or |= bytes[i];
    }
    return or < 0x80;
  }

  static Int32List _indexString(String text) {
    final length = text.length;
    RangeError.checkValueInInterval(length, 0, 0x7ffffffe, 'length');
    var lines = 1;
    for (var i = 0; i < length; i++) {
      if (text.codeUnitAt(i) == 0x0a) {
        lines++;
      }
    }
    final starts = Int32List(lines + 1);
    var n = 1;
    for (var i = 0; i < length; i++) {
      if (text.codeUnitAt(i) == 0x0a) {
        starts[n++] = i + 1;
      }
    }
    starts[lines] = length + 1;
    return starts;
  }

  static Int32List _indexBytes(Uint8List bytes) {
    final length = bytes.length;
    RangeError.checkValueInInterval(length, 0, 0x7ffffffe, 'length');
    var lines = 1;
    for (var i = 0; i < length; i++) {
      if (bytes[i] == 0x0a) {
        lines++;
      }
    }
    final starts = Int32List(lines + 1);
    var n = 1;
    for (var i = 0; i < length; i++) {
      if (bytes[i] == 0x0a) {
        starts[n++] = i + 1;
      }
    }
    starts[lines] = length + 1;
    return starts;
  }

  /// Whether the document is a string, so that [text], [lineStart] and
  /// [lineEnd] read its lines in place.
  bool get hasText => _text != null;

  /// Where line [index] starts in [text].
  int lineStart(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    return _starts[index];
  }

  /// Where line [index] ends in [text], before its line break.
  int lineEnd(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    return _end(index);
  }

  /// The bytes the index takes: four a line, and four more.
  int get indexBytes => _starts.lengthInBytes;

  /// How many line strings were made so far: those asked for through
  /// [line] that the cache did not hold. [lineLength], [codeUnitAt],
  /// [lineHash] and [lineEquals] make none on a line of ASCII.
  int get linesMade => _made;

  /// Whether every character is ASCII, so that no line needs decoding to
  /// be read.
  bool get isAscii => _bytes == null ? _stringIsAscii : _ascii;

  late final bool _stringIsAscii = _checkAscii();

  bool _checkAscii() {
    final text = _text!;
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) >= 0x80) {
        return false;
      }
    }
    return true;
  }

  @override
  int get lineCount => _starts.length - 1;

  // where the text of line [index] ends: before its `\n` and the `\r` of it
  int _end(int index) {
    final end = _starts[index + 1] - 1;
    if (end > _starts[index]) {
      final before = _bytes == null
          ? _text!.codeUnitAt(end - 1)
          : _bytes[end - 1];
      if (before == 0x0d) {
        return end - 1;
      }
    }
    return end;
  }

  /// Whether line [index] is ASCII: its code units are its bytes, and no
  /// string is needed to read it.
  bool isAsciiLine(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final bytes = _bytes;
    if (bytes == null || _ascii) {
      return bytes != null || _stringLineIsAscii(index);
    }
    for (var i = _starts[index], e = _end(index); i < e; i++) {
      if (bytes[i] >= 0x80) {
        return false;
      }
    }
    return true;
  }

  bool _stringLineIsAscii(int index) {
    final text = _text!;
    for (var i = _starts[index], e = _end(index); i < e; i++) {
      if (text.codeUnitAt(i) >= 0x80) {
        return false;
      }
    }
    return true;
  }

  @override
  String line(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final kept = _cache.remove(index);
    if (kept != null) {
      _cache[index] = kept;
      return kept;
    }
    final made = _make(index);
    _cache[index] = made;
    if (_cache.length > cacheLines) {
      _cache.remove(_cache.keys.first);
    }
    return made;
  }

  @override
  String readLine(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    return _cache[index] ?? _make(index);
  }

  String _make(int index) {
    final start = _starts[index];
    final end = _end(index);
    final bytes = _bytes;
    final String made;
    if (bytes == null) {
      made = _text!.substring(start, end);
    } else if (_ascii) {
      made = String.fromCharCodes(bytes, start, end);
    } else {
      made = utf8.decode(
        Uint8List.sublistView(bytes, start, end),
        allowMalformed: true,
      );
    }
    _made++;
    return made;
  }

  @override
  int lineLength(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    if (_bytes == null || _ascii || isAsciiLine(index)) {
      return _end(index) - _starts[index];
    }
    return line(index).length;
  }

  /// The UTF-16 code unit at [offset] of line [index]. Constant time for a
  /// document of a string or of ASCII; in a UTF-8 document with other
  /// characters, a line of ASCII is found out first (time of its length), and
  /// one that is not is decoded ([line]).
  int codeUnitAt(int index, int offset) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final bytes = _bytes;
    if (bytes == null || _ascii) {
      final at = _starts[index] + offset;
      if (offset < 0 || at >= _end(index)) {
        throw RangeError.range(offset, 0, _end(index) - _starts[index] - 1);
      }
      return _unit(at);
    }
    if (isAsciiLine(index)) {
      RangeError.checkValueInInterval(
        offset,
        0,
        _end(index) - _starts[index] - 1,
        'offset',
      );
      return bytes[_starts[index] + offset];
    }
    return line(index).codeUnitAt(offset);
  }

  /// The bytes of line [index] as a view, no copy, when the document is of
  /// UTF-8 and the line is ASCII, so that they are its code units; null
  /// otherwise.
  Uint8List? asciiBytes(int index) {
    final bytes = _bytes;
    if (bytes == null || !(_ascii || isAsciiLine(index))) {
      return null;
    }
    return Uint8List.sublistView(bytes, _starts[index], _end(index));
  }

  /// The columns of line [index] when it is plain: printable ASCII and tabs
  /// only, each tab as far as the next multiple of [tabWidth]; null for a
  /// line with any other character, which a segmenter measures. Read in
  /// place, from the bytes or the string, and makes no string.
  int? plainColumns(int index, int tabWidth) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final bytes = _bytes;
    final text = _text;
    var column = 0;
    for (var i = _starts[index], e = _end(index); i < e; i++) {
      final c = bytes == null ? text!.codeUnitAt(i) : bytes[i];
      if (c == 0x09) {
        column += tabWidth - column % tabWidth;
      } else if (c < 0x20 || c >= 0x7f) {
        return null;
      } else {
        column++;
      }
    }
    return column;
  }

  /// A hash of the code units of line [index], the same for equal text
  /// however the document is made. Makes no string for a line of ASCII.
  int lineHash(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    var h = 0x811c9dc5;
    final bytes = _bytes;
    if (bytes != null && (_ascii || isAsciiLine(index))) {
      for (var i = _starts[index], e = _end(index); i < e; i++) {
        h = ((h ^ bytes[i]) * 0x01000193) & 0xffffffff;
      }
    } else if (bytes == null) {
      final text = _text!;
      for (var i = _starts[index], e = _end(index); i < e; i++) {
        h = ((h ^ text.codeUnitAt(i)) * 0x01000193) & 0xffffffff;
      }
    } else {
      final text = line(index);
      for (var i = 0; i < text.length; i++) {
        h = ((h ^ text.codeUnitAt(i)) * 0x01000193) & 0xffffffff;
      }
    }
    return h;
  }

  /// Whether line [index] is the text of line [otherIndex] of [other].
  /// Makes no string where both lines are ASCII, or both are strings.
  bool lineEquals(int index, SourceDocument other, int otherIndex) {
    final length = lineLength(index);
    if (length != other.lineLength(otherIndex)) {
      return false;
    }
    if (_bytes != null && !(_ascii || isAsciiLine(index)) ||
        other._bytes != null &&
            !(other._ascii || other.isAsciiLine(otherIndex))) {
      return line(index) == other.line(otherIndex);
    }
    final a = _starts[index];
    final b = other._starts[otherIndex];
    for (var i = 0; i < length; i++) {
      if (_unit(a + i) != other._unit(b + i)) {
        return false;
      }
    }
    return true;
  }

  int _unit(int at) => _bytes == null ? _text!.codeUnitAt(at) : _bytes[at];

  /// The text of lines [first] up to [end] as it is, the line breaks
  /// between them as they were (a `\r\n` stays one) and none after the
  /// last: of every line, [text].
  String slice(int first, int end) {
    RangeError.checkValidRange(first, end, lineCount);
    if (first == end) {
      return '';
    }
    final from = _starts[first];
    final to = _end(end - 1);
    final bytes = _bytes;
    if (bytes == null) {
      return _text!.substring(from, to);
    }
    final view = Uint8List.sublistView(bytes, from, to);
    return _ascii
        ? String.fromCharCodes(view)
        : utf8.decode(view, allowMalformed: true);
  }

  /// The whole text as it was read.
  String get text =>
      _bytes == null ? _text! : utf8.decode(_bytes, allowMalformed: true);

  @override
  String toString() => 'SourceDocument($lineCount lines)';
}
