/// A terminfo entry as `infocmp -1 -x` prints it, and the strings it holds.
library;

/// How a capability's value is typed.
enum CapKind {
  /// Present or not (`am`).
  boolean,

  /// A number (`colors#0x100`).
  number,

  /// A string, in terminfo's escapes (`cup=\E[%i%p1%d;%p2%dH`).
  string,
}

/// One capability of an entry.
final class Cap {
  /// The capability [name] of [kind]; [raw] is the value as `infocmp` prints
  /// it (empty for a boolean).
  const Cap(this.name, this.kind, this.raw);

  /// The name, such as `cup` or `kf13`.
  final String name;

  /// Boolean, number or string.
  final CapKind kind;

  /// The value as `infocmp -1 -x` prints it.
  final String raw;

  /// A string capability's bytes, the escapes of [raw] resolved (`\E` as
  /// ESC, `^G` as BEL, `\200` as the byte) and the padding left in.
  String get value => unescapeTerminfo(raw);

  /// A number capability's value.
  int get number => int.parse(raw);

  /// Whether this is a key capability: `kcuu1`, `kf5`, `kDC5`, `kmous`, the
  /// names ncurses lists as keys.
  bool get isKey => name.length > 1 && name[0] == 'k' && kind == CapKind.string;
}

/// Resolves the escapes of a terminfo string: `\E` and `\e` ESC, `\n` `\l`
/// `\r` `\t` `\b` `\f`, `\s` space, `\^`, `\\`, `\,`, `\:`, `\NNN` octal,
/// `^X` the control character of X (`^?` is DEL).
String unescapeTerminfo(String s) {
  final out = StringBuffer();
  var i = 0;
  while (i < s.length) {
    final c = s[i++];
    if (c == '^' && i < s.length) {
      final x = s.codeUnitAt(i++);
      out.writeCharCode(x == 0x3f ? 0x7f : x & 0x1f);
    } else if (c == r'\' && i < s.length) {
      final e = s[i++];
      switch (e) {
        case 'E' || 'e':
          out.write('\x1b');
        case 'n' || 'l':
          out.write('\n');
        case 'r':
          out.write('\r');
        case 't':
          out.write('\t');
        case 'b':
          out.write('\b');
        case 'f':
          out.write('\f');
        case 's':
          out.write(' ');
        case '0' || '1' || '2' || '3' || '4' || '5' || '6' || '7':
          var n = int.parse(e);
          for (var k = 0; k < 2 && i < s.length; k++) {
            final d = s.codeUnitAt(i);
            if (d < 0x30 || d > 0x37) {
              break;
            }
            n = n * 8 + d - 0x30;
            i++;
          }
          out.writeCharCode(n);
        default:
          out.write(e); // \^ \\ \, \: and the rest as themselves
      }
    } else {
      out.write(c);
    }
  }
  return out.toString();
}

/// The capabilities of the entry in [infocmp], the output of `infocmp -1
/// -x NAME`, in the order it lists them.
List<Cap> parseInfocmp(String infocmp) {
  final caps = <Cap>[];
  for (final line in infocmp.split('\n')) {
    if (!line.startsWith('\t')) {
      continue;
    }
    var body = line.trim();
    if (body.endsWith(',')) {
      body = body.substring(0, body.length - 1);
    }
    final eq = body.indexOf('=');
    final hash = body.indexOf('#');
    if (eq > 0 && (hash < 0 || eq < hash)) {
      caps.add(
        Cap(body.substring(0, eq), CapKind.string, body.substring(eq + 1)),
      );
    } else if (hash > 0) {
      final raw = body.substring(hash + 1);
      final n = raw.startsWith('0x')
          ? int.parse(raw.substring(2), radix: 16)
          : int.parse(raw);
      caps.add(Cap(body.substring(0, hash), CapKind.number, '$n'));
    } else {
      caps.add(Cap(body, CapKind.boolean, ''));
    }
  }
  return caps;
}
