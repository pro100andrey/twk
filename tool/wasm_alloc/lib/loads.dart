// Escape sequences are glued to each other and to text on purpose: the lint
// for adjacent strings is about words.
// ignore_for_file: missing_whitespace_between_adjacent_strings

/// The standard loads of the wasm allocation gate: byte streams the
/// emulator is fed, generated here, deterministically, so that nothing big is
/// checked in and the same bytes come out under the VM (the tests) and under
/// dart2wasm (the gate).
///
/// They follow the classes of twk-termbench's workloads, small: lines that
/// scroll, a screen of text, a cell a colour, runs of colour, cursor motion,
/// scroll regions, erasing, CJK, emoji, mixed scripts, titles and links,
/// synchronized updates, a string skipped (sixel), and a frame of a UI.
library;

import 'dart:convert';
import 'dart:typed_data';

/// How many times the probe measures each load's steady-state pass; the gate
/// takes the least (see `Measure.allocated`).
const gatePasses = 5;

/// The emulator's size and scrollback in the gate: the protocol's 120 x 50;
/// the scrollback is short so that the warm-up fills it, as a growing
/// scrollback is a cost of its own that a budget of bytes per input byte
/// must not count.
const gateWidth = 120;
const gateHeight = 50;
const gateScrollback = 200;

/// The size of the chunks a load is fed in, a pseudo-terminal's reads.
const int chunkSize = 64 * 1024;

/// The size of the chunks of a frame load: the bytes between two frames of
/// the widget (a frame a few KB of a program's output, not a 64 KiB read).
const int frameChunkSize = 8 * 1024;

/// The prefix of the names of the loads measured through the widget's frame
/// builder: `frame-sgr-256` is `sgr-256`'s bytes, a frame built from the
/// emulator after each chunk (see `bin/probe.dart`).
const framePrefix = 'frame-';

/// The prefix of the names of the loads the images in them are decoded from:
/// `decode-sixel` is a stream of sixel images, each told to the emulator as
/// an `ImageCommand` (`keepImages`) and decoded after each chunk (see
/// `bin/images_probe.dart`): what the decoders allocate over the emulator's.
const decodePrefix = 'decode-';

/// The loads `bin/images_probe.dart` runs: those that make the emulator's
/// events. The others are `bin/probe.dart`'s.
bool isImageLoad(String name) =>
    name.startsWith(decodePrefix) || name == 'frame-images';

/// One load: [name], its bytes cut into `chunks` of `size` bytes.
class Load {
  Load(this.name, Uint8List bytes, {int size = chunkSize}) : bytes = bytes {
    for (var i = 0; i < bytes.length; i += size) {
      final end = i + size < bytes.length ? i + size : bytes.length;
      chunks.add(Uint8List.sublistView(bytes, i, end));
    }
  }

  final String name;
  final Uint8List bytes;
  final List<Uint8List> chunks = [];
}

/// A small deterministic generator (xorshift32), the same on every platform.
class Rng {
  Rng(int seed) : _s = seed == 0 ? 1 : seed & 0xffffffff;

  int _s;

  int next() {
    var x = _s;
    x ^= (x << 13) & 0xffffffff;
    x ^= x >> 17;
    x ^= (x << 5) & 0xffffffff;
    return _s = x;
  }

  /// An integer from `[0, n)`.
  int below(int n) => next() % n;
}

/// A builder of one load's text, up to [target] bytes of UTF-8.
class _Out {
  _Out(this.target);

  final int target;
  final _b = StringBuffer();
  var size = 0;

  bool get open => size < target;

  void add(String s) {
    _b.write(s);
    size += utf8.encode(s).length;
  }

  Uint8List bytes() => Uint8List.fromList(utf8.encode(_b.toString()));
}

/// Bytes a load holds, about; the gate measures a pass of them.
const int loadBytes = 384 * 1024;

String _ascii(Rng r, int n) =>
    String.fromCharCodes([for (var i = 0; i < n; i++) 0x21 + r.below(0x5e)]);

Uint8List _lightCells() {
  final r = Rng(11);
  final o = _Out(loadBytes);
  while (o.open) {
    final b = StringBuffer('\x1b[H');
    for (var y = 0; y < gateHeight; y++) {
      b.write(_ascii(r, gateWidth));
    }
    o.add(b.toString());
  }
  return o.bytes();
}

Uint8List _denseCells() {
  final r = Rng(12);
  const attrs = ['1', '3', '4', '1;3', '0'];
  final o = _Out(loadBytes);
  while (o.open) {
    final b = StringBuffer('\x1b[H');
    for (var i = 0; i < gateHeight * gateWidth; i++) {
      b.write(
        '\x1b[38;5;${r.below(256)};48;5;${r.below(256)};'
        '${attrs[r.below(attrs.length)]}m${_ascii(r, 1)}',
      );
    }
    b.write('\x1b[0m');
    o.add(b.toString());
  }
  return o.bytes();
}

Uint8List _mediumCells() {
  final r = Rng(13);
  final o = _Out(loadBytes);
  while (o.open) {
    final b = StringBuffer('\x1b[H');
    for (var y = 0; y < gateHeight; y++) {
      var x = 0;
      while (x < gateWidth) {
        final run = 1 + r.below(12);
        final n = run > gateWidth - x ? gateWidth - x : run;
        b.write(
          '\x1b[38;2;${r.below(256)};${r.below(256)};${r.below(256)}m'
          '${_ascii(r, n)}',
        );
        x += n;
      }
    }
    b.write('\x1b[0m');
    o.add(b.toString());
  }
  return o.bytes();
}

Uint8List _scrollShort() {
  final o = _Out(loadBytes);
  final unit = 'y\r\n' * 1000;
  while (o.open) {
    o.add(unit);
  }
  return o.bytes();
}

Uint8List _scrollLines() {
  final r = Rng(14);
  final o = _Out(loadBytes);
  while (o.open) {
    o.add('${_ascii(r, gateWidth - 1)}\r\n');
  }
  return o.bytes();
}

Uint8List _region(int top, int bottom, int at) {
  final r = Rng(top * 100 + bottom);
  final o = _Out(loadBytes)..add('\x1b[$top;${bottom}r\x1b[$at;1H');
  while (o.open) {
    o.add('${_ascii(r, gateWidth - 1)}\r\n');
  }
  o.add('\x1b[r');
  return o.bytes();
}

Uint8List _cursorMotion() {
  final r = Rng(15);
  final o = _Out(loadBytes);
  while (o.open) {
    o.add(
      '\x1b[${1 + r.below(gateHeight)};${1 + r.below(gateWidth)}H'
      '${_ascii(r, 1)}',
    );
  }
  return o.bytes();
}

Uint8List _erase() {
  final r = Rng(16);
  final o = _Out(loadBytes);
  while (o.open) {
    o.add(
      '\x1b[${1 + r.below(gateHeight)};${1 + r.below(gateWidth)}H'
      '${_ascii(r, 20)}\x1b[K\x1b[${1 + r.below(8)}X\x1b[1K'
      '${r.below(40) == 0 ? '\x1b[2J' : ''}${r.below(40) == 0 ? '\x1b[J' : ''}',
    );
  }
  return o.bytes();
}

final List<String> _cjk = [
  for (var c = 0x4e00; c < 0x9fff; c++) String.fromCharCode(c),
];

Uint8List _cjkLines() {
  final r = Rng(17);
  final o = _Out(loadBytes);
  while (o.open) {
    final b = StringBuffer();
    for (var i = 0; i < gateWidth ~/ 2 - 1; i++) {
      b.write(_cjk[r.below(_cjk.length)]);
    }
    o.add('$b\r\n');
  }
  return o.bytes();
}

Uint8List _emoji() {
  final r = Rng(18);
  final pool = <String>[
    for (var c = 0x1f600; c < 0x1f64f; c++) String.fromCharCode(c),
    for (var c = 0x1f300; c < 0x1f3ff; c++) String.fromCharCode(c),
    for (var i = 0; i < 5; i++) '\u{1f44d}${String.fromCharCode(0x1f3fb + i)}',
    '\u{1f468}‍\u{1f469}‍\u{1f467}‍\u{1f466}',
    '\u{1f3f3}️‍\u{1f308}',
    '❤️',
    '\u{1f1fa}\u{1f1e6}',
    '\u{1f1ef}\u{1f1f5}',
  ];
  final o = _Out(loadBytes);
  while (o.open) {
    var cells = 0;
    final b = StringBuffer();
    while (cells < gateWidth - 4) {
      b.write(pool[r.below(pool.length)]);
      if (r.below(10) < 3) {
        b.write(_ascii(r, 1));
        cells++;
      }
      cells += 2;
    }
    o.add('$b\r\n');
  }
  return o.bytes();
}

Uint8List _mixedScripts() {
  final r = Rng(19);
  final pools = <List<String>>[
    [for (var c = 0x430; c < 0x450; c++) String.fromCharCode(c)],
    [for (var c = 0x3b1; c < 0x3ca; c++) String.fromCharCode(c)],
    [for (var c = 0x2500; c < 0x2580; c++) String.fromCharCode(c)],
    ['é', 'ä', 'ộ'],
    _cjk.sublist(0, 500),
  ];
  final o = _Out(loadBytes);
  while (o.open) {
    var cells = 0;
    final b = StringBuffer();
    while (cells < gateWidth - 3) {
      final p = pools[r.below(pools.length)];
      b.write(p[r.below(p.length)]);
      cells += identical(p, pools[4]) ? 2 : 1;
    }
    o.add('$b\r\n');
  }
  return o.bytes();
}

Uint8List _titlesLinks() {
  final r = Rng(20);
  final o = _Out(loadBytes);
  var n = 0;
  while (o.open) {
    n++;
    o.add(
      '\x1b]0;title ${n % 7}\x07'
      '\x1b]8;;https://example.dev/${n % 5}\x1b\\${_ascii(r, 8)}\x1b]8;;\x1b\\'
      '\x1b[?2026h\x1b[?25l\x1b[?25h\x1b[?2026l\r\n',
    );
  }
  return o.bytes();
}

Uint8List _sixel() {
  final r = Rng(21);
  final o = _Out(loadBytes);
  while (o.open) {
    final b = StringBuffer('\x1bPq"1;1;100;100#0;2;0;0;0#1;2;100;100;0');
    for (var i = 0; i < 1500; i++) {
      b.write('#${r.below(2)}!${1 + r.below(30)}${_ascii(r, 1)}-');
    }
    b.write('\x1b\\');
    o.add(b.toString());
  }
  return o.bytes();
}

/// Sixel images of 240 x 120 pixels in 8 colours, one after the other: every
/// band a run of runs, as an encoder of an image with flat areas writes.
Uint8List _decodeSixel() {
  final r = Rng(23);
  final o = _Out(loadBytes);
  while (o.open) {
    final b = StringBuffer('\x1bP0;1;0q"1;1;240;120');
    for (var c = 0; c < 8; c++) {
      b.write('#$c;2;${r.below(101)};${r.below(101)};${r.below(101)}');
    }
    for (var band = 0; band < 20; band++) {
      for (var c = 0; c < 8; c++) {
        b.write('#$c');
        for (var x = 0; x < 240;) {
          final n = 1 + r.below(24);
          if (n < 4) {
            b.write(String.fromCharCode(63 + r.below(64)) * n);
          } else {
            b.write('!$n${String.fromCharCode(63 + r.below(64))}');
          }
          x += n;
        }
        b.write(c < 7 ? r'$' : '-');
      }
    }
    b.write('\x1b\\');
    o.add(b.toString());
  }
  return o.bytes();
}

/// Kitty images of 64 x 32 pixels of raw RGB (`f=24`), one APC each.
Uint8List _decodeKitty() {
  final r = Rng(24);
  final o = _Out(loadBytes);
  while (o.open) {
    final pixels = Uint8List(64 * 32 * 3);
    for (var i = 0; i < pixels.length; i++) {
      pixels[i] = r.below(256);
    }
    o.add('\x1b_Ga=T,f=24,s=64,v=32;${base64.encode(pixels)}\x1b\\');
  }
  return o.bytes();
}

/// A UI frame redrawn: synchronized, a box, a list with a selection, a status
/// bar, a spinner; each frame a diff, not the whole screen, as an app's.
Uint8List _uiFrames() {
  final r = Rng(22);
  final o = _Out(loadBytes);
  var f = 0;
  while (o.open) {
    f++;
    final b = StringBuffer('\x1b[?2026h\x1b[?25l')
      ..write('\x1b[1;1H\x1b[0m┌${'─' * (gateWidth - 2)}┐');
    for (var y = 2; y < gateHeight; y++) {
      final sel = y == 2 + f % 40;
      b.write(
        '\x1b[$y;1H│${sel ? '\x1b[7m' : '\x1b[0m'}'
        ' ${_ascii(r, 30)} ${sel ? '\x1b[0m' : ''}'
        '\x1b[38;2;${r.below(256)};120;200m ${_ascii(r, 20)}\x1b[0m'
        '\x1b[$y;${gateWidth}H│',
      );
    }
    b.write(
      '\x1b[$gateHeight;1H\x1b[1;44m status ${f % 100} \x1b[0m'
      '\x1b[K${r'|/-\'[f % 4]}\x1b[?2026l',
    );
    o.add(b.toString());
  }
  return o.bytes();
}

/// The makers of the gate's loads, by name and in the gate's order: the one
/// list `loadNames` and `buildLoads` read.
///
/// - `text-screen`: a screen of ASCII text redrawn.
/// - `sgr-256`: a 256-colour SGR before every cell.
/// - `sgr-rgb`: truecolour SGR before runs of 1 to 12 cells.
/// - `scroll-short`, `scroll-lines`: one-cell and full lines, scrolling.
/// - `region-bottom`, `region-top`: scrolling in a region.
/// - `cursor-motion`: CUP and one character, at random.
/// - `erase`: EL, ECH, ED, after text at random.
/// - `cjk`, `emoji`, `mixed-scripts`: wide, emoji and mixed text.
/// - `titles-links`: OSC 0 and 8, synchronized update, cursor mode.
/// - `sixel`: DCS strings, skipped.
/// - `ui-frames`: a UI redrawn as diffs, synchronized.
/// - `decode-sixel`, `decode-kitty`: images of those protocols the emulator
///   is fed (it keeps them: `keepImages`) and the decoders decode after each
///   chunk, `decodeSixel` and `decodeKittyRaw`, the pixels dropped.
/// - `frame-text-screen`, `frame-sgr-256`, `frame-sgr-rgb`, `frame-ui-frames`:
///   the bytes of the load of that name, and after each 8 KiB chunk the
///   widget's frame built (a `ScreenView` update and `FrameBuilder.buildRow`
///   of every row, the glyph atlas drawn by a painter that draws nothing),
///   the theme set again every fourth frame (as a user switching theme, or
///   the host's palette changing): what the widget allocates over the
///   emulator's.
/// - `frame-images`: `decode-sixel`'s images, and after each 8 KiB chunk the
///   frame built as above and the placements the view found laid out on the
///   canvas (`layoutImage`): what the widget's images allocate before a
///   renderer draws them.
final Map<String, Uint8List Function()> _makers = {
  'text-screen': _lightCells,
  'sgr-256': _denseCells,
  'sgr-rgb': _mediumCells,
  'scroll-short': _scrollShort,
  'scroll-lines': _scrollLines,
  'region-bottom': () => _region(2, gateHeight, gateHeight),
  'region-top': () => _region(1, gateHeight - 1, gateHeight - 1),
  'cursor-motion': _cursorMotion,
  'erase': _erase,
  'cjk': _cjkLines,
  'emoji': _emoji,
  'mixed-scripts': _mixedScripts,
  'titles-links': _titlesLinks,
  'sixel': _sixel,
  'ui-frames': _uiFrames,
  'decode-sixel': _decodeSixel,
  'decode-kitty': _decodeKitty,
  'frame-text-screen': _lightCells,
  'frame-sgr-256': _denseCells,
  'frame-sgr-rgb': _mediumCells,
  'frame-ui-frames': _uiFrames,
  'frame-images': _decodeSixel,
};

/// The gate's loads, by name. Built on call: the bytes are tens of megabytes
/// together and wanted by one run only.
List<Load> buildLoads([Iterable<String>? only]) {
  final names = only?.toList() ?? loadNames;
  return [
    for (final n in names)
      Load(
        n,
        (_makers[n] ?? (throw ArgumentError('no such load: $n')))(),
        size: n.startsWith(framePrefix) ? frameChunkSize : chunkSize,
      ),
  ];
}

/// The names of the gate's loads, in order.
List<String> get loadNames => _makers.keys.toList();
