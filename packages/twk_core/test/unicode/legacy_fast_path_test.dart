// The legacy segmenter reads a spacing BMP character that is followed by
// another spacing one (or by nothing) as a cluster of its own at once. It
// must agree with the full scan, which a reference written from the public
// properties repeats here: a zero-width code point that is no control
// attaches to the character before it.
import 'dart:math';

import 'package:test/test.dart';
import 'package:twk_core/src/unicode/unicode.dart'
    show gcbCR, gcbControl, gcbLF, segmentationProperty, widthProperty;
import 'package:twk_core/twk_core.dart';

bool _control(int cp) {
  final g = segmentationProperty(cp) & 0x0F;
  return g == gcbControl || g == gcbCR || g == gcbLF;
}

int _cpAt(String s, int i) {
  final c = s.codeUnitAt(i);
  if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
    final lo = s.codeUnitAt(i + 1);
    if (lo >= 0xDC00 && lo <= 0xDFFF) {
      return 0x10000 + ((c - 0xD800) << 10) + (lo - 0xDC00);
    }
  }
  return c;
}

/// The cluster at the start of [s] by the rules of the legacy mode.
({int end, int first, int length, int width, bool uncertain, int gcb})
reference(String s, int ambiguous) {
  final first = _cpAt(s, 0);
  var i = first > 0xFFFF ? 2 : 1;
  var count = 1;
  final control = _control(first);
  if (!control) {
    while (i < s.length) {
      final cp = _cpAt(s, i);
      if ((widthProperty(cp) & 3) != 0 || _control(cp)) {
        break;
      }
      i += cp > 0xFFFF ? 2 : 1;
      count++;
    }
  }
  final wp = widthProperty(first);
  var width = control ? 0 : wp & 3;
  if (width == 3) {
    width = ambiguous;
  }
  return (
    end: i,
    first: first,
    length: count,
    width: width,
    uncertain:
        ((wp & 0x0C) != 0 && first > 0xFF) || count > 1 && (wp & 0x08) != 0,
    gcb: segmentationProperty(first) & 0x0F,
  );
}

void main() {
  // the characters that follow: spacing narrow, wide and ambiguous ones,
  // marks, a ZWJ, a control, a format character, surrogates alone and in a
  // pair, ASCII
  final followers = <int>[
    0x20,
    0x61,
    0xE9,
    0x300,
    0x301,
    0x200D,
    0xFE0F,
    0x0A,
    0x08,
    0x85,
    0xAD,
    0x4E2D,
    0x3000,
    0xFF21,
    0xA1,
    0x2500,
    0x2764,
    0x2600,
    0x0600,
    0x094D,
    0x0915,
    0x093E,
    0x1100,
    0x1161,
    0xAC00,
    0xD7FB,
    0xD800,
    0xDC00,
    0xFFFD,
    0xFFFF,
    0xE000,
  ];

  for (final ambiguous in [1, 2]) {
    final seg = TextSegmenter(mode: TextMode.legacy, ambiguousWidth: ambiguous);
    final scan = ClusterScan();

    void check(String s) {
      final r = reference(s, ambiguous);
      seg.scan(s, 0, scan);
      final got = (
        end: scan.end,
        first: scan.first,
        length: scan.length,
        width: scan.width,
        uncertain: scan.uncertain,
        gcb: scan.firstGcb,
      );
      expect(
        got,
        r,
        reason:
            '${s.codeUnits.map((u) => u.toRadixString(16))} ambiguous '
            '$ambiguous',
      );
    }

    test('every BMP character alone and before each follower '
        '(ambiguous $ambiguous)', () {
      for (var c = 0x80; c <= 0xFFFF; c++) {
        if (c >= 0xD800 && c <= 0xDFFF) {
          continue;
        }
        final s = String.fromCharCode(c);
        check(s);
        for (final f in followers) {
          check(s + String.fromCharCode(f));
        }
        // and a pair after it
        check('$s\u{1F600}');
        check('$s\u{1F1E6}');
      }
    });

    test('a follower of every BMP code point, after samples '
        '(ambiguous $ambiguous)', () {
      final random = Random(5);
      final bases = [
        0xE9,
        0x4E2D,
        0xFF21,
        0xA1,
        0x2764,
        0x2600,
        0x0600,
        0x0915,
        0x1100,
        0xAC00,
        0xFFFD,
        0xFFFF,
        0xE000,
        0x2500,
        0x3000,
        0x85,
        0xAD,
        for (var i = 0; i < 20; i++) 0x80 + random.nextInt(0xD800 - 0x80),
      ];
      for (final b in bases) {
        for (var f = 0; f <= 0xFFFF; f++) {
          check(String.fromCharCode(b) + String.fromCharCode(f));
        }
      }
    });

    test('in a longer text the clusters are those of the reference '
        '(ambiguous $ambiguous)', () {
      final random = Random(11);
      final pool = [...followers, 0x62, 0x1F600, 0x1F1E6, 0x1F468];
      for (var n = 0; n < 3000; n++) {
        final s = String.fromCharCodes(
          [
            for (var k = 0; k < 1 + random.nextInt(12); k++)
              pool[random.nextInt(pool.length)],
          ].expand((c) => String.fromCharCode(c).codeUnits),
        );
        var i = 0;
        while (i < s.length) {
          final rest = s.substring(i);
          final r = reference(rest, ambiguous);
          seg.scan(s, i, scan);
          expect(scan.end - i, r.end, reason: '$s at $i');
          expect(scan.width, r.width, reason: '$s at $i');
          expect(scan.length, r.length, reason: '$s at $i');
          i = scan.end;
        }
      }
    });
  }
}
