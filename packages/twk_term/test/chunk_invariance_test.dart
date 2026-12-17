// What a terminal shows must not depend on how its input was cut into reads.
// Text that widens the glyph in the last column with autowrap off (a flag
// pair, a VS16) is the delicate case: fed whole, a glyph that does not fit is
// dropped and the cell keeps what it had; fed in pieces, its narrow first
// half was printed before the widening came, and must be taken back.
import 'dart:convert';
import 'dart:math';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_term/twk_term.dart';

TerminalEmulator _term(TextMode mode, {int width = 6, int height = 3}) =>
    TerminalEmulator(width: width, height: height, textMode: mode);

/// The screen as one string, cells with their glyphs and widths.
String _shot(TerminalEmulator t) {
  final b = StringBuffer();
  for (var y = 0; y < t.height; y++) {
    b.writeln('${t.lineText(y)}|');
  }
  b.write('cursor ${t.cursorX},${t.cursorY}');
  return b.toString();
}

String _whole(TextMode mode, String s, int width) {
  final t = _term(mode, width: width)..feedText(s);
  return _shot(t);
}

String _pieces(TextMode mode, String s, int width, List<int> cuts) {
  final bytes = utf8.encode(s);
  final t = _term(mode, width: width);
  var from = 0;
  for (final c in [...cuts, bytes.length]) {
    if (c > from) {
      t.feed(bytes.sublist(from, c));
      from = c;
    }
  }
  return _shot(t);
}

/// [s] whole, in every split in two, and byte by byte, all equal.
void _invariant(TextMode mode, String s, {int width = 6}) {
  final want = _whole(mode, s, width);
  final n = utf8.encode(s).length;
  for (var i = 1; i < n; i++) {
    expect(_pieces(mode, s, width, [i]), want, reason: 'split at $i of $s');
  }
  expect(
    _pieces(mode, s, width, [for (var i = 1; i < n; i++) i]),
    want,
    reason: 'byte by byte: $s',
  );
}

void main() {
  const off = '\x1b[?7l';
  group('widening in the last column, autowrap off', () {
    for (final mode in TextMode.values) {
      test('a flag pair after text to the last column ($mode)', () {
        _invariant(mode, '${off}abcdek\u{1F1E6}\u{1F1E7}');
      });
      test('a VS16 widening the last cell ($mode)', () {
        _invariant(mode, '${off}abcd\u2764\uFE0F');
        _invariant(mode, '${off}abcdek\r\x1b[6G\u2764\uFE0F');
      });
      test('a Hangul syllable, then an emoji and a flag ($mode)', () {
        _invariant(mode, '${off}abcd\uAC00\u{1F600}\u{1F1E6}\u{1F1E7}');
        _invariant(mode, '${off}abc\uAC00\u{1F600}\u{1F1E6}\u{1F1E7}');
      });
    }
    test('the glyph that does not fit leaves the cell as it was', () {
      final t = _term(TextMode.graphemes)
        ..feedText('${off}abcdek\u{1F1E6}\u{1F1E7}');
      expect(t.lineText(0), 'abcdek');
    });
  });

  group('a skin tone after a mark with no base', () {
    for (final mode in TextMode.values) {
      test('whole and cut between ($mode)', () {
        for (final mark in ['\uFE0F', '\u0301', '\u200D']) {
          _invariant(mode, '$mark\u{1F3FB}');
        }
      });
    }
    test('the mark is dropped and the modifier stands alone', () {
      final t = _term(TextMode.graphemes)..feedText('\uFE0F\u{1F3FB}');
      expect(t.lineText(0), '\u{1F3FB}');
      expect(t.cursorX, 2);
    });
  });

  test('random bytes over these code points, whole and in random pieces', () {
    const parts = <String>[
      'k',
      'a',
      '\u{1F1E6}',
      '\u{1F1E7}',
      '\u2764',
      '\uFE0F',
      '\u200D',
      '\u{1F600}',
      '\u{1F3FB}',
      '\u{1F3FF}',
      '\uAC00',
      '\u3042',
      '\u0301',
      '\x1b[?7l',
      '\x1b[?7h',
      '\r',
      '\b',
      '\x1b[3G',
      '\x1b[6G',
      '\x1b[6G',
      '\x1b[?7l',
      '\x1b[4h',
      '\x1b[4l',
    ];
    final rnd = Random(0x7a11);
    for (var round = 0; round < 3000; round++) {
      final mode = rnd.nextBool() ? TextMode.graphemes : TextMode.legacy;
      final width = 4 + rnd.nextInt(4);
      final s = [
        for (var i = 0, n = 2 + rnd.nextInt(16); i < n; i++)
          parts[rnd.nextInt(parts.length)],
      ].join();
      final n = utf8.encode(s).length;
      final cuts = <int>{
        for (var i = 0, k = 1 + rnd.nextInt(4); i < k; i++) rnd.nextInt(n + 1),
      }.toList()..sort();
      expect(
        _pieces(mode, s, width, cuts),
        _whole(mode, s, width),
        reason: '$mode width $width cuts $cuts: ${jsonEncode(s)}',
      );
    }
  });
}
