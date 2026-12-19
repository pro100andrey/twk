/// terminfo's parameter expansion (`tparm`): what a capability such as `cup`
/// becomes for its parameters.
library;

/// Expands the capability string [cap] (already unescaped, see
/// `unescapeTerminfo`) with [params], each an `int` or a `String` (`%s`
/// takes strings, `%d` and the arithmetic integers; a string where an
/// integer is wanted is 0, as in ncurses). Padding (`$<...>`) is dropped.
///
/// Understood: `%%`, `%c`, `%s`, `%d` and the printf forms (`%2d`, `%02d`,
/// `%x`, `%X`, `%o`, `%2.2X`, `%:-5d`), `%p1` to `%p9`, `%P` and `%g` (the
/// variables a to z, A to Z), `%'c'`, `%{n}`, `%l`, `%i`, the operators
/// `+ - * / m & | ^ = > < A O ! ~` and `%? ... %t ... %e ... %;`.
String tparm(String cap, [List<Object> params = const []]) {
  final p = List<Object>.generate(
    9,
    (i) => i < params.length ? params[i] : 0,
  );
  final out = StringBuffer();
  final stack = <Object>[];
  final vars = <String, Object>{};
  int num(Object o) => o is int ? o : 0;
  Object pop() => stack.isEmpty ? 0 : stack.removeLast();

  // Skips from [from] to the `%e` or `%;` of the conditional it is in; the
  // index after it. [stopAtElse] false skips to its `%;` alone.
  int skip(int from, {required bool stopAtElse}) {
    var i = from;
    var depth = 0;
    while (i < cap.length) {
      if (cap[i] == '%' && i + 1 < cap.length) {
        final c = cap[i + 1];
        i += 2;
        if (c == '?') {
          depth++;
        } else if (c == ';') {
          if (depth == 0) {
            return i;
          }
          depth--;
        } else if (c == 'e' && depth == 0 && stopAtElse) {
          return i;
        } else if (c == "'") {
          i += 2; // 'c' (the quote and the char; the closing quote below)
        } else if (c == '{') {
          while (i < cap.length && cap[i] != '}') {
            i++;
          }
          i++;
        }
      } else {
        i++;
      }
    }
    return i;
  }

  var i = 0;
  while (i < cap.length) {
    final ch = cap[i];
    if (ch == r'$' && i + 1 < cap.length && cap[i + 1] == '<') {
      final end = cap.indexOf('>', i);
      if (end > 0) {
        i = end + 1;
        continue;
      }
    }
    if (ch != '%') {
      out.write(ch);
      i++;
      continue;
    }
    i++;
    if (i >= cap.length) {
      break;
    }
    final c = cap[i++];
    switch (c) {
      case '%':
        out.write('%');
      case 'c':
        final v = pop();
        out.writeCharCode(v is int ? v : 0);
      case 's':
        final v = pop();
        out.write(v);
      case 'p':
        stack.add(p[cap.codeUnitAt(i++) - 0x31]);
      case 'P':
        vars[cap[i++]] = pop();
      case 'g':
        stack.add(vars[cap[i++]] ?? 0);
      case "'":
        stack.add(cap.codeUnitAt(i));
        i += 2;
      case '{':
        final end = cap.indexOf('}', i);
        stack.add(int.parse(cap.substring(i, end)));
        i = end + 1;
      case 'l':
        final v = pop();
        stack.add(v is String ? v.length : v.toString().length);
      case 'i':
        for (var k = 0; k < 2; k++) {
          if (p[k] is int) {
            p[k] = (p[k] as int) + 1;
          }
        }
      case '+' || '-' || '*' || '/' || 'm' || '&' || '|' || '^':
        final b = num(pop());
        final a = num(pop());
        stack.add(switch (c) {
          '+' => a + b,
          '-' => a - b,
          '*' => a * b,
          '/' => b == 0 ? 0 : a ~/ b,
          // C's % and / (ncurses lib_tparm.c): the remainder takes the sign of the
          // dividend, the quotient truncates; both 0 for a zero divisor.
          'm' => b == 0 ? 0 : a.remainder(b),
          '&' => a & b,
          '|' => a | b,
          _ => a ^ b,
        });
      case '=' || '>' || '<' || 'A' || 'O':
        final b = num(pop());
        final a = num(pop());
        stack.add(
          switch (c) {
                '=' => a == b,
                '>' => a > b,
                '<' => a < b,
                'A' => a != 0 && b != 0,
                _ => a != 0 || b != 0,
              }
              ? 1
              : 0,
        );
      case '!':
        stack.add(num(pop()) == 0 ? 1 : 0);
      case '~':
        stack.add(~num(pop()));
      case '?':
        break;
      case 't':
        if (num(pop()) == 0) {
          i = skip(i, stopAtElse: true);
        }
      case 'e':
        i = skip(i, stopAtElse: false);
      case ';':
        break;
      default:
        // %[:flags][width][.precision](d|o|x|X|s)
        final start = i - 1;
        var j = start;
        if (cap[j] == ':') {
          j++;
        }
        while (j < cap.length && '-+# 0123456789.'.contains(cap[j])) {
          j++;
        }
        if (j >= cap.length || !'doxXs'.contains(cap[j])) {
          throw FormatException('tparm: bad % at $start of $cap');
        }
        final spec = cap.substring(cap[start] == ':' ? start + 1 : start, j);
        final conv = cap[j];
        i = j + 1;
        final v = pop();
        out.write(_format(spec, conv, v));
    }
  }
  return out.toString();
}

String _format(String spec, String conv, Object v) {
  var flags = spec;
  var left = false;
  var zero = false;
  var plus = false;
  var space = false;
  while (flags.isNotEmpty && '-+# 0'.contains(flags[0])) {
    switch (flags[0]) {
      case '-':
        left = true;
      case '0':
        zero = true;
      case '+':
        plus = true;
      case ' ':
        space = true;
    }
    flags = flags.substring(1);
  }
  final parts = flags.split('.');
  final width = parts[0].isEmpty ? 0 : int.parse(parts[0]);
  final precision = parts.length > 1 && parts[1].isNotEmpty
      ? int.parse(parts[1])
      : parts.length > 1
      ? 0
      : null;
  var s = switch (conv) {
    's' => v.toString(),
    'd' => (v is int ? v : 0).toString(),
    // C's printf of an int: %o, %x and %X print it unsigned, 32 bits
    'o' => ((v is int ? v : 0) & 0xFFFFFFFF).toRadixString(8),
    'x' => ((v is int ? v : 0) & 0xFFFFFFFF).toRadixString(16),
    _ => ((v is int ? v : 0) & 0xFFFFFFFF).toRadixString(16).toUpperCase(),
  };
  if (conv == 's') {
    if (precision != null && s.length > precision) {
      s = s.substring(0, precision);
    }
  } else {
    final neg = s.startsWith('-');
    var digits = neg ? s.substring(1) : s;
    if (precision != null) {
      digits = digits.padLeft(precision, '0');
    }
    final sign = neg
        ? '-'
        : plus && conv == 'd'
        ? '+'
        : space && conv == 'd'
        ? ' '
        : '';
    if (zero && !left && precision == null) {
      digits = digits.padLeft(width - sign.length, '0');
    }
    s = '$sign$digits';
  }
  return left ? s.padRight(width) : s.padLeft(width);
}
