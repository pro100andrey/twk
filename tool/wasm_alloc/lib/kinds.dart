/// The kinds of sequence the failure report prices one by one: a unit of
/// input repeated, fed into a warmed emulator, bytes allocated per
/// repetition. Where a load is over its budget this says which sequence of
/// its mix allocates.
library;

import 'dart:convert';
import 'dart:typed_data';

/// How many times a unit is repeated.
const kindReps = 5000;

/// The units, by the name the report gives them.
const kindUnits = <String, String>{
  'print-ascii': 'abcdefghij',
  'newline': 'ab\r\n',
  'su-region': '\x1b[1;50r\x1b[S\x1b[r\x1b[50H',
  'su': '\x1b[S',
  'decstbm': '\x1b[1;50r\x1b[r',
  'sync': '\x1b[?2026h\x1b[?2026l',
  'cursor-mode': '\x1b[?25l\x1b[?25h',
  'sgr-indexed': '\x1b[38;5;123;48;5;45mab',
  'sgr-rgb': '\x1b[38;2;220;220;220;48;2;16;18;24mab',
  'sgr-attr': '\x1b[1;3;4m\x1b[0mab',
  'cup': '\x1b[25;60H',
  'cup-print': '\x1b[25;60Hx',
  'cuf-cub': '\x1b[3C\x1b[3D',
  'el': '\x1b[K',
  'ech': '\x1b[2X',
  'ed': '\x1b[J',
  // The emulator keeps the last title and the last link it parsed, and
  // answers a repeat from that; so the two kinds that price a change
  // alternate two, and the `-same` ones price the repeat.
  'osc-title': '\x1b]0;title a\x07\x1b]0;title b\x07',
  'osc-title-same': '\x1b]0;title\x07',
  'osc-link':
      '\x1b]8;;https://x.dev/a\x1b\\ab\x1b]8;;\x1b\\'
      '\x1b]8;;https://x.dev/b\x1b\\ab\x1b]8;;\x1b\\',
  'osc-link-same': '\x1b]8;;https://x.dev/a\x1b\\ab\x1b]8;;\x1b\\',
  'dcs-skip': '\x1bPqabcdefghijklmnopqrstuvwxyz\x1b\\',
  'text-cjk': '你好世界',
  'text-latin1': 'éäü',
  'text-mixed': 'a · 你好 · b ',
  'emoji': '\u{1f600}\u{1f44d}\u{1f3fb}',
  'emoji-zwj': '\u{1f468}‍\u{1f469}‍\u{1f467}',
  'combining': 'éô',
};

/// [unit] repeated [kindReps] times, as bytes.
Uint8List repeatUnit(String unit) {
  final u = utf8.encode(unit);
  final out = Uint8List(u.length * kindReps);
  for (var i = 0; i < kindReps; i++) {
    out.setRange(i * u.length, (i + 1) * u.length, u);
  }
  return out;
}
