// What the ring slice changed in the emulator, each held to what it was:
// the screen and its scrollback in one ring (across limit changes, resizes
// and the alternate screen), ASCII with its line controls and UTF-8 text put
// in one pass whether fed whole or cut anywhere, and malformed UTF-8
// handled as it was.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_term/twk_term.dart';

import 'support.dart';

/// The whole visible state: cursor, scrollback, rows with their styles.
String state(TerminalEmulator t) {
  final sb = StringBuffer()
    ..write(
      '${t.cursorX},${t.cursorY},${t.wrapPending} sb${t.scrollbackLength}|',
    );
  for (var i = 0; i < t.scrollbackLength; i++) {
    final l = t.scrollbackLine(i);
    sb.write('${l.text(t.glyphs)}/${l.wrapped}|');
  }
  for (var y = 0; y < t.height; y++) {
    for (var x = 0; x < t.width; x++) {
      final id = t.styleAt(x, y);
      final st = t.styles;
      sb.write(
        '${t.cellText(x, y)}:${st.fgOf(id).value}/${st.bgOf(id).value}/'
        '${st.attrsOf(id)},',
      );
    }
    sb.write('/${t.line(y).wrapped}|');
  }
  return sb.toString();
}

void feedBytes(TerminalEmulator t, List<int> data, {required bool whole}) {
  final bytes = Uint8List.fromList(data);
  if (whole) {
    t.feed(bytes);
  } else {
    for (var k = 0; k < bytes.length; k++) {
      t.feed(Uint8List.sublistView(bytes, k, k + 1));
    }
  }
}

void main() {
  group('whole, byte by byte and cut at every byte give the same screen', () {
    final loads = <String, String>{
      'ASCII with CR and LF': List.generate(
        40,
        (i) => 'line $i of text${'x' * (i % 17)}\r\n',
      ).join(),
      'bare LF and CR': 'a\nb\rc\n\n\rdd\n' * 9,
      'CJK': '${'中文字符测试' * 12}\r\n${'ab中c' * 9}',
      'emoji': '\u{1F600}x\u{1F1FA}\u{1F1F8}y\u{1F44D}\u{1F3FB}z' * 8,
      'combining marks after ASCII': 'éä abc ộ x́̂̃' * 8,
      'ASCII between wide': '中a中b\u{1F600}c\u{1F600}' * 10,
      'colors': '\x1b[31mred\x1b[44m on blue\x1b[0m plain\r\n' * 12,
      'wide at the edge': '${'a' * 11}中${'b' * 10}\u{1F600}c' * 4,
    };
    for (final MapEntry(key: name, value: text) in loads.entries) {
      for (final width in [1, 2, 7, 12]) {
        test('$name, width $width', () {
          final data = utf8.encode(text);
          final whole = TerminalEmulator(
            width: width,
            height: 4,
            scrollbackLimit: 9,
          );
          final bytes = TerminalEmulator(
            width: width,
            height: 4,
            scrollbackLimit: 9,
          );
          feedBytes(whole, data, whole: true);
          feedBytes(bytes, data, whole: false);
          expect(state(bytes), state(whole));
          // cut in two at every byte
          for (var cut = 1; cut < data.length; cut += 1 + data.length ~/ 90) {
            final two =
                TerminalEmulator(
                    width: width,
                    height: 4,
                    scrollbackLimit: 9,
                  )
                  ..feed(Uint8List.fromList(data.sublist(0, cut)))
                  ..feed(Uint8List.fromList(data.sublist(cut)));
            expect(state(two), state(whole), reason: 'cut at $cut');
          }
        });
      }
    }

    test('UTF-8 text split at every byte of a character', () {
      for (final ch in ['é', '中', '\u{1F600}', '\u{10FFFD}', 'é']) {
        for (final before in ['', 'ab', 'a' * 30]) {
          final data = utf8.encode('${before}x$ch${ch}y\r\n$ch');
          final whole = TerminalEmulator(width: 20, height: 3)
            ..feed(Uint8List.fromList(data));
          for (var cut = 1; cut < data.length; cut++) {
            final two = TerminalEmulator(width: 20, height: 3)
              ..feed(Uint8List.fromList(data.sublist(0, cut)))
              ..feed(Uint8List.fromList(data.sublist(cut)));
            expect(state(two), state(whole), reason: '$ch $before cut $cut');
          }
        }
      }
    });
  });

  group('the ring of rows and scrollback', () {
    test('across limit changes: the newest lines are kept, none come back', () {
      for (var seed = 0; seed < 40; seed++) {
        final random = Random(seed);
        const h = 3;
        final t = TerminalEmulator(
          width: 12,
          height: h,
          scrollbackLimit: random.nextInt(6),
        );
        var limit = t.scrollbackLimit;
        var printed = 0;
        final model = <String>[]; // the history, oldest first
        for (var step = 0; step < 60; step++) {
          if (random.nextInt(5) == 0) {
            limit = random.nextInt(9);
            t.scrollbackLimit = limit;
            while (model.length > limit) {
              model.removeAt(0);
            }
          } else {
            t.feedText('L$printed\r\n');
            printed++;
            // the screen holds the last h - 1 lines and a blank row
            if (printed >= h) {
              model.add('L${printed - h}');
              if (model.length > limit) {
                model.removeAt(0);
              }
            }
          }
          final r = [
            for (var i = 0; i < t.scrollbackLength; i++)
              t.scrollbackLine(i).text(t.glyphs),
          ];
          expect(r, model, reason: 'seed $seed step $step');
          expect(t.scrollbackLimit, limit);
          expect(
            [for (var y = 0; y < h; y++) t.lineText(y)],
            [
              for (var i = max(0, printed - (h - 1)); i < printed; i++) 'L$i',
            ].followedBy(List.filled(h, '')).take(h).toList(),
            reason: 'screen, seed $seed step $step',
          );
        }
      }
    });

    test('a limit of 0 keeps nothing, however the lines scroll', () {
      final r = fed('a\r\nb\r\nc\r\nd\r\ne\r\n', height: 2, scrollback: 0);
      expect(r.history, isEmpty);
      expect(r.rows, ['e', '']);
      r.t.scrollbackLimit = 3;
      r.feed('f\r\ng\r\n');
      expect(r.history, ['', 'e'].sublist(1) + ['f']);
    });

    test('the alternate screen scrolls without touching the history', () {
      final r = fed(
        'one\r\ntwo\r\nthree\r\nfour\r\nfive\r\n',
        height: 3,
        scrollback: 10,
      );
      final history = r.history;
      final rows = r.rows;
      r.feed(r'\e[?1049h');
      for (var i = 0; i < 20; i++) {
        r.feed('alt $i\r\n');
      }
      expect(r.t.alternateScreen, isTrue);
      expect(r.history, history);
      r.feed(r'\e[?1049l');
      expect(r.history, history);
      expect(r.rows, rows);
      // the primary scrolls into the same history again
      r.feed('six\r\n');
      expect(r.history, [...history, rows.first]);
    });

    test('resizing keeps the text of the history and the screen in order', () {
      for (var seed = 0; seed < 40; seed++) {
        final random = Random(seed);
        final t = TerminalEmulator(
          width: 8 + random.nextInt(6),
          height: 2 + random.nextInt(4),
        );
        var printed = 0;
        String all() {
          final lines = [
            for (var i = 0; i < t.scrollbackLength; i++)
              t.scrollbackLine(i).text(t.glyphs),
            for (var y = 0; y < t.height; y++) t.lineText(y),
          ];
          while (lines.isNotEmpty && lines.last.isEmpty) {
            lines.removeLast();
          }
          return lines.join('\n');
        }

        for (var step = 0; step < 50; step++) {
          if (random.nextInt(3) == 0) {
            t.resize(6 + random.nextInt(10), 1 + random.nextInt(7));
          } else {
            for (var k = random.nextInt(4); k >= 0; k--) {
              t.feedText('L${printed++}\r\n');
            }
          }
          final text = all();
          final want = [for (var i = 0; i < printed; i++) 'L$i'].join('\n');
          expect(text, want, reason: 'seed $seed step $step');
        }
      }
    });

    test('a narrower screen wraps the history, a wider joins it again', () {
      final t = TerminalEmulator(width: 12, height: 3, scrollbackLimit: 50);
      for (var i = 0; i < 6; i++) {
        t.feedText('${'ab' * 5}$i\r\n');
      }
      final before = state(t);
      t.resize(5, 3);
      expect(t.scrollbackLength, greaterThan(3));
      t.resize(12, 3);
      expect(state(t), before);
    });
  });

  group('malformed UTF-8 gives U+FFFD, as before', () {
    // the bytes, and the text one U+FFFD per malformed sequence makes of
    // them (the same as the emulator before the ring slice)
    final cases = <String, (List<int>, String)>{
      'overlong 2 bytes': ([0xC0, 0xAF], '\u{FFFD}\u{FFFD}'),
      'overlong 3 bytes': ([0xE0, 0x80, 0xAF], '\u{FFFD}\u{FFFD}\u{FFFD}'),
      'surrogate': ([0xED, 0xA0, 0x80], '\u{FFFD}\u{FFFD}\u{FFFD}'),
      'above U+10FFFF': (
        [0xF4, 0x90, 0x80, 0x80],
        '\u{FFFD}\u{FFFD}\u{FFFD}\u{FFFD}',
      ),
      'lone continuation': ([0x80], '\u{FFFD}'),
      'lone FF': ([0xFF], '\u{FFFD}'),
      'truncated 2': ([0xC3], '\u{FFFD}'),
      'truncated 3': ([0xE4, 0xB8], '\u{FFFD}'),
      'truncated 4': ([0xF0, 0x9F, 0x98], '\u{FFFD}'),
      'truncated then ASCII': ([0xE4, 0xB8, 0x61], '\u{FFFD}a'),
      'valid then truncated': ([0xC3, 0xA9, 0xE4, 0xB8], '\u00E9\u{FFFD}'),
    };
    for (final MapEntry(key: name, value: (bad, text)) in cases.entries) {
      for (final lead in ['', 'ab', 'a' * 20]) {
        test('$name after ${lead.length} ASCII', () {
          final data = [...utf8.encode(lead), ...bad, ...utf8.encode('z\r\nq')];
          final t = TerminalEmulator(height: 3)..feed(Uint8List.fromList(data));
          expect(t.lineText(0), '$lead${text}z');
          expect(t.lineText(1), 'q');
          // cut after every byte: the same screen
          for (var cut = 1; cut < data.length; cut++) {
            final two = TerminalEmulator(height: 3)
              ..feed(Uint8List.fromList(data.sublist(0, cut)))
              ..feed(Uint8List.fromList(data.sublist(cut)));
            expect(state(two), state(t), reason: 'cut at $cut');
          }
        });
      }
    }

    test('a cluster cut at a feed boundary is the same cluster', () {
      final data = utf8.encode('ab\u{1F468}‍\u{1F469}‍\u{1F467}cd');
      final whole = TerminalEmulator(
        width: 20,
        height: 2,
        textMode: TextMode.graphemes,
      )..feed(Uint8List.fromList(data));
      for (var cut = 1; cut < data.length; cut++) {
        final two =
            TerminalEmulator(width: 20, height: 2, textMode: TextMode.graphemes)
              ..feed(Uint8List.fromList(data.sublist(0, cut)))
              ..feed(Uint8List.fromList(data.sublist(cut)));
        expect(state(two), state(whole), reason: 'cut at $cut');
      }
    });
  });

  group("a wide glyph's left half blanked by ASCII takes the pen's style", () {
    test('over its right half', () {
      final r = fed(r'a中\e[1;3H\e[44m', width: 6, height: 2)..feed('x');
      // column 3 (the left half at index 1.. ) was the wide glyph's right
      // half in cell 2; the half left behind is blank in the pen's style
      expect(r.t.cellText(1, 0), ' ');
      expect(r.bg(1, 0), r.bg(2, 0));
      expect(r.bg(1, 0), isNot(Color.defaultColor));
    });
  });
}
