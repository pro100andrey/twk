// The text painter's unchecked inner loops, against the checked loops they
// replaced, on random input and the edges.
import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/src/render/text_painter_scan.dart';
import 'package:twk_core/src/surface.dart' show kWide;

/// [breakPlain] as `TextPainter._breakLine` had it for a text without tab
/// stops: (next, [end, endW, soft, last, stop]).
(int, List<int>) breakReference(
  Uint16List kinds,
  Uint32List glyphs,
  int from,
  int n,
  int maxW,
  bool word,
  bool wraps,
) {
  int cellsOf(int i) =>
      (glyphs[i] & kWide) != 0 ? 2 : ((kinds[i] & lineNewline) != 0 ? 0 : 1);
  var w = 0;
  var end = from;
  var endW = 0;
  var brk = -1;
  var brkEnd = from;
  var brkW = 0;
  for (var j = from; j < n;) {
    final kind = kinds[j];
    if ((kind & lineNewline) != 0) {
      return (j + 1, [end, endW, 0, 0, j]);
    }
    final cells = (glyphs[j] & kWide) != 0 ? 2 : 1;
    if (word && (kind & lineSpace) != 0) {
      w += cells;
    } else {
      if (wraps && w + cells > maxW && j > from) {
        if (brk >= 0) {
          return (brk, [brkEnd, brkW, 1, 0, j]);
        }
        var b = j;
        while (b > from && (kinds[b - 1] & lineGlue) != 0) {
          b--;
        }
        if (b == from) {
          b = j;
        }
        var back = 0;
        for (var i = b; i < j; i++) {
          back += cellsOf(i);
        }
        return (b, [b, endW - back, 1, 0, j]);
      }
      w += cells;
      end = j + 1;
      endW = w;
    }
    j++;
    if (word && (kind & lineBreak) != 0) {
      brk = j;
      brkEnd = end;
      brkW = endW;
    }
  }
  return (n, [end, endW, 0, 1, n]);
}

/// [breaksRun] as `TextPainter._breaksIn` had it.
void breaksReference(Uint16List kinds, int n, int from, int to) {
  for (var i = from; i < to; i++) {
    final a = kinds[i] & ~lineBreak;
    kinds[i] = a;
    if (i + 1 >= n) {
      break;
    }
    final b = kinds[i + 1];
    if (((a | b) & lineNewline) != 0 || (a & lineGlue) != 0) {
      continue;
    }
    final bool breaks;
    if ((a & lineSpace) != 0) {
      breaks = (b & lineSpace) == 0;
    } else if ((b & lineSpace) != 0) {
      breaks = false;
    } else if ((a & lineZwsp) != 0) {
      breaks = true;
    } else if ((a & lineHyphen) != 0) {
      breaks =
          i > 0 &&
          (kinds[i - 1] & (lineSpace | lineHyphen | lineNewline)) == 0 &&
          (b & (lineHyphen | lineDigit)) == 0;
    } else {
      breaks =
          (a & b & lineCjk) != 0 &&
          (a & lineCjkOpen) == 0 &&
          (b & lineCjkClose) == 0;
    }
    if (breaks) {
      kinds[i] = a | lineBreak;
    }
  }
}

const List<int> _bits = [
  0,
  0,
  0,
  lineSpace,
  lineSpace,
  lineHyphen,
  lineDigit,
  lineCjk,
  lineCjk | lineCjkClose,
  lineCjk | lineCjkOpen,
  lineNewline,
  lineGlue,
  lineZwsp,
  lineBreak,
];

void main() {
  test('breakPlain breaks every line as the checked loop did', () {
    final rnd = Random(7);
    for (var round = 0; round < 3000; round++) {
      final n = rnd.nextInt(60);
      final kinds = Uint16List(n + 3);
      final glyphs = Uint32List(n + 3);
      for (var i = 0; i < n; i++) {
        kinds[i] =
            _bits[rnd.nextInt(_bits.length)] | (rnd.nextInt(16) << advShift);
        glyphs[i] = 0x41 | (rnd.nextInt(5) == 0 ? kWide : 0);
      }
      final word = rnd.nextBool();
      final wraps = word || rnd.nextBool();
      final maxW = 1 + rnd.nextInt(30);
      for (var from = 0; from <= n; from++) {
        final want = breakReference(kinds, glyphs, from, n, maxW, word, wraps);
        final out = Int32List(lineOutLength);
        final got = breakPlain(kinds, glyphs, from, n, maxW, word, wraps, out);
        expect(got, want.$1, reason: 'round $round from $from');
        expect(out, want.$2, reason: 'round $round from $from');
      }
    }
  });

  test('breakPlain: no cells, an overwide cluster, a line of one cluster', () {
    final kinds = Uint16List(4);
    final glyphs = Uint32List.fromList([kWide, 0x41, 0x41, 0x41]);
    final out = Int32List(lineOutLength);
    expect(breakPlain(kinds, glyphs, 0, 0, 1, true, true, out), 0);
    expect(out, [0, 0, 0, 1, 0]);
    expect(breakPlain(kinds, glyphs, 0, 4, 1, false, true, out), 1);
    expect(out, [1, 2, 1, 0, 1]);
  });

  test('breaksRun marks the breaks as the checked loop did', () {
    final rnd = Random(11);
    for (var round = 0; round < 3000; round++) {
      final n = rnd.nextInt(60);
      final a = Uint16List(n + 2);
      for (var i = 0; i < n + 2; i++) {
        a[i] = _bits[rnd.nextInt(_bits.length)] | (rnd.nextInt(16) << advShift);
      }
      final b = Uint16List.fromList(a);
      final from = n == 0 ? 0 : rnd.nextInt(n);
      final to = from + rnd.nextInt(n - from + 1);
      breaksReference(a, n, from, to);
      breaksRun(b, n, from, to);
      expect(b, a, reason: 'round $round');
    }
  });

  test('asciiRun writes the clusters the scan makes of printable ASCII', () {
    final rnd = Random(3);
    const alphabet = [
      'a',
      'Z',
      ' ',
      '-',
      '0',
      '7',
      '9',
      '~',
      '\n',
      '́',
      'é',
      'é',
    ];
    for (var round = 0; round < 3000; round++) {
      final len = rnd.nextInt(40);
      final text = [
        for (var i = 0; i < len; i++) alphabet[rnd.nextInt(alphabet.length)],
      ].join();
      final s = 'ab$text';
      const o = 2;
      final units = text.length;
      final i = units == 0 ? 0 : rnd.nextInt(units);
      final until = i + rnd.nextInt(units - i + 1);
      final n = rnd.nextInt(5);
      final glyphs = Uint32List(n + units + 1);
      final kinds = Uint16List(n + units + 1);
      final out = Int32List(asciiOutLength);
      final got = asciiRun(s, o, i, until, units, glyphs, kinds, n, out);
      // the checked version
      var x = i;
      var m = n;
      var drawn = -1;
      while (x < until) {
        final c = text.codeUnitAt(x);
        if (c < 0x20 || c >= 0x7F) {
          break;
        }
        if (x + 1 < units && text.codeUnitAt(x + 1) >= 0x300) {
          break;
        }
        final kind = c == 0x20
            ? lineSpace
            : c == 0x2D
            ? lineHyphen
            : (c >= 0x30 && c <= 0x39 ? lineDigit : 0);
        if (c != 0x20) {
          drawn = m;
        }
        expect(glyphs[m], c, reason: 'round $round');
        expect(kinds[m], kind | (1 << advShift), reason: 'round $round');
        m++;
        x++;
      }
      expect(got, m, reason: 'round $round');
      expect(out, [x, drawn], reason: 'round $round');
    }
  });
}
