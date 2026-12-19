// What the table slice changed in the emulator, each held to what it was:
// modes found by a list, a title or link of the bytes of the last one made
// from no new decode, and text beyond ASCII put from the parser's code
// units.
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_term/twk_term.dart';

import 'support.dart';

void main() {
  group('TerminalMode.of', () {
    test('finds every mode by its code, and nothing else, as a scan of the '
        'values does', () {
      for (final private in [true, false]) {
        for (var code = -3; code < 4000; code++) {
          TerminalMode? want;
          for (final m in TerminalMode.values) {
            if (m.code == code && m.ansi != private) {
              want = m;
            }
          }
          expect(
            TerminalMode.of(code, private: private),
            want,
            reason: 'code $code private $private',
          );
        }
      }
    });

    test("the highest code is below the list's end", () {
      final top = TerminalMode.values
          .map((m) => m.code)
          .reduce(
            (a, b) => a > b ? a : b,
          );
      expect(TerminalMode.of(top, private: true), isNotNull);
      expect(TerminalMode.of(top + 1, private: true), isNull);
    });
  });

  group('OSC titles and links of the same bytes as the last', () {
    test('a title repeated is the same title, set, not announced again', () {
      final r = fed(r'\e]2;same^G\e]2;same^G\e]0;same^G\e]2;other^G');
      expect(r.t.title, 'other');
      expect(r.events.whereType<TitleChanged>().map((e) => e.title), [
        'same',
        'other',
      ]);
      // OSC 0 with the same bytes sets the icon name too, as it did
      expect(r.events.whereType<IconNameChanged>().map((e) => e.name), [
        'same',
      ]);
    });

    test('OSC 1 and 2 of the bytes of an OSC 0 each set their own', () {
      final r = fed(r'\e]0;x^G\e]1;y^G\e]1;x^G\e]2;x^G');
      expect(r.t.title, 'x');
      expect(r.t.iconName, 'x');
      expect(r.events.map((e) => '$e'), [
        for (final e in r.events) '$e',
      ]);
      expect(r.events.whereType<TitleChanged>().map((e) => e.title), ['x']);
      expect(r.events.whereType<IconNameChanged>().map((e) => e.name), [
        'x',
        'y',
        'x',
      ]);
    });

    test('a title of other bytes with the same length is not the last', () {
      final r = fed(r'\e]2;abc^G\e]2;abd^G\e]2;abc^G');
      expect(r.events.whereType<TitleChanged>().map((e) => e.title), [
        'abc',
        'abd',
        'abc',
      ]);
    });

    test('a title with UTF-8 in it, repeated, is the title decoded once', () {
      final r = fed('\\e]2;ü中\u{1F600}^G\\e]2;x^G\\e]2;ü中\u{1F600}^G');
      expect(r.events.whereType<TitleChanged>().map((e) => e.title), [
        'ü中\u{1F600}',
        'x',
        'ü中\u{1F600}',
      ]);
    });

    test('an empty title, bare and with its semicolon', () {
      final r = fed(r'\e]2;t^G\e]2;^G\e]2^G\e]2;^G');
      expect(r.t.title, '');
      expect(r.events.whereType<TitleChanged>().map((e) => e.title), [
        't',
        '',
      ]);
    });

    test('a link repeated styles the cells again, and `8;;` ends it', () {
      final r = fed(
        r'\e]8;;http://a\e\a\e]8;;\e\b\e]8;;http://a\e\c'
        r'\e]8;id=1;http://a\e\d\e]8;id=1;http://a\e\f\e]8;;\e\',
      );
      expect(
        [for (var x = 0; x < 5; x++) r.link(x, 0)],
        ['http://a', null, 'http://a', 'http://a', 'http://a'],
      );
      expect(r.link(5, 0), isNull);
    });

    test('a link too long ends the link, and again of the same bytes', () {
      final long = 'http://x/${'a' * 2083}';
      final r = fed(
        '\\e]8;;http://ok\\e\\a\\e]8;;$long\\e\\b\\e]8;;$long\\e\\c',
      );
      expect(
        [for (var x = 0; x < 3; x++) r.link(x, 0)],
        [
          'http://ok',
          null,
          null,
        ],
      );
    });

    test(
      'a link the same bytes as the last after another link is the other',
      () {
        final r = fed(
          r'\e]8;;http://a\e\a\e]8;;http://b\e\b\e]8;;http://a\e\c',
        );
        expect(
          [for (var x = 0; x < 3; x++) r.link(x, 0)],
          [
            'http://a',
            'http://b',
            'http://a',
          ],
        );
      },
    );
  });

  group('text beyond ASCII from code units', () {
    // the same text as one write and as a byte at a time (which the parser
    // hands over in pieces) must make the same screen, in both modes
    String screen(Rig r) => [
      for (var y = 0; y < r.t.height; y++)
        [for (var x = 0; x < r.t.width; x++) r.t.cellText(x, y)].join('|'),
      '${r.t.cursorX},${r.t.cursorY}',
    ].join('\n');

    const texts = [
      'héllo wörld',
      '中文字符串漢字かな',
      '\u{1F600}\u{1F468}\u200D\u{1F469}\u200D\u{1F467}\u{1F1FA}\u{1F1E6}',
      'e\u0301\u0302 a\u0300 क्ष ❤\uFE0F',
      'ab\u00ADcd',
      '\u{1D7D8}\u{1D7D9}x\u{E0100}',
    ];
    for (final mode in TextMode.values) {
      test('whole or a byte at a time ($mode)', () {
        for (final text in texts) {
          final whole = Rig(width: 12, mode: mode)..t.feedText(text);
          final bytes = Rig(width: 12, mode: mode);
          for (final b in utf8.encode(text)) {
            bytes.t.feed([b]);
          }
          expect(screen(bytes), screen(whole), reason: text);
          final a = Rig(width: 12, mode: mode)..t.feedText('a$text');
          final c = Rig(width: 12, mode: mode)
            ..t.feedText('a')
            ..t.feedText(text);
          expect(screen(c), screen(a), reason: 'after a: $text');
        }
      });
    }
  });
}
