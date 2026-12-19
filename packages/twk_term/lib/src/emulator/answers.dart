/// What the emulator answers a program that asks what the terminal can do:
/// XTGETTCAP, the capabilities by name, and the policy that says which of
/// the answers it gives.
library;

import 'tcap_table.dart';

/// The name XTVERSION answers with unless an [AnswersPolicy] says another.
const defaultVersion = 'twk_term 0.5.0';

/// What the emulator does with an OSC 4, 10, 11 or 12 query of a color
/// (`?` where a color would be).
enum ColorQueries {
  /// Answers from its own palette and default colors.
  answer,

  /// Says nothing and tells nobody, as a terminal that does not know the
  /// query.
  deny,

  /// Says nothing and tells the host with a `ColorQueryRequested`, which
  /// answers with `TerminalEmulator.answerColorQuery`: the colors are the
  /// host's (its theme), not the emulator's.
  event,
}

/// Which of its answers an emulator gives: what a host that wants a
/// terminal that does less, or tells more, sets. The default is what the
/// emulator has always answered, byte for byte.
///
/// A denied answer is what a terminal that does not know the query says:
/// nothing, or, for DECRQM, "not recognised" (0), the mode being left
/// alone by DECSET and DECRST as well.
final class AnswersPolicy {
  /// A policy that answers everything the emulator knows, as no policy does.
  const AnswersPolicy({
    this.unrecognisedModes = const {},
    this.inBandResize = false,
    this.deviceAttributes = true,
    this.colorQueries = ColorQueries.answer,
    this.version = defaultVersion,
    this.cellSize = true,
    this.kittyKeyboard = true,
  });

  /// The private modes (DECSET numbers) that are not recognised: DECRQM
  /// says 0 for each, setting or resetting it does nothing, and a program
  /// that asked is told what a terminal without the mode tells it (2026,
  /// 2027 and 2031 here are the ones the emulator has; 69 and others it has
  /// not are the same as unknown already).
  final Set<int> unrecognisedModes;

  /// Whether DEC mode 2048 (in-band resize) is recognised: a program that
  /// sets it is sent `CSI 48 ; rows ; cols ; height ; width t` at once and
  /// at each size change, the pixels 0 where the cell's size is not known.
  /// Off, the mode is unknown as it has always been (DECRQM says 0).
  final bool inBandResize;

  /// Whether DA1 (`CSI c`) is answered.
  final bool deviceAttributes;

  /// What a query of a color is answered with.
  final ColorQueries colorQueries;

  /// The name XTVERSION (`CSI > q`) answers with, as `DCS > | name ST`; null,
  /// no answer.
  final String? version;

  /// Whether the cell's size in pixels is told (where it is known): `CSI 16
  /// t` and `CSI 14 t` (the window in pixels, the cells times the cell) are
  /// answered, and the pixel fields of an in-band resize report (DEC 2048)
  /// are 0. Off, a program cannot derive the cell from any of them.
  final bool cellSize;

  /// Whether the kitty keyboard protocol is spoken: `CSI ? u` is answered
  /// with the flags and `CSI > u`, `CSI < u` and `CSI = u` change them. Off,
  /// as in a terminal without the protocol: the query is not answered and
  /// the others are ignored, so a program sees no flags and keeps sending
  /// the legacy keys.
  final bool kittyKeyboard;
}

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
