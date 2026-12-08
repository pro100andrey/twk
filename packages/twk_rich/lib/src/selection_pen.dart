/// How the views of this package draw what a `SelectionArea` selected of
/// them: the area's pen over the pen of the text.
library;

import 'package:twk/twk.dart';

/// [base] merged under [over], as a selection's pen is over the pen of the
/// text: the colors and the link [over] sets win, the attributes of both
/// are drawn, an underline of [over] in place of one of [base].
Pen penOver(Pen base, Pen over) {
  final fg = over.fg != null;
  final bg = over.bg != null;
  final underline = (over.attrs & Attr.underlineMask) != 0;
  return Pen(
    fg: fg ? over.fg : base.fg,
    bg: bg ? over.bg : base.bg,
    fgAlpha: fg ? over.fgAlpha : base.fgAlpha,
    bgAlpha: bg ? over.bgAlpha : base.bgAlpha,
    attrs:
        (underline ? base.attrs & ~Attr.underlineMask : base.attrs) |
        over.attrs,
    underlineColor: over.underlineColor == Color.defaultColor
        ? base.underlineColor
        : over.underlineColor,
    link: over.link ?? base.link,
  );
}

/// A sink that counts the bytes of UTF-8 written to [out], for a copy cut
/// at a number of bytes.
final class CountingSink implements StringSink {
  /// Counts what is written on to [out].
  CountingSink(this.out);

  /// Where it goes.
  final StringSink out;

  /// The bytes of UTF-8 written so far.
  var bytes = 0;

  @override
  void write(Object? object) {
    final s = '$object';
    bytes += _utf8Length(s);
    out.write(s);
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
  void writeln([Object? object = '']) => write('$object\n');
}

int _utf8Length(String s) {
  var n = 0;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c < 0x80) {
      n += 1;
    } else if (c < 0x800) {
      n += 2;
    } else if (c >= 0xD800 && c < 0xDC00 && i + 1 < s.length) {
      n += 4;
      i++;
    } else {
      n += 3;
    }
  }
  return n;
}
