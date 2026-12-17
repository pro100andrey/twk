/// libvterm's `t/*.test` run against twk_term: bytes pushed, the cursor, pen,
/// screen and replies asked for and compared. What libvterm's callbacks say
/// (`putglyph`, `erase`, `scrollrect` ...) is about its own structure and is
/// counted, not checked.
library;

import 'dart:convert';
import 'dart:io';

import 'package:twk_core/twk_core.dart' show Attr, Mod, MouseEvent, MouseKind;

import '../scene.dart';
import 'cells.dart';
import 'libvterm_dsl.dart';
import 'ref_paths.dart';

/// What happened in one block of a test file (`!name`).
final class BlockResult {
  /// An empty result of [file]'s block [name].
  BlockResult(this.file, this.name);

  /// The file, `13state_edit`.
  final String file;

  /// The block's heading.
  final String name;

  /// How many assertions and replies were checked.
  var checked = 0;

  /// How many callback expectations were left unchecked.
  var callbacks = 0;

  /// What was left out for another reason, each in a line.
  final skipped = <String>[];

  /// What differed, each in a line with the file's line number.
  final failures = <String>[];

  /// `file: name`, the allow-list's key.
  String get key => '$file: $name';

  /// No failure.
  bool get ok => failures.isEmpty;
}

/// The names of the imported files, sorted, without `.test`.
List<String> libvtermFiles() => [
  for (final f in Directory('${refRoot()}/libvterm').listSync())
    if (f.path.endsWith('.test'))
      f.uri.pathSegments.last.replaceAll('.test', ''),
]..sort();

/// Runs a file.
List<BlockResult> runLibvterm(String file) {
  final text = File('${refRoot()}/libvterm/$file.test').readAsStringSync();
  return runLibvtermText(file, text);
}

/// Runs the script [text], as the file [file].
List<BlockResult> runLibvtermText(String file, String text) =>
    _Runner(file, parseLines(text)).run();

final class _Runner {
  _Runner(this.file, this.lines);

  final String file;
  final List<Line> lines;
  Scene? s;
  final results = <BlockResult>[];
  late var block = BlockResult(file, '(before the first block)');
  var bytesMode = false;
  var mouseRow = 0;
  var mouseCol = 0;
  int? heldButton;
  var tainted = false;

  // The command whose replies are being collected.
  String? pendingCmd;
  final expectedOut = <int>[];
  var pendingLine = 0;

  List<BlockResult> run() {
    for (final l in lines) {
      switch (l) {
        case Heading():
          _flush();
          if (block.checked + block.callbacks + block.skipped.length > 0 ||
              results.isNotEmpty) {
            results.add(block);
          }
          block = BlockResult(file, l.name);
          tainted = false;
        case Command():
          _flush();
          _command(l);
        case Expect():
          if (l.word == 'output') {
            expectedOut.addAll(perlBytes(l.arg));
          } else {
            block.callbacks++;
          }
        case Assertion():
          _flush();
          _assert(l);
      }
    }
    _flush();
    results.add(block);
    return [
      for (final r in results)
        if (r.checked + r.callbacks + r.skipped.length > 0) r,
    ];
  }

  /// Compares what the emulator sent since the last command with the
  /// `output` lines that followed it.
  void _flush() {
    final sc = s;
    if (sc == null) {
      expectedOut.clear();
      return;
    }
    if (pendingCmd != null) {
      final got = sc.takeSent();
      final want = utf8.decode(expectedOut, allowMalformed: true);
      if (got != want) {
        if (!(got.isEmpty && want.isEmpty)) {
          block.failures.add(
            'line $pendingLine, $pendingCmd: sent ${_q(got)}, '
            'expected ${_q(want)}',
          );
        }
      }
      if (want.isNotEmpty || got.isNotEmpty) {
        block.checked++;
      }
    }
    pendingCmd = null;
    expectedOut.clear();
  }

  void _command(Command c) {
    final sc = s;
    switch (c.word) {
      case 'INIT':
        s = Scene(width: 80, height: 25, strict: false);
        bytesMode = false;
      case 'UTF8':
        bytesMode = c.arg == '0';
      case 'WANTPARSER' || 'WANTSTATE' || 'WANTSCREEN' || 'WANTENCODING':
        break;
      case 'RESET':
        sc!.t.reset();
        _arm(c);
      case 'RESIZE':
        final m = RegExp(r'(\d+)\s*,\s*(\d+)').firstMatch(c.arg)!;
        sc!.t.resize(int.parse(m[2]!), int.parse(m[1]!));
        _arm(c);
      case 'PUSH':
        if (bytesMode) {
          block.skipped.add('line ${c.number}: bytes, not UTF-8 (UTF8 0)');
          tainted = true;
          return;
        }
        sc!.t.feed(perlBytes(c.arg));
        _arm(c);
      case 'DAMAGEFLUSH' || 'DAMAGEMERGE' || 'SETDEFAULTCOL':
        block.skipped.add(
          'line ${c.number}: ${c.word} (libvterm damage or API)',
        );
        tainted = tainted || c.word == 'SETDEFAULTCOL';
      case 'ENCIN':
        block.skipped.add(
          'line ${c.number}: ENCIN (libvterm decoder internals)',
        );
      case 'FOCUS':
        sc!.t.sendFocus(focused: c.arg == 'IN');
        _arm(c);
      case 'MOUSEMOVE':
        final m = RegExp(r'(\d+)\s*,\s*(\d+)\s*(\w*)').firstMatch(c.arg)!;
        final row = int.parse(m[1]!);
        final col = int.parse(m[2]!);
        _arm(c);
        // libvterm reports a move to another cell only.
        if (row != mouseRow || col != mouseCol) {
          mouseRow = row;
          mouseCol = col;
          sc!.t.sendMouse(
            MouseEvent(
              heldButton == null ? MouseKind.move : MouseKind.drag,
              col,
              row,
              button: heldButton ?? 0,
              modifiers: _mods(m[3]!),
            ),
          );
        }
      case 'MOUSEBTN':
        final m = RegExp(r'([du])\s+(\d+)\s*(\w*)').firstMatch(c.arg)!;
        final down = m[1] == 'd';
        final b = int.parse(m[2]!);
        _arm(c);
        final mods = _mods(m[3]!);
        if (b >= 4) {
          // The wheel: libvterm sends a press only.
          if (down) {
            sc!.t.sendMouse(
              MouseEvent(
                const [
                  MouseKind.wheelUp,
                  MouseKind.wheelDown,
                  MouseKind.wheelLeft,
                  MouseKind.wheelRight,
                ][b - 4],
                mouseCol,
                mouseRow,
                modifiers: mods,
              ),
            );
          }
        } else {
          heldButton = down ? b - 1 : null;
          sc!.t.sendMouse(
            MouseEvent(
              down ? MouseKind.down : MouseKind.up,
              mouseCol,
              mouseRow,
              button: b - 1,
              modifiers: mods,
            ),
          );
        }
      case 'INKEY' || 'INCHAR' || 'PASTE':
        block.skipped.add('line ${c.number}: ${c.word} (input encoding)');
      case 'SELECTION':
        block.skipped.add('line ${c.number}: SELECTION (OSC 52 callbacks)');
      default:
        block.skipped.add('line ${c.number}: ${c.word}');
    }
  }

  static int _mods(String m) =>
      (m.contains('S') ? Mod.shift : 0) |
      (m.contains('A') ? Mod.alt : 0) |
      (m.contains('C') ? Mod.ctrl : 0);

  void _arm(Command c) {
    pendingCmd = '${c.word} ${c.arg}';
    pendingLine = c.number;
    expectedOut.clear();
  }

  void _assert(Assertion a) {
    final sc = s;
    if (sc == null || bytesMode || tainted) {
      block.skipped.add('line ${a.number}: ?${a.what}');
      return;
    }
    final head = a.what.split(' ').first;
    try {
      switch (head) {
        case 'cursor':
          _eq(a, '${sc.t.cursorY},${sc.t.cursorX}', a.value, 'cursor');
        case 'pen':
          _pen(a, sc);
        case 'lineinfo':
          _lineinfo(a, sc);
        case 'screen_row':
          final row = int.parse(a.what.split(' ')[1]);
          _eq(
            a,
            _runes(_rectText(sc, row, 0, row + 1, sc.width)),
            _wanted(a),
            'row $row',
          );
        case 'screen_chars':
          final r = _rect(a);
          _eq(
            a,
            _runes(_rectText(sc, r[0], r[1], r[2], r[3])),
            _wanted(a),
            'chars',
          );
        case 'screen_text':
          final r = _rect(a);
          final bytes = utf8.encode(_rectText(sc, r[0], r[1], r[2], r[3]));
          _eq(a, bytes.map(_hex).join(','), _wantedBytes(a), 'text');
        case 'screen_cell':
          _cell(a, sc);
        case 'screen_eol':
          final p = _pair(a);
          _eq(a, '${_isEol(sc, p[0], p[1]) ? 1 : 0}', a.value, 'eol');
        case 'screen_attrs_extent':
          block.skipped.add(
            'line ${a.number}: ?screen_attrs_extent (libvterm API)',
          );
          return;
        default:
          block.skipped.add('line ${a.number}: ?${a.what}');
          return;
      }
    } on Object catch (e) {
      block.checked++;
      block.failures.add('line ${a.number}, ?${a.what}: threw $e');
    }
  }

  void _eq(Assertion a, String got, String want, String what) {
    block.checked++;
    if (got != want) {
      block.failures.add(
        'line ${a.number}, ?${a.what}: got $got, expected $want',
      );
    }
  }

  // ---- expected values

  String _wanted(Assertion a) {
    final v = a.value;
    final cps = v.startsWith('"')
        ? perlBytes(v)
        : v.isEmpty
        ? <int>[]
        : [
            for (final h in v.split(','))
              int.parse(h.trim().replaceFirst('0x', ''), radix: 16),
          ];
    return _noTrailingBlanks(cps).map(_hex).join(',');
  }

  /// A cell written with a space and an erased one are the same in
  /// twk_term, so the spaces ending an expected text are not held to.
  static List<int> _noTrailingBlanks(List<int> cps) {
    var end = cps.length;
    while (end > 0 && cps[end - 1] == 0x20) {
      end--;
    }
    return cps.sublist(0, end);
  }

  String _wantedBytes(Assertion a) {
    final v = a.value;
    if (v.isEmpty) {
      return '';
    }
    return [
      for (final h in v.split(','))
        _hex(int.parse(h.trim().replaceFirst('0x', ''), radix: 16)),
    ].join(',');
  }

  List<int> _pair(Assertion a) {
    final m = RegExp(r'(\d+)\s*,\s*(\d+)').firstMatch(a.what)!;
    return [int.parse(m[1]!), int.parse(m[2]!)];
  }

  List<int> _rect(Assertion a) {
    final m = RegExp(r'(\d+),(\d+),(\d+),(\d+)').firstMatch(a.what)!;
    return [for (var i = 1; i <= 4; i++) int.parse(m[i]!)];
  }

  // ---- screen

  String _runes(String text) => text.runes.map(_hex).join(',');

  /// libvterm's vterm_screen_get_chars: blank cells inside a row are spaces,
  /// the blanks at its end are not there, rows are joined by a newline.
  String _rectText(Scene sc, int r0, int c0, int r1, int c1) {
    final b = StringBuffer();
    for (var r = r0; r < r1; r++) {
      final cells = screenCells(sc, r);
      var pad = 0;
      for (var x = c0; x < c1 && x < cells.length; x++) {
        final c = cells[x];
        if (c.cont) {
          continue;
        }
        if (c.text == ' ' || c.text.isEmpty) {
          pad++;
        } else {
          b
            ..write(' ' * pad)
            ..write(c.text);
          pad = 0;
        }
      }
      if (r < r1 - 1) {
        b.write('\n');
      }
    }
    return b.toString();
  }

  bool _isEol(Scene sc, int row, int col) {
    final cells = screenCells(sc, row);
    for (var x = col; x < cells.length; x++) {
      if (cells[x].text != ' ' && !cells[x].cont) {
        return false;
      }
    }
    return true;
  }

  void _cell(Assertion a, Scene sc) {
    final p = _pair(a);
    final cell = screenCells(sc, p[0])[p[1]];
    final chars = cell.cont
        ? ''
        : cell.text == ' '
        ? ''
        : cell.text.runes.map((r) => '0x${r.toRadixString(16)}').join(',');
    final attrs = StringBuffer();
    if (cell.attrs & Attr.bold != 0) {
      attrs.write('B');
    }
    final ul = (cell.attrs & Attr.underlineMask) >> 3;
    if (ul != 0) {
      attrs.write('U${ul > 3 ? 1 : ul}');
    }
    if (cell.attrs & Attr.italic != 0) {
      attrs.write('I');
    }
    if (cell.attrs & Attr.blink != 0) {
      attrs.write('K');
    }
    if (cell.attrs & Attr.reverse != 0) {
      attrs.write('R');
    }
    final got = '{$chars} width=${cell.wide ? 2 : 1} attrs={$attrs}';
    final m = RegExp(r'^(\{[^}]*\} width=\d attrs=\{[^}]*\})(.*)$')
        .firstMatch(a.value)!;
    final fg = RegExp(r'fg=rgb\((\d+),(\d+),(\d+)\)').firstMatch(a.value)!;
    final bg = RegExp(r'bg=rgb\((\d+),(\d+),(\d+)\)').firstMatch(a.value)!;
    final rest = m[2]!;
    final extras = rest.replaceAll(RegExp(r'[fb]g=rgb\([^)]*\)'), '').trim();
    block.checked++;
    if (got != m[1]) {
      block.failures.add(
        'line ${a.number}, ?${a.what}: got $got, expected ${m[1]}',
      );
    }
    if (extras.isNotEmpty) {
      block.failures.add(
        'line ${a.number}, ?${a.what}: expected the line attributes '
        '"$extras", twk_term has none',
      );
    }
    final wantFg = [for (var i = 1; i <= 3; i++) int.parse(fg[i]!)];
    final wantBg = [for (var i = 1; i <= 3; i++) int.parse(bg[i]!)];
    if (!_colorIs(cell.fg, wantFg, defaults: const [240, 240, 240])) {
      block.failures.add(
        'line ${a.number}, ?${a.what}: foreground ${_cv(cell.fg)}, '
        'expected rgb(${wantFg.join(',')})',
      );
    }
    if (!_colorIs(cell.bg, wantBg, defaults: const [0, 0, 0])) {
      block.failures.add(
        'line ${a.number}, ?${a.what}: background ${_cv(cell.bg)}, '
        'expected rgb(${wantBg.join(',')})',
      );
    }
  }

  void _lineinfo(Assertion a, Scene sc) {
    final row = int.parse(a.what.split(' ')[1]);
    final cont = row > 0 && screenWrapped(sc, row - 1);
    final got = [if (cont) 'cont'].join(' ');
    final want = a.value
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .join(' ');
    _eq(a, got, want, 'lineinfo');
  }

  // ---- pen, read as the program can: by DECRQSS

  void _pen(Assertion a, Scene sc) {
    final what = a.what.split(' ')[1];
    if (what == 'font' || what == 'small' || what == 'baseline') {
      block.skipped.add(
        'line ${a.number}: ?pen $what (not an SGR twk_term keeps)',
      );
      return;
    }
    final pen = _readPen(sc);
    final String got;
    switch (what) {
      case 'bold':
        got = pen.bold ? 'on' : 'off';
      case 'italic':
        got = pen.italic ? 'on' : 'off';
      case 'blink':
        got = pen.blink ? 'on' : 'off';
      case 'reverse':
        got = pen.reverse ? 'on' : 'off';
      case 'underline':
        got = '${pen.underline}';
      case 'foreground':
        got = pen.fg(fg: true);
      case 'background':
        got = pen.fg(fg: false);
      default:
        block.skipped.add('line ${a.number}: ?pen $what');
        return;
    }
    _eq(a, got, a.value, 'pen $what');
  }

  _Pen _readPen(Scene sc) {
    sc.takeSent();
    sc.t.feed(utf8.encode('\x1bP\$qm\x1b\\'));
    final reply = sc.takeSent();
    final m = RegExp(r'\x1bP1\$r([0-9;:]*)m\x1b\\').firstMatch(reply);
    if (m == null) {
      throw FormatException('DECRQSS SGR answered ${_q(reply)}');
    }
    return _Pen.parse(m[1]!);
  }

  static String _hex(int v) => '0x${v.toRadixString(16)}';

  static String _cv(int v) => '0x${v.toRadixString(16)}';

  static String _q(String s) => jsonEncode(s);
}

/// Whether a cell color [v] (as `Color.value`) is what libvterm's [want] RGB
/// is: the default ([defaults]), an ANSI entry in libvterm's palette, or the
/// same RGB.
bool _colorIs(int v, List<int> want, {required List<int> defaults}) {
  if (v == defaultValue) {
    return _listEq(want, defaults);
  }
  for (var i = 0; i < 16; i++) {
    if (v == indexedValue(i)) {
      return _listEq(want, _ansi[i]);
    }
  }
  for (final n in [for (var i = 16; i < 256; i++) i]) {
    if (v == indexedValue(n)) {
      return _listEq(want, _cube(n));
    }
  }
  return v == rgbValue(want[0], want[1], want[2]);
}

bool _listEq(List<int> a, List<int> b) =>
    a[0] == b[0] && a[1] == b[1] && a[2] == b[2];

const _ansi = <List<int>>[
  [0, 0, 0],
  [224, 0, 0],
  [0, 224, 0],
  [224, 224, 0],
  [0, 0, 224],
  [224, 0, 224],
  [0, 224, 224],
  [224, 224, 224],
  [128, 128, 128],
  [255, 64, 64],
  [64, 255, 64],
  [255, 255, 64],
  [64, 64, 255],
  [255, 64, 255],
  [64, 255, 255],
  [255, 255, 255],
];

const _ramp6 = [0x00, 0x33, 0x66, 0x99, 0xCC, 0xFF];
const _ramp24 = [
  0x00, 0x0B, 0x16, 0x21, 0x2C, 0x37, 0x42, 0x4D, 0x58, 0x63, 0x6E, 0x79, //
  0x85, 0x90, 0x9B, 0xA6, 0xB1, 0xBC, 0xC7, 0xD2, 0xDD, 0xE8, 0xF3, 0xFF,
];

List<int> _cube(int n) {
  if (n < 232) {
    final i = n - 16;
    return [_ramp6[i ~/ 36 % 6], _ramp6[i ~/ 6 % 6], _ramp6[i % 6]];
  }
  final g = _ramp24[n - 232];
  return [g, g, g];
}

/// The pen as DECRQSS tells it.
final class _Pen {
  _Pen(
    this.bold,
    this.italic,
    this.blink,
    this.reverse,
    this.underline,
    this._fg,
    this._bg,
  );

  factory _Pen.parse(String sgr) {
    var bold = false;
    var italic = false;
    var blink = false;
    var reverse = false;
    var underline = 0;
    var fg = 'rgb(240,240,240,is_default_fg)';
    var bg = 'rgb(0,0,0,is_default_bg)';
    final ps = sgr.split(';');
    for (var i = 0; i < ps.length; i++) {
      final parts = ps[i].split(':');
      final p = int.tryParse(parts.first) ?? 0;
      switch (p) {
        case 0:
          break;
        case 1:
          bold = true;
        case 3:
          italic = true;
        case 4:
          underline = parts.length > 1 ? int.parse(parts[1]).clamp(0, 3) : 1;
        case 21:
          underline = 2;
        case 5:
          blink = true;
        case 7:
          reverse = true;
        case >= 30 && <= 37:
          fg = 'idx(${p - 30})';
        case >= 90 && <= 97:
          fg = 'idx(${p - 90 + 8})';
        case >= 40 && <= 47:
          bg = 'idx(${p - 40})';
        case >= 100 && <= 107:
          bg = 'idx(${p - 100 + 8})';
        case 38 || 48:
          String c;
          if (parts.length > 1) {
            c = parts[1] == '5'
                ? 'idx(${parts[2]})'
                : 'rgb(${parts.sublist(parts.length - 3).join(',')})';
          } else if (ps[i + 1] == '5') {
            c = 'idx(${ps[i + 2]})';
            i += 2;
          } else {
            c = 'rgb(${ps[i + 2]},${ps[i + 3]},${ps[i + 4]})';
            i += 4;
          }
          if (p == 38) {
            fg = c;
          } else {
            bg = c;
          }
        default:
          break;
      }
    }
    return _Pen(bold, italic, blink, reverse, underline, fg, bg);
  }

  final bool bold;
  final bool italic;
  final bool blink;
  final bool reverse;
  final int underline;
  final String _fg;
  final String _bg;

  String fg({required bool fg}) => fg ? _fg : _bg;
}
