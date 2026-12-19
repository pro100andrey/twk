import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_term/twk_term.dart';

import 'support.dart';

/// Everything the screen and the scrollback hold, cell by cell.
List<Object> snapshot(TerminalEmulator t) => [
  for (var i = 0; i < t.scrollbackLength; i++) ...[
    ...t.scrollbackLine(i).words,
  ],
  for (var y = 0; y < t.height; y++) ...[
    ...t.line(y).words,
    t.line(y).wrapped,
  ],
  t.cursorX,
  t.cursorY,
  t.title,
];

void main() {
  group('split writes', () {
    for (final name in [
      'bash',
      'nano',
      'less',
      'htop',
      'git_log',
      'chat_demo',
    ]) {
      test('$name: any split gives the screen of one write', () {
        final bytes = File('test/fixtures/$name.bin').readAsBytesSync();
        final whole = TerminalEmulator()..feed(bytes);
        final expected = snapshot(whole);
        final random = Random(7);
        for (final size in [1, 2, 3, 5, 7, 13, 0]) {
          final t = TerminalEmulator();
          for (var i = 0; i < bytes.length;) {
            final n = size == 0 ? 1 + random.nextInt(40) : size;
            final end = i + n > bytes.length ? bytes.length : i + n;
            t.feed(Uint8List.sublistView(bytes, i, end));
            i = end;
          }
          expect(snapshot(t), expected, reason: 'pieces of $size');
        }
      });
    }

    // writes cut inside a cluster: the screen is the one of the whole
    final cuts = <String, (int, TextMode, List<String>)>{
      'a flag at the last column': (
        3,
        TextMode.graphemes,
        ['bA\u{1F1FA}', '\u{1F1E6}'],
      ),
      'a mark after the last column, no autowrap': (
        3,
        TextMode.legacy,
        ['\x1b[?7labक', '्'],
      ),
      'a glyph widened over a trailing half': (
        4,
        TextMode.graphemes,
        ['\x1b[44m中中\x1b[m\x1b[1;4H❤', '\u{FE0F}'],
      ),
      'insert mode, widened by a VS16': (
        6,
        TextMode.graphemes,
        ['abcd\r\x1b[4h❤', '\u{FE0F}'],
      ),
      'a Prepend, then ASCII': (6, TextMode.graphemes, ['x\u0600', 'y']),
      'a control between a glyph and a mark': (
        6,
        TextMode.legacy,
        ['e\u0080', '\u0301'],
      ),
    };
    for (final MapEntry(key: name, value: (width, mode, pieces))
        in cuts.entries) {
      test('$name: the cut gives the screen of one write', () {
        TerminalEmulator make() => TerminalEmulator(
          width: width,
          height: 2,
          scrollbackLimit: 0,
          textMode: mode,
        );
        final whole = make()..feed(utf8.encode(pieces.join()));
        final split = make();
        for (final piece in pieces) {
          split.feed(utf8.encode(piece));
        }
        expect(snapshot(split), snapshot(whole));
      });
    }
  });

  group('text', () {
    test('ASCII among other text, a mark after it joining still', () {
      final r = fed('é${'a' * 16}\u0301b中', width: 24);
      expect(r.rows.first, 'é${'a' * 15}a\u0301b中');
      expect(r.t.cellText(16, 0), 'a\u0301');
      expect(r.cursor, (20, 0));
    });

    test('a character cut short by a control is U+FFFD, the control '
        'executed', () {
      final r = Rig()..t.feed([0x61, 0xE4, 0xB8, 0x0A, 0x62]);
      expect(r.rows.take(2), ['a\u{FFFD}', '  b']);
    });

    test('a character cut short by ASCII is U+FFFD', () {
      final r = Rig(width: 24);
      r.t
        ..feed([0x61, 0xE4, 0xB8, ...List.filled(16, 0x62)])
        ..feed([0xE4])
        ..feed(List.filled(16, 0x63));
      expect(r.rows.first, 'a\uFFFD${'b' * 16}\uFFFD${'c' * 5}');
    });

    // the Encoding Standard's decoder: one U+FFFD for each maximal subpart
    // of an ill-formed sequence, and the byte that ends it starts afresh
    final invalid = <List<int>>[
      [0xED, 0xA0], // a surrogate: ED must be followed by 80..9F
      [0xED, 0xA0, 0x80],
      [0xC0, 0xAF], // C0 never leads
      [0xC1, 0xBF],
      [0xE0, 0x80, 0x80], // overlong
      [0xE0, 0x9F],
      [0xF0, 0x80], // overlong
      [0xF0, 0x87, 0x80, 0x80],
      [0xF4, 0x90, 0x80, 0x80], // above U+10FFFF
      [0xF5, 0x80, 0x80, 0x80],
      [0xF8, 0x88, 0x80, 0x80, 0x80],
      [0x80],
      [0xBF, 0x80],
      [0xE4, 0xB8], // cut short by what follows
      [0xE4, 0xB8, 0xC3, 0xA9],
      [0xF0, 0x9F, 0x98], // an emoji less its last byte
      [0xFE],
      [0xFF, 0xC0],
      [0xE4, 0x41],
    ];

    for (final bytes in invalid) {
      final hex = bytes.map((b) => b.toRadixString(16)).join(' ');
      final whole = [0x61, ...bytes, 0x7A]; // a ... z
      final want = utf8.decode(whole, allowMalformed: true);

      test('invalid UTF-8 $hex: U+FFFD per maximal subpart, any cut', () {
        for (var cut = 0; cut <= whole.length; cut++) {
          final r = Rig(width: 24)
            ..t.feed(whole.sublist(0, cut))
            ..t.feed(whole.sublist(cut));
          expect(r.rows.first, want, reason: 'cut at $cut');
        }
      });
    }

    test('a byte that can never continue a character is an error at once', () {
      for (final b in [0xC0, 0xC1, 0xF5, 0xF8, 0xFE, 0xFF, 0x80, 0xBF]) {
        final r = Rig()..t.feed([0x61, b]);
        expect(r.rows.first, 'a\uFFFD', reason: '$b');
        expect(r.cursor, (2, 0));
      }
      for (final bytes in [
        [0xED, 0xA0],
        [0xF0, 0x80],
        [0xF4, 0x90],
        [0xE0, 0x9F],
      ]) {
        final r = Rig()..t.feed([0x61, ...bytes]);
        expect(r.rows.first, 'a\uFFFD\uFFFD', reason: '$bytes');
      }
      // a valid prefix is still held for the next write
      final r = Rig()..t.feed([0x61, 0xE4, 0xB8]);
      expect(r.rows.first, 'a');
      r.t.feed([0xAD]);
      expect(r.rows.first, 'a\u4E2D');
    });
  });

  group('sequences', () {
    test('CAN and SUB abort one', () {
      expect(fed('a\x1b[3\x18Xb\x1b[\x1aY').rows.first, 'aXbY');
    });

    test('ESC inside one starts over', () {
      expect(fed('ab\x1b[1\x1b[4GX').rows.first, 'ab X');
    });

    test('a C0 control inside one is executed', () {
      expect(fed('abc\x1b[1\bDX').rows.first, 'aXc');
    });

    test('an OSC ends with BEL, with ST, or with the ESC of what follows', () {
      final r = fed(r'\e]2;one^G\e]2;two\e\\e]2;three\e[2GX');
      expect(r.t.title, 'three');
      expect(r.rows.first, ' X');
    });

    test('an OSC is cut at its limit', () {
      final r = fed('\x1b]52;cpqs;${'eHh4' * (1 << 20)}\x07ok');
      // of the base64 the sequence keeps, a megabyte less what is before it
      final write = r.events.whereType<ClipboardWrite>().single;
      expect(write.text.length, ((1 << 20) - '52;cpqs;'.length) ~/ 4 * 3);
      expect(r.rows.first, 'ok');
    });

    test('an APC, a PM and a sixel DCS are skipped', () {
      expect(
        fed(r'a\e_Gf=1;AAAA\e\b\e^pm\e\c\eP0;1;0q#0;2;0;0;0~-\e\d').rows.first,
        'abcd',
      );
    });

    // xterm: BEL ends an OSC only; an APC, a PM and a SOS end at ST
    // (ESC \), or are cancelled by CAN and SUB
    for (final intro in ['\x1b_', '\x1b^', '\x1bX', '\x1bP1\$q', '\x1bPq']) {
      final name = intro.substring(1).replaceAll('\x1b', 'ESC');
      test('a string ESC $name does not end at BEL', () {
        for (final tail in ['abc\x07def\x1b\\x']) {
          for (var cut = 0; cut <= tail.length; cut++) {
            final r = Rig(width: 20)
              ..t.feed(utf8.encode('$intro${tail.substring(0, cut)}'))
              ..t.feed(utf8.encode(tail.substring(cut)));
            expect(r.rows.first, 'x', reason: 'cut at $cut');
          }
        }
        expect((Rig()..feed('$intro\x07a')).rows.first, '');
        expect((Rig()..feed('${intro}abc\x18x')).rows.first, 'x');
        expect((Rig()..feed('${intro}abc\x1ax')).rows.first, 'x');
      });
    }

    test('a parameter too large is clamped, too many are dropped', () {
      final r = fed(r'\e[99999999999Cx');
      expect(r.cursor, (9, 0));
      final many = List.filled(40, '0').join(';');
      expect(fed('\x1b[$many;1mx').attrs(0, 0), 0);
    });

    test('a private marker after the parameters makes it malformed', () {
      expect(fed(r'\e[1?hX').rows.first, 'X');
    });
  });
}
