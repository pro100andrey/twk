import 'dart:typed_data';

/// The bytes a base64 text [text] (at [start]) stands for, or `null` where it
/// is not base64: padding is optional, white space (a line break an encoder
/// wrapped at) is skipped, and nothing may follow the padding.
Uint8List? base64Bytes(Uint8List text, [int start = 0]) {
  var n = 0;
  for (var i = start; i < text.length; i++) {
    final c = text[i];
    if (c != 0x20 && c != 0x0A && c != 0x0D && c != 0x09) {
      n++;
    }
  }
  var padding = 0;
  var end = text.length;
  while (end > start) {
    final c = text[end - 1];
    if (c == 0x3D) {
      padding++;
      n--;
    } else if (c != 0x20 && c != 0x0A && c != 0x0D && c != 0x09) {
      break;
    }
    end--;
  }
  if (padding > 2 || n % 4 == 1) {
    return null;
  }
  final out = Uint8List(n * 3 ~/ 4);
  var acc = 0;
  var bits = 0;
  var o = 0;
  for (var i = start; i < end; i++) {
    final c = text[i];
    final int v;
    if (c >= 0x41 && c <= 0x5A) {
      v = c - 0x41;
    } else if (c >= 0x61 && c <= 0x7A) {
      v = c - 0x61 + 26;
    } else if (c >= 0x30 && c <= 0x39) {
      v = c - 0x30 + 52;
    } else if (c == 0x2B || c == 0x2D) {
      v = 62;
    } else if (c == 0x2F || c == 0x5F) {
      v = 63;
    } else if (c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09) {
      continue;
    } else {
      return null;
    }
    acc = (acc << 6 | v) & 0xFFFFFF;
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      out[o++] = acc >> bits & 0xFF;
    }
  }
  return out;
}

/// A kitty graphics command, as the APC `G` string carries it: `key=value`
/// controls, then `;` and the base64 payload.
final class KittyGraphics {
  const KittyGraphics._(this.keys, this._payloadAt, this._string);

  /// Parses [string], what follows the `G` of the APC
  /// (`ImageCommand.payload` of a kitty command). A control without `=` is
  /// skipped.
  factory KittyGraphics.parse(Uint8List string) {
    var end = 0;
    while (end < string.length && string[end] != 0x3B) {
      end++;
    }
    final keys = <String, String>{};
    var from = 0;
    while (from < end) {
      var to = from;
      while (to < end && string[to] != 0x2C) {
        to++;
      }
      var eq = from;
      while (eq < to && string[eq] != 0x3D) {
        eq++;
      }
      if (eq < to) {
        keys[String.fromCharCodes(string, from, eq)] = String.fromCharCodes(
          string,
          eq + 1,
          to,
        );
      }
      from = to + 1;
    }
    return KittyGraphics._(keys, end < string.length ? end + 1 : end, string);
  }

  /// The controls by key (`a`, `f`, `s`, `v`, `o`, `m`, `t`, `i`, `p`, `c`,
  /// `r`, ...), the last of a repeated key winning.
  final Map<String, String> keys;

  final int _payloadAt;
  final Uint8List _string;

  /// The control [key] as a number, or [or] where it is absent or not one.
  int number(String key, [int or = 0]) => int.tryParse(keys[key] ?? '') ?? or;

  /// The action (`a`): `t` transmit, `T` transmit and display, `q` query, `p`
  /// put, `d` delete, ... `t` where it is absent.
  String get action => keys['a'] ?? 't';

  /// The payload's bytes, base64 decoded; `null` where it is not base64,
  /// empty where there is none.
  Uint8List? get data => base64Bytes(_string, _payloadAt);
}

/// An iTerm2 inline file, `OSC 1337 ; File=args:base64`.
final class ITerm2File {
  const ITerm2File._(this.args, this._dataAt, this._string);

  /// Parses [string], the whole OSC string (`ImageCommand.payload` of an
  /// iTerm2 command, `1337;File=` first), or returns `null` where it is not
  /// a `File=` string with a `:`.
  static ITerm2File? parse(Uint8List string) {
    const prefix = '1337;File=';
    if (string.length < prefix.length) {
      return null;
    }
    for (var i = 0; i < prefix.length; i++) {
      if (string[i] != prefix.codeUnitAt(i)) {
        return null;
      }
    }
    var colon = prefix.length;
    while (colon < string.length && string[colon] != 0x3A) {
      colon++;
    }
    if (colon >= string.length) {
      return null;
    }
    final args = <String, String>{};
    var from = prefix.length;
    while (from < colon) {
      var to = from;
      while (to < colon && string[to] != 0x3B) {
        to++;
      }
      var eq = from;
      while (eq < to && string[eq] != 0x3D) {
        eq++;
      }
      if (eq < to) {
        args[String.fromCharCodes(string, from, eq)] = String.fromCharCodes(
          string,
          eq + 1,
          to,
        );
      }
      from = to + 1;
    }
    return ITerm2File._(args, colon + 1, string);
  }

  /// The arguments before the `:` (`name`, `size`, `width`, `height`,
  /// `preserveAspectRatio`, `inline`, ...), values as they were written.
  final Map<String, String> args;

  final int _dataAt;
  final Uint8List _string;

  /// Whether the file is to be shown (`inline=1`) and not saved.
  bool get inline => args['inline'] == '1';

  /// The file's bytes, base64 decoded, or `null` where it is not base64.
  Uint8List? get data => base64Bytes(_string, _dataAt);
}
