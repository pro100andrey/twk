/// The `t/*.test` files of libvterm: a line language of commands (capitals),
/// expectations of the callbacks the library makes (lowercase), assertions
/// (`?`) and headings (`!`).
library;

import 'dart:convert';

/// One line of a test file after `$REP` and `$SEQ` are expanded.
sealed class Line {
  const Line(this.number);

  /// The line's number in the file.
  final int number;
}

/// `!name`: a block begins.
final class Heading extends Line {
  /// A heading.
  const Heading(super.number, this.name);

  /// The block's name.
  final String name;
}

/// `PUSH "..."`, `RESET`, `INIT`, `RESIZE 25,80` ...: a command, its [word]
/// and the rest of the line, [arg].
final class Command extends Line {
  /// A command.
  const Command(super.number, this.word, this.arg);

  /// The capitals it begins with.
  final String word;

  /// The rest, trimmed.
  final String arg;

  @override
  String toString() => '$word $arg';
}

/// A lowercase line: a callback the library is expected to make, or an
/// `output` it sends to the program.
final class Expect extends Line {
  /// An expectation.
  const Expect(super.number, this.word, this.arg);

  /// What it begins with: `output`, `putglyph`, `erase` ...
  final String word;

  /// The rest, trimmed.
  final String arg;
}

/// `?name args = value`: a question to the library and its answer.
final class Assertion extends Line {
  /// An assertion.
  const Assertion(super.number, this.what, this.value);

  /// What is asked, `screen_cell 0,0` for instance.
  final String what;

  /// The expected answer.
  final String value;
}

/// The lines of [text], `$REP` and `$SEQ` expanded, comments and blank lines
/// left out.
List<Line> parseLines(String text) {
  final out = <Line>[];
  var n = 0;
  for (final raw in const LineSplitter().convert(text)) {
    n++;
    final line = raw.trimLeft();
    if (line.isEmpty || line.startsWith('#')) {
      continue;
    }
    if (line == '__END__') {
      break;
    }
    _line(out, n, line);
  }
  return out;
}

void _line(List<Line> out, int n, String line) {
  final seq = RegExp(r'\$SEQ\s+(\d+)\s+(\d+):\s*').firstMatch(line);
  if (seq != null) {
    final rest = line.substring(seq.end);
    for (var v = int.parse(seq[1]!); v <= int.parse(seq[2]!); v++) {
      _line(out, n, rest.replaceAll(r'\#', '$v'));
    }
    return;
  }
  final rep = RegExp(r'\$REP\s+(\d+):\s*').firstMatch(line);
  if (rep != null) {
    final rest = line.substring(rep.end);
    for (var i = 0; i < int.parse(rep[1]!); i++) {
      _line(out, n, rest);
    }
    return;
  }
  if (line.startsWith('!')) {
    out.add(Heading(n, line.substring(1).trim()));
    return;
  }
  if (line.startsWith('?')) {
    final eq = line.indexOf(RegExp(r'\s=\s?'));
    if (eq < 0) {
      throw FormatException('line $n: an assertion without =: $line');
    }
    final what = line.substring(1, eq).trim().replaceAll(RegExp(r'\s+'), ' ');
    out.add(
      Assertion(
        n,
        what,
        line.substring(eq).replaceFirst(RegExp(r'^\s=\s*'), '').trim(),
      ),
    );
    return;
  }
  final m = RegExp(r'^([A-Za-z_$-][A-Za-z_0-9-]*)\s*(.*)$').firstMatch(line);
  if (m == null) {
    throw FormatException('line $n: not understood: $line');
  }
  final word = m[1]!;
  if (RegExp(r'^[A-Z]+$').hasMatch(word)) {
    out.add(Command(n, word, m[2]!.trim()));
  } else {
    out.add(Expect(n, word, m[2]!.trim()));
  }
}

/// The bytes Perl makes of the expression [src]: double-quoted strings
/// joined by `.` and repeated by `x N`.
List<int> perlBytes(String src) {
  final p = _Perl(src);
  final bytes = p.expr();
  p.end();
  return bytes;
}

final class _Perl {
  _Perl(this.s);

  final String s;
  var i = 0;

  void ws() {
    while (i < s.length && s[i] == ' ') {
      i++;
    }
  }

  void end() {
    ws();
    if (i != s.length) {
      throw FormatException('after the string: ${s.substring(i)}');
    }
  }

  List<int> expr() {
    var v = term();
    while (true) {
      ws();
      if (i < s.length && s[i] == '.') {
        i++;
        v = [...v, ...term()];
      } else {
        return v;
      }
    }
  }

  List<int> term() {
    ws();
    var v = string();
    ws();
    if (i < s.length && s[i] == 'x') {
      i++;
      ws();
      final st = i;
      while (i < s.length && RegExp('[0-9]').hasMatch(s[i])) {
        i++;
      }
      final n = int.parse(s.substring(st, i));
      v = [for (var k = 0; k < n; k++) ...v];
    }
    return v;
  }

  List<int> string() {
    if (s[i] != '"') {
      throw FormatException('a string was expected at $i of $s');
    }
    i++;
    final out = <int>[];
    while (s[i] != '"') {
      var c = s[i++];
      if (c != r'\') {
        out.addAll(utf8.encode(c));
        continue;
      }
      c = s[i++];
      switch (c) {
        case 'e':
          out.add(0x1b);
        case 'n':
          out.add(0x0a);
        case 'r':
          out.add(0x0d);
        case 't':
          out.add(0x09);
        case 'a':
          out.add(0x07);
        case 'b':
          out.add(0x08);
        case 'f':
          out.add(0x0c);
        case '0':
          out.add(0);
        case 'x':
          if (s[i] == '{') {
            final e = s.indexOf('}', i);
            final cp = int.parse(s.substring(i + 1, e), radix: 16);
            i = e + 1;
            out.addAll(cp < 256 ? [cp] : utf8.encode(String.fromCharCode(cp)));
          } else {
            out.add(int.parse(s.substring(i, i + 2), radix: 16));
            i += 2;
          }
        default:
          out.addAll(utf8.encode(c));
      }
    }
    i++;
    return out;
  }
}

/// A Perl string literal's characters as code points (`"ABC"`), for the
/// assertions that compare text.
List<int> perlRunes(String src) => perlBytes(src);
