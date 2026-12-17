/// What the emulator answers a program that asks what the terminal can do:
/// XTGETTCAP, and the DECRQM values of the modes it does not implement.
library;

import 'tcap_table.dart';

/// The capabilities by name, termcap names included; a flag is a null value.
/// Built on the first query, not at startup: the table is some three hundred
/// strings that most programs never ask for.
final Map<String, String?> _capabilities = () {
  final m = <String, String?>{};
  for (final e in tcapEntries) {
    final eq = e.indexOf('=');
    if (eq < 0) {
      m[e] = null;
    } else {
      m[e.substring(0, eq)] = e.substring(eq + 1);
    }
  }
  for (final a in tcapAliases) {
    final eq = a.indexOf('=');
    final target = a.substring(eq + 1);
    if (m.containsKey(target)) {
      m[a.substring(0, eq)] = m[target];
    }
  }
  return m;
}();

/// The most names of one XTGETTCAP that are answered, so that a reply is not
/// many times the length of the query.
const maxTcapNames = 256;

/// The reply to the XTGETTCAP query [body], `DCS + q` and the hex-encoded
/// names separated by `;`: for each name one `DCS 1 + r name = value ST`
/// (the value left out for a flag) where the capability is known, one
/// `DCS 0 + r ST` where it is not or the name is not hex. The name is not
/// echoed in the second: the reply goes to the program's input, where a
/// body of control characters would be typed to its line editor.
String xtgettcapReply(String body) {
  final out = StringBuffer();
  var count = 0;
  var start = 0;
  while (true) {
    var end = body.indexOf(';', start);
    if (end < 0) {
      end = body.length;
    }
    if (count++ == maxTcapNames) {
      break;
    }
    final hex = body.substring(start, end);
    final name = _unhex(hex);
    final known = name != null && _capabilities.containsKey(name);
    if (known) {
      final value = _capabilities[name];
      out
        ..write('\x1bP1+r')
        ..write(_hex(name));
      if (value != null) {
        out
          ..write('=')
          ..write(_hex(value));
      }
      out.write('\x1b\\');
    } else {
      out.write('\x1bP0+r\x1b\\');
    }
    if (end >= body.length) {
      break;
    }
    start = end + 1;
  }
  return out.toString();
}

/// The text [hex] encodes, or null where it is not an even number of hex
/// digits or holds a byte beyond ASCII.
String? _unhex(String hex) {
  if (hex.isEmpty || hex.length.isOdd) {
    return null;
  }
  final b = StringBuffer();
  for (var i = 0; i < hex.length; i += 2) {
    final hi = _digit(hex.codeUnitAt(i));
    final lo = _digit(hex.codeUnitAt(i + 1));
    if (hi < 0 || lo < 0 || hi > 7) {
      return null;
    }
    b.writeCharCode(hi << 4 | lo);
  }
  return b.toString();
}

int _digit(int u) => switch (u) {
  >= 0x30 && <= 0x39 => u - 0x30,
  >= 0x41 && <= 0x46 => u - 0x37,
  >= 0x61 && <= 0x66 => u - 0x57,
  _ => -1,
};

String _hex(String s) {
  final b = StringBuffer();
  for (final u in s.codeUnits) {
    b.write(u.toRadixString(16).toUpperCase().padLeft(2, '0'));
  }
  return b.toString();
}
