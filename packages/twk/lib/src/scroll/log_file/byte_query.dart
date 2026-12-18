/// A plain ASCII search read straight off the bytes of a line, escape
/// sequences and all: [ByteQuery].
///
/// @docImport '../../ansi/stream.dart';
library;

import 'dart:typed_data';

import '../../text/smartcase.dart';

/// What a [ByteQuery] finds in a line.
enum ByteVerdict {
  /// The text of the line contains the pattern.
  found,

  /// It does not.
  absent,

  /// The bytes have something that changes the text in a way the query does
  /// not follow (a carriage return that writes over, a tab where the pattern
  /// has a space, an erase, a control, an escape sequence of another kind):
  /// the line is to be decoded and its text searched.
  unknown,
}

/// A [Smartcase] search whose pattern is printable ASCII, matched against the
/// bytes of a line in one pass without decoding it.
///
/// The text of a line is what [AnsiStream] makes of its bytes: the escape
/// sequences are not in it, so a pattern that a color change falls within
/// still matches (`ab`, a `ESC [ 31 m`, `cd` contains `abcd`). The pass reads
/// the bytes as that text would be read, and has a matcher that goes on
/// across an SGR sequence (`ESC [` parameters `m`) and an OSC (`ESC ]` up to
/// BEL or `ESC \`), which is where the colors and links are; a vertical tab
/// and a form feed are spaces; a carriage return before the line's end, which
/// is a line ending in CRLF, is nothing. Every other control, escape sequence
/// or C1 control makes the line [ByteVerdict.unknown], and so does a tab when
/// the pattern has a space (a tab is spaces in the text). A tab where it does
/// not matter, as a byte that is not the pattern's, is only a mismatch, as
/// the spaces it makes would be; non-ASCII bytes are text that the pattern
/// is not in.
///
/// Known difference: the text of a memory log also ignores the case of the
/// non-ASCII letters whose lower case is an ASCII letter (the Kelvin sign
/// U+212A is `k`); the bytes of such a letter are not read as it.
final class ByteQuery {
  ByteQuery._(this.search, this._needle, this._fail, this._fold, this._space);

  /// The query of [search], or null when its pattern is empty or has a
  /// character that is not printable ASCII.
  static ByteQuery? of(Smartcase search) {
    final p = search.pattern;
    if (p.isEmpty) {
      return null;
    }
    for (final u in p.codeUnits) {
      if (u < 0x20 || u > 0x7E) {
        return null;
      }
    }
    final needle = Uint8List.fromList(p.codeUnits);
    final fail = Uint8List(needle.length);
    var k = 0;
    for (var i = 1; i < needle.length; i++) {
      while (k > 0 && needle[i] != needle[k]) {
        k = fail[k - 1];
      }
      if (needle[i] == needle[k]) {
        k++;
      }
      fail[i] = k;
    }
    final fold = Uint8List(256);
    for (var c = 0; c < 256; c++) {
      fold[c] = search.ignoresCase && c >= 0x41 && c <= 0x5A ? c | 0x20 : c;
    }
    return ByteQuery._(search, needle, fail, fold, p.contains(' '));
  }

  /// The search whose text a line that is [ByteVerdict.unknown] is
  /// decoded for.
  final Smartcase search;

  final Uint8List _needle;
  final Uint8List _fail;
  final Uint8List _fold;
  final bool _space;

  /// Searches the line in [bytes] from [start] to [end] (its line feed not
  /// in it).
  ByteVerdict scan(Uint8List bytes, int start, int end) {
    final needle = _needle;
    final fail = _fail;
    final fold = _fold;
    final m = needle.length;
    var k = 0;
    var hit = false;
    var i = start;
    while (i < end) {
      var c = bytes[i];
      if (c >= 0x20 && c < 0x7F) {
        c = fold[c];
      } else if (c >= 0x80) {
        if (c == 0xC2 && i + 1 < end) {
          final d = bytes[i + 1];
          if (d >= 0x80 && d < 0xA0) {
            return ByteVerdict.unknown;
          }
        }
        k = 0;
        i++;
        continue;
      } else if (c == 0x1B) {
        i = _skip(bytes, i, end);
        if (i < 0) {
          return ByteVerdict.unknown;
        }
        continue;
      } else if (c == 0x09) {
        if (_space) {
          return ByteVerdict.unknown;
        }
        k = 0;
        i++;
        continue;
      } else if (c == 0x0B || c == 0x0C) {
        c = 0x20;
      } else if (c == 0x0D) {
        if (i + 1 < end) {
          return ByteVerdict.unknown;
        }
        i++;
        continue;
      } else {
        return ByteVerdict.unknown;
      }
      while (k > 0 && c != needle[k]) {
        k = fail[k - 1];
      }
      if (c == needle[k]) {
        k++;
        if (k == m) {
          // found, unless what comes after writes over it: the rest of the
          // line is read for that
          hit = true;
          k = 0;
        }
      }
      i++;
    }
    return hit ? ByteVerdict.found : ByteVerdict.absent;
  }

  /// The index after the escape sequence at [i], an SGR or an OSC; -1 for
  /// anything else, or one the line ends within.
  static int _skip(Uint8List bytes, int i, int end) {
    var j = i + 1;
    if (j >= end) {
      return -1;
    }
    final kind = bytes[j++];
    if (kind == 0x5B) {
      while (j < end && bytes[j] >= 0x20 && bytes[j] <= 0x3F) {
        j++;
      }
      return j < end && bytes[j] == 0x6D ? j + 1 : -1;
    }
    if (kind == 0x5D) {
      while (j < end) {
        final d = bytes[j];
        if (d == 0x07) {
          return j + 1;
        }
        if (d == 0x1B) {
          return j + 1 < end && bytes[j + 1] == 0x5C ? j + 2 : -1;
        }
        if (d < 0x20 || d == 0x7F || d == 0xC2) {
          return -1;
        }
        j++;
      }
    }
    return -1;
  }
}
