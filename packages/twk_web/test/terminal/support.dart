// Helpers of the view model's tests: an emulator, its rows as text and the
// frames of some standard workloads.
import 'dart:math';
import 'dart:typed_data';

import 'package:twk_core/twk_core.dart' show kGlyphMask;
import 'package:twk_term/emulator.dart';
import 'package:twk_web/src/terminal/model/screen_view.dart';

/// Row [y] of [view] as text, the blanks at its end left out.
String shownText(ScreenView view, int y) {
  final words = view.row(y);
  final b = StringBuffer();
  for (var x = 0; x < words.length; x++) {
    final glyph = words[x] & kGlyphMask;
    b.write(glyph == 0 ? ' ' : view.emulator.glyphs.stringOf(glyph));
  }
  return b.toString().trimRight();
}

/// All rows of [view] as text.
List<String> shownRows(ScreenView view) => [
  for (var y = 0; y < view.rows; y++) shownText(view, y),
];

/// What the emulator holds in its screen rows now, copied.
List<Uint64List> liveRows(TerminalEmulator em) => [
  for (var y = 0; y < em.height; y++) Uint64List.fromList(em.line(y).words),
];

/// The rows where [a] and [b] differ.
Set<int> differing(List<Uint64List> a, List<Uint64List> b) {
  final out = <int>{};
  for (var y = 0; y < a.length; y++) {
    for (var x = 0; x < a[y].length; x++) {
      if (a[y][x] != b[y][x]) {
        out.add(y);
        break;
      }
    }
  }
  return out;
}

/// A standard workload: the frames a program writes, as strings, on a screen
/// of `width` x `height`, shaped as the workloads of `tool/wasm_alloc` and
/// the bench: a spinner, a log with a bar, a list scrolling, a dashboard, a
/// tree, a shift, erasing, color, CJK and emoji.
typedef Workload = ({String name, List<String> frames});

/// The workloads, deterministic.
List<Workload> workloads(int width, int height) {
  final rnd = Random(7);
  String at(int row, String text) => '\x1b[${row + 1};1H$text';
  String cat(List<String> parts) => parts.join();
  String rgb() =>
      [rnd.nextInt(256), rnd.nextInt(256), rnd.nextInt(256)].join(';');
  final spinner = [
    for (var i = 0; i < 40; i++)
      '\x1b[1;1H${r'|/-\'[i % 4]}\x1b[2;1Hframe ${i ~/ 4}\x1b[K',
  ];
  final logBar = [
    for (var i = 0; i < 60; i++)
      cat([
        at(height - 1, ''),
        '\r\n\x1b[3${i % 8}mline $i of the log\x1b[0m ',
        'x' * (i % 30),
        at(height - 1, '[${'#' * (i % 20)}]\x1b[K'),
      ]),
  ];
  final listScroll = [
    for (var i = 0; i < 40; i++)
      cat([
        '\x1b[1;${height}r\x1b[$height;1H\r\nitem number $i',
        '\x1b[r\x1b[$height;1H',
      ]),
  ];
  final dash = [
    for (var i = 0; i < 40; i++)
      '\x1b[H${[
        for (var y = 0; y < height; y++)
          if (y % 3 == i % 3) cat([
              '\x1b[48;5;${(y * 5 + i) % 256}m',
              'cpu ${(i * 7 + y) % 100}% '.padRight(width),
              '\x1b[0m',
            ]) else at(y, ''),
      ].join('\r\n')}',
  ];
  final tree = [
    for (var i = 0; i < 20; i++)
      '\x1b[2J\x1b[H${[
        for (var y = 0; y < height; y++) '${'  ' * (y % 5)}├─ node $y.$i',
      ].join('\r\n')}',
  ];
  final shift = [
    for (var i = 0; i < 30; i++)
      cat([
        '\x1b[5;${height - 2}r\x1b[${height - 2};1H\x1b[${1 + i % 3}S',
        '\x1b[r\x1b[${i % 4 + 1}T\x1b[1;1Hshift $i',
      ]),
  ];
  final erasing = [
    for (var i = 0; i < 30; i++)
      cat([
        at(i % height, 'abcdefghij' * (width ~/ 10)),
        '\x1b[${(i * 3) % height + 1};${i % 20 + 1}H\x1b[${i % 3}K',
        '\x1b[${(i * 5) % height + 1};1H\x1b[${i % 3}J\x1b[2;5H\x1b[3X',
      ]),
  ];
  final color = [
    for (var i = 0; i < 30; i++)
      cat([
        for (var y = 0; y < height; y += 3)
          at(
            y,
            cat([
              for (var x = 0; x < 10; x++) '\x1b[38;2;${rgb()}m#',
            ]),
          ),
      ]),
  ];
  final cjk = [
    for (var i = 0; i < 30; i++)
      cat([
        '\x1b[?2027h',
        at(i % height, '日本語のテキスト $i 👨‍👩‍👧 é 🇯🇵 '),
        at((i * 7) % height, '全角ＡＢＣ'),
      ]),
  ];
  final edges = [
    for (var i = 0; i < 30; i++)
      cat([
        '\x1b[${i % height + 1};${width - 5 + i % 4}H${i % 10}',
        '\x1b[${(i * 5) % height + 1};${width}Hz\x1b[${i % height + 1};1H',
      ]),
  ];
  final alternate = [
    '\x1b[?1049h\x1b[H\x1b[2Jalt screen',
    '\x1b[2;1Hmore',
    '\x1b[?1049lback',
  ];
  return [
    (name: 'spinner', frames: spinner),
    (name: 'log with a bar', frames: logBar),
    (name: 'list scrolling', frames: listScroll),
    (name: 'dashboard', frames: dash),
    (name: 'tree', frames: tree),
    (name: 'shift', frames: shift),
    (name: 'erasing', frames: erasing),
    (name: 'color', frames: color),
    (name: 'cjk and emoji', frames: cjk),
    (name: 'right edge', frames: edges),
    (name: 'alternate screen', frames: alternate),
  ];
}
