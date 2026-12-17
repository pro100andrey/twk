// Ghostty's batched print in the emulator's text path: the unchecked ASCII
// copy and the run of mixed-width characters, each held to the way a
// character at a time goes (the same bytes fed one by one, which cannot
// form a run) on every early exit, and each helper to a checked version
// of its loop.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_term/src/emulator/emulator.dart';
import 'package:twk_term/twk_term.dart' show cellWord;

/// The whole visible state: cursor, rows with their styles, the last
/// glyph's join state through what a following mark does.
String state(TerminalEmulator t) {
  final sb = StringBuffer()
    ..write(
      '${t.cursorX},${t.cursorY},${t.wrapPending} sb${t.scrollbackLength}|',
    );
  for (var y = 0; y < t.height; y++) {
    for (var x = 0; x < t.width; x++) {
      final st = t.styles;
      final id = t.styleAt(x, y);
      sb.write(
        '${t.cellText(x, y)}:${st.fgOf(id).value}/${st.attrsOf(id)},',
      );
    }
    sb.write('/${t.line(y).wrapped}|');
  }
  return sb.toString();
}

TerminalEmulator make(int width, int amb, {int height = 4}) =>
    TerminalEmulator(width: width, height: height, scrollbackLimit: 5)
      ..segmenter.ambiguousWidth = amb;

/// [text] fed whole and byte by byte, then each followed by a mark and a letter
/// (which a glyph left joinable would take in): the states agree.
void sameEitherWay(String text, int width, int amb, {String prefix = ''}) {
  final data = utf8.encode(text);
  final whole = make(width, amb)
    ..feedText(prefix)
    ..feed(Uint8List.fromList(data));
  final bytes = make(width, amb)..feedText(prefix);
  for (final b in data) {
    bytes.feed(Uint8List.fromList([b]));
  }
  expect(state(whole), state(bytes), reason: '$text, width $width');
  // what follows joins, or not, the same
  whole.feedText('́z');
  bytes.feedText('́z');
  expect(state(whole), state(bytes), reason: '$text then a mark');
}

/// The oracle of `fillRun`, a checked loop over the width and segmentation
/// tables: writes the run of characters from `data[i]` ([cp0], decoded) on,
/// each
/// where the next is one of them too: a cluster of its own (not followed
/// by a character of no width), of no emoji (sure of its width), narrow
/// or wide (ambiguous ones [amb] wide), as Ghostty's batched print. From
/// column [x0] on, never to the last column (no wrap). Returns the index
/// of the first character it left unwritten; [out] says the rest.
///
/// The guarantee, which the emulator's `_printUtf8` keeps and a test of
/// this function holds it to: `0 <= i < end <= data.length`; [cp0] is the
/// character at `data[i]`, below 0x20000 and a cluster base of width
/// 1, 2 or 3 (ambiguous); [wt] and [st] are 0x20000 long (the width and
/// segmentation tables); [words] is [width] long, `0 <= x`
/// and `x + width of cp < width` (the first fits before the last column);
/// [amb] is 1 or 2.
int fillRunOld(
  Uint8List data,
  int i0,
  int end,
  int cp0,
  int amb,
  int width,
  Uint8List wt,
  Uint8List st,
  Uint64List words,
  int x0,
  int hi,
  RunEnd out,
) {
  var i = i0;
  var cp = cp0;
  var x = x0;
  var last = -1;
  var lastW = 1;
  var uncertain = false;
  if (x > 0 && (words[x] & kCont) != 0) {
    // the right half of a wide glyph: its left half goes too
    words[x - 1] = kBlank | hi;
  }
  var wp = wt[cp];
  var c = wp & 3;
  var w = c == 3 ? amb : c;
  while (x + w < width) {
    final n = i + (cp < 0x80 ? 1 : (cp < 0x800 ? 2 : (cp < 0x10000 ? 3 : 4)));
    if (n >= end) {
      break;
    }
    final b = data[n];
    int next;
    if (b < 0x80) {
      // one ASCII character between others; a run of them is
      // [copyAscii]'s
      if (b < 0x20 || b >= 0x7F || n + 1 >= end || data[n + 1] < 0x80) {
        break;
      }
      next = b;
    } else {
      next = utf8At(data, n, end);
      if (next < 0 || next >= 0x20000) {
        break;
      }
    }
    final nwp = wt[next];
    if ((nwp & 3) == 0 || (st[next] & 0x0F) != gcbOther) {
      break; // a mark, a control, a Regional Indicator, Hangul jamo...
    }
    // cp is a cluster of its own: written; an emoji beyond Latin-1 is
    // uncertain of its width (the rule for one code point of `_printUtf8`)
    var glyph = cp;
    if (cp > 0xFF && (wp & 0x0C) != 0) {
      glyph |= kUncertain;
      uncertain = true;
    }
    if (w == 2) {
      words[x] = glyph | kWide | hi;
      words[x + 1] = kCont | hi;
    } else {
      words[x] = glyph | hi;
    }
    last = glyph;
    lastW = w;
    x += w;
    i = n;
    cp = next;
    wp = nwp;
    c = nwp & 3;
    w = c == 3 ? amb : c;
  }
  out
    ..x = x
    ..last = last
    ..lastWidth = lastW
    ..cp = cp
    ..uncertain = uncertain;
  return i;
}

void main() {
  group('a run of characters beyond ASCII goes as it does one at a time', () {
    final cases = <String, String>{
      'CJK': '中文字符测试一二三四五六',
      'Cyrillic and Greek': 'привет мир αβγδε',
      'box drawing': '┌──┬──┐│ ││└──┴──┘',
      'ASCII between wide': '中a中b文c字',
      'a mark after the run': '中文字́符号',
      'a mark after the first': '中́文字符',
      'a control inside': '中文\x07字符\x08号',
      'C1 control inside': '中文\u0085字符',
      'a Regional Indicator': '中文\u{1F1FA}字符',
      'two Regional Indicators': '中文\u{1F1FA}\u{1F1F8}字符',
      'Hangul jamo': '中각字符',
      'lone emoji': '中\u{1F600}字\u{1F44D}符',
      'emoji then a mark': '中\u{1F600}\u{FE0F}字符',
      'emoji with ZWJ': '中\u{1F468}‍\u{1F469}字符',
      'astral CJK': '\u{20000}\u{20001}\u{2F800}中',
      'above the direct limit': '中\u{30000}\u{E0100}字符',
      'ambiguous': 'α±β°γ中δ',
    };
    for (final MapEntry(key: name, value: text) in cases.entries) {
      for (final width in [1, 2, 3, 5, 8, 20]) {
        for (final amb in [1, 2]) {
          test('$name, width $width, ambiguous $amb', () {
            sameEitherWay(text, width, amb);
          });
        }
      }
    }

    test('at the last column, and with a wrap pending', () {
      for (final width in [4, 5, 6]) {
        for (final pre in [
          '',
          'a' * (width - 1),
          'a' * width,
          'a' * (width - 2),
        ]) {
          sameEitherWay('中文字符号', width, 1, prefix: pre);
          sameEitherWay('é中ñ文ü', width, 2, prefix: pre);
        }
      }
    });

    test('in insert mode', () {
      sameEitherWay('中文字符', 12, 1, prefix: 'abcdef\r\x1b[4h');
      sameEitherWay('ж中и文', 12, 2, prefix: 'abcdef\r\x1b[4h');
    });

    test(
      'an emoji in a run may still take in what follows, once graphemes are on',
      () {
        for (final tail in ['\u{FE0F}', '\u200D\u{1F469}', 'x']) {
          final a = make(12, 1)..feedText('中\u{1F600}字符\x1b[?2027h$tail');
          final b = make(12, 1)..feedText('中');
          for (final c in utf8.encode('\u{1F600}字符\x1b[?2027h$tail')) {
            b.feed(Uint8List.fromList([c]));
          }
          expect(state(a), state(b), reason: tail);
        }
      },
    );

    test('with autowrap off', () {
      sameEitherWay('中文字符号', 5, 1, prefix: '\x1b[?7l');
    });

    test('in a pen, over the right half of a wide glyph', () {
      sameEitherWay('ab中文', 8, 1, prefix: '\x1b[31m中中中\r\x1b[2C');
      sameEitherWay('中文', 8, 1, prefix: '\x1b[44m中中中\x1b[1;2H');
    });

    test('over a wide glyph whose right half the run ends on', () {
      sameEitherWay('aé', 6, 1, prefix: '中中中\r\x1b[2C');
      sameEitherWay('中', 6, 1, prefix: '中中中\r\x1b[1C');
    });

    test('malformed UTF-8 inside a run', () {
      for (final bad in [
        [0xC3],
        [0xE4, 0xB8],
        [0xFF],
        [0xC0, 0x80],
        [0xED, 0xA0, 0x80],
      ]) {
        final data = [...utf8.encode('中文'), ...bad, ...utf8.encode('字符')];
        final a = make(10, 1)..feed(Uint8List.fromList(data));
        final b = make(10, 1);
        for (final x in data) {
          b.feed(Uint8List.fromList([x]));
        }
        expect(state(a), state(b), reason: '$bad');
      }
    });

    test('random text cut at random places', () {
      final rnd = Random(33);
      const pool = [
        'a',
        'b',
        ' ',
        '中',
        '文',
        'é',
        'ж',
        'α',
        '┌',
        '\u{1F600}',
        '\u{1F1FA}',
        '́',
        '‍',
        '\x07',
        '\r',
        '\n',
        'ᄀ',
        '\u{20000}',
        '\x1b[7m',
      ];
      for (var n = 0; n < 400; n++) {
        final text = [
          for (var k = 0; k < 40; k++) pool[rnd.nextInt(pool.length)],
        ].join();
        final data = utf8.encode(text);
        final width = 1 + rnd.nextInt(14);
        final amb = 1 + rnd.nextInt(2);
        final whole = make(width, amb)..feed(Uint8List.fromList(data));
        final bytes = make(width, amb);
        var from = 0;
        while (from < data.length) {
          final to = min(data.length, from + 1 + rnd.nextInt(3));
          bytes.feed(Uint8List.fromList(data.sublist(from, to)));
          from = to;
        }
        expect(state(whole), state(bytes), reason: '$text, width $width');
      }
    });
  });

  group('the ASCII copy', () {
    test('at the right edge, wrapping or not, as one character at a time', () {
      for (final width in [1, 2, 5, 9]) {
        for (final len in [0, 1, 2, width - 1, width, width + 1, 3 * width]) {
          for (final wrap in [true, false]) {
            final text = String.fromCharCodes([
              for (var k = 0; k < len; k++) 0x61 + k % 26,
            ]);
            for (final pre in ['', 'xx']) {
              final a = make(width, 1)
                ..feedText('${wrap ? '' : '\x1b[?7l'}$pre$text');
              final b = make(width, 1)..feedText(wrap ? '' : '\x1b[?7l');
              for (final c in '$pre$text'.codeUnits) {
                b.feed(Uint8List.fromList([c]));
              }
              expect(state(a), state(b), reason: '$width $len $wrap "$pre"');
            }
          }
        }
      }
    });
  });

  group('copyAscii writes what a checked loop writes', () {
    List<Object> reference(
      Uint8List data,
      int i,
      int stop,
      int x0,
      int sv,
      int n,
    ) {
      var x = x0;
      final words = Uint64List(n);
      var k = i;
      while (k + 1 < stop && data[k + 1] >= 0x20 && data[k + 1] < 0x7F) {
        words[x] = cellWord(data[k], sv);
        x++;
        k++;
      }
      return [k, words];
    }

    test('on empty, single, full and interrupted runs', () {
      final rnd = Random(5);
      for (var n = 0; n < 500; n++) {
        final len = 1 + rnd.nextInt(30);
        final data = Uint8List.fromList([
          for (var k = 0; k < len; k++)
            if (rnd.nextInt(8) == 0)
              rnd.nextInt(0x20) + (rnd.nextBool() ? 0x7F : 0)
            else
              0x20 + rnd.nextInt(0x5F),
        ]);
        final i = rnd.nextInt(len);
        final stop = i + 1 + rnd.nextInt(len - i);
        final cols = stop - i - 1 + rnd.nextInt(4);
        final x = rnd.nextInt(cols + 1);
        if (stop - i - 1 > cols - x) {
          continue; // outside the guarantee
        }
        final words = Uint64List(cols + 1);
        final k = copyAscii(data, i, stop, words, x, 7 << 32);
        final ref = reference(data, i, stop, x, 7, cols + 1);
        expect(k, ref[0]);
        expect(words, ref[1]);
      }
    });
  });

  group('fillRun writes what a checked loop writes', () {
    final wt = widthTableDirect;
    final st = segmentationTableDirect;

    bool inRun(int cp) =>
        cp < directLimit && (wt[cp] & 3) != 0 && (st[cp] & 0x0F) == gcbOther;

    test('on random runs of mixed width, to the edge', () {
      final rnd = Random(34);
      const pool = [
        0x61,
        0x20,
        0x4E2D,
        0x6587,
        0xE9,
        0x436,
        0x3B1,
        0x2500,
        0x1F600,
        0x1F44D,
        0x301,
        0x07,
        0x1F1FA,
        0x1100,
        0x20000,
        0x30000,
        0xB1,
      ];
      var runs = 0;
      for (var n = 0; n < 2000; n++) {
        final cps = [
          for (var k = 0; k < 1 + rnd.nextInt(14); k++)
            pool[rnd.nextInt(pool.length)],
        ];
        final data = Uint8List.fromList(utf8.encode(String.fromCharCodes(cps)));
        final first = utf8.decode(data).runes.first;
        if (first < 0x80 || !inRun(first)) {
          continue; // the caller's guarantee
        }
        final amb = 1 + rnd.nextInt(2);
        int wOf(int cp) {
          final c = wt[cp] & 3;
          return c == 3 ? amb : c;
        }

        final width = wOf(first) + 1 + rnd.nextInt(16);
        final x0 = rnd.nextInt(width - wOf(first));
        final words = Uint64List(width);
        final out = RunEnd();
        // a checked version
        final refWords = Uint64List(width);
        final runes = utf8.decode(data).runes.toList();
        var x = x0;
        var r = 0;
        var last = -1;
        var uncertain = false;
        if (x0 > 0 && (words[x0] & kCont) != 0) {
          fail('fresh cells have no continuation');
        }
        while (x + wOf(runes[r]) < width && r + 1 < runes.length) {
          final next = runes[r + 1];
          if (next < 0x20 || next >= 0x7F && next < 0x80) {
            break;
          }
          if (next < 0x80 && (r + 2 >= runes.length || runes[r + 2] < 0x80)) {
            break;
          }
          if (!inRun(next)) {
            break;
          }
          final cp = runes[r];
          var glyph = cp;
          if (cp > 0xFF && (wt[cp] & 0x0C) != 0) {
            glyph |= kUncertain;
            uncertain = true;
          }
          final w = wOf(cp);
          if (w == 2) {
            refWords[x] = cellWord(glyph | kWide, 9);
            refWords[x + 1] = cellWord(kCont, 9);
          } else {
            refWords[x] = cellWord(glyph, 9);
          }
          last = glyph;
          x += w;
          r++;
        }
        if (r > 1) {
          runs++;
        }
        final j = fillRun(
          data,
          0,
          data.length,
          first,
          width,
          amb == 2 ? runTable2 : runTable1,
          words,
          x0,
          9 << 32,
          out,
        );
        expect(words, refWords, reason: '$cps, width $width, from $x0');
        expect(out.x, x);
        expect(out.last, last);
        expect(out.cp, runes[r]);
        expect(out.uncertain, uncertain);
        expect(
          j,
          utf8.encode(String.fromCharCodes(runes.sublist(0, r))).length,
        );
      }
      expect(runs, greaterThan(200), reason: 'runs of two or more');
    });

    test('against the old loop on random bytes, malformed ones too', () {
      final rnd = Random(77);
      const lead = [
        0x61, 0x7F, 0x1F, 0xC2, 0xC3, 0xDF, 0xC0, 0xE0, 0xE4, 0xED, 0xEF,
        0xF0, 0xF4, 0xF5, 0x80, 0xBF, 0xFF, 0xA0, 0x90, 0x9F, 0x98, 0x8F, //
      ];
      const cps = [
        0x61,
        0x7E,
        0x4E2D,
        0x6587,
        0xE9,
        0x436,
        0x3B1,
        0x2500,
        0x1F600,
        0x1F44D,
        0x301,
        0x1F1FA,
        0x1100,
        0x20000,
        0xB1,
        0x800,
        0xFFFD,
        0xD7FF,
        0xE000,
        0x10000,
        0x1FFFF,
        0xAD,
      ];
      var longRuns = 0;
      for (var n = 0; n < 200000; n++) {
        final bytes = <int>[];
        for (var k = rnd.nextInt(10) + 2; k > 0; k--) {
          bytes.addAll(
            utf8.encode(String.fromCharCode(cps[rnd.nextInt(cps.length)])),
          );
        }
        for (var k = rnd.nextInt(3); k > 0; k--) {
          bytes[rnd.nextInt(bytes.length)] = rnd.nextBool()
              ? rnd.nextInt(256)
              : lead[rnd.nextInt(lead.length)];
        }
        if (rnd.nextInt(4) == 0) {
          bytes.length = 1 + rnd.nextInt(bytes.length);
        }
        final data = Uint8List.fromList(bytes);
        final len = data.length;
        // start at a well-formed character beyond ASCII that is a run's first
        final cp = utf8At(data, 0, len);
        if (cp < 0x80 || cp >= directLimit) {
          continue;
        }
        if ((widthTableDirect[cp] & 3) == 0 ||
            (segmentationTableDirect[cp] & 0x0F) != gcbOther) {
          continue;
        }
        final amb = 1 + rnd.nextInt(2);
        final width = 3 + rnd.nextInt(12);
        final x0 = rnd.nextInt(width - 2);
        final a = Uint64List(width)..fillRange(0, width, 0x11);
        final b = Uint64List.fromList(a);
        final oa = RunEnd();
        final ob = RunEnd();
        final ja = fillRun(
          data,
          0,
          len,
          cp,
          width,
          amb == 2 ? runTable2 : runTable1,
          a,
          x0,
          9 << 32,
          oa,
        );
        final jb = fillRunOld(
          data,
          0,
          len,
          cp,
          amb,
          width,
          widthTableDirect,
          segmentationTableDirect,
          b,
          x0,
          9 << 32,
          ob,
        );
        final why = '$data amb $amb width $width x0 $x0';
        expect(ja, jb, reason: why);
        expect(a, b, reason: why);
        expect(oa.x, ob.x, reason: why);
        expect(oa.last, ob.last, reason: why);
        expect(oa.lastWidth, ob.lastWidth, reason: why);
        expect(oa.cp, ob.cp, reason: why);
        expect(oa.uncertain, ob.uncertain, reason: why);
        if (ja > 3) {
          longRuns++;
        }
      }
      expect(longRuns, greaterThan(5000));
    });
  });
}
