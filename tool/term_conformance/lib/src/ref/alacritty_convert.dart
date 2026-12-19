/// Alacritty's ref test cases (`alacritty_terminal/tests/ref/<name>/`) as
/// this package keeps them: the recording as is, the expected grid in a
/// compact line-per-row form instead of serde's one cell per object.
library;

import 'dart:convert';

/// What a converted grid holds: [cols], [lines] (the screen's), [history] rows
/// before the screen's, the [limit] of history the case was recorded with and
/// [rows], top (the oldest history row) to bottom.
final class RefGrid {
  /// A grid.
  const RefGrid(this.cols, this.lines, this.history, this.limit, this.rows);

  /// Reads what [encodeGrid] wrote.
  factory RefGrid.decode(String text) {
    final ls = const LineSplitter().convert(text);
    final head = jsonDecode(ls.first) as Map<String, Object?>;
    return RefGrid(
      head['cols']! as int,
      head['lines']! as int,
      head['history']! as int,
      head['limit']! as int,
      [
        for (final l in ls.skip(1))
          [
            for (final r in jsonDecode(l) as List<Object?>)
              RefRun.fromJson(r! as List<Object?>),
          ],
      ],
    );
  }

  /// Columns.
  final int cols;

  /// The screen's rows.
  final int lines;

  /// The rows of history above the screen.
  final int history;

  /// The history limit the case ran with.
  final int limit;

  /// All rows, history first, each as runs of equal cells.
  final List<List<RefRun>> rows;
}

/// [n] equal cells in a row: the character [c] (a blank is a space), colors
/// as `d` (default), `i12` (palette) or `#rrggbb`, Alacritty's [flags]
/// (`BOLD|UNDERLINE`), the [zerowidth] characters after [c], the underline
/// color [ul] and the hyperlink target [link], the last three null when there
/// is none.
final class RefRun {
  /// A run.
  const RefRun(
    this.n,
    this.c,
    this.fg,
    this.bg,
    this.flags,
    this.zerowidth,
    this.ul,
    this.link,
  );

  /// Reads a run written by [toJson].
  factory RefRun.fromJson(List<Object?> j) => RefRun(
    j[0]! as int,
    j[1]! as String,
    j[2]! as String,
    j[3]! as String,
    j[4]! as String,
    j.length > 5 ? j[5] as String? : null,
    j.length > 6 ? j[6] as String? : null,
    j.length > 7 ? j[7] as String? : null,
  );

  /// How many cells.
  final int n;

  /// The character.
  final String c;

  /// Foreground.
  final String fg;

  /// Background.
  final String bg;

  /// Flags, `|` apart, empty for none.
  final String flags;

  /// Characters of zero width after [c].
  final String? zerowidth;

  /// Underline color.
  final String? ul;

  /// Hyperlink target.
  final String? link;

  /// The JSON array it is written as, the tail left out where null.
  List<Object?> toJson() {
    final tail = [zerowidth, ul, link];
    while (tail.isNotEmpty && tail.last == null) {
      tail.removeLast();
    }
    return [n, c, fg, bg, flags, ...tail];
  }
}

String _color(Object? c, {required bool fg}) {
  if (c == null) {
    return 'd';
  }
  if (c is Map<String, Object?>) {
    if (c.containsKey('Indexed')) {
      return 'i${c['Indexed']}';
    }
    if (c.containsKey('Spec')) {
      final s = c['Spec']! as Map<String, Object?>;
      String h(Object? v) => (v! as int).toRadixString(16).padLeft(2, '0');
      return '#${h(s['r'])}${h(s['g'])}${h(s['b'])}';
    }
    if (c.containsKey('Named')) {
      return _named(c['Named']! as String);
    }
  }
  throw FormatException('unknown color $c');
}

const _ansi = [
  'Black',
  'Red',
  'Green',
  'Yellow',
  'Blue',
  'Magenta',
  'Cyan',
  'White',
];

String _named(String name) {
  for (var i = 0; i < 8; i++) {
    if (name == _ansi[i] || name == 'Dim${_ansi[i]}') {
      return 'i$i';
    }
    if (name == 'Bright${_ansi[i]}') {
      return 'i${i + 8}';
    }
  }
  // Foreground, Background, Cursor, BrightForeground, DimForeground
  return 'd';
}

/// Alacritty's serialized grid ([gridJson], `grid.json`) with the screen's
/// [lines] and [cols] and the history [limit] it ran with, in the form
/// [RefGrid] reads. The grid's rows are stored bottom to top.
String encodeGrid(
  String gridJson, {
  required int cols,
  required int lines,
  required int limit,
}) {
  final g = jsonDecode(gridJson) as Map<String, Object?>;
  final raw = g['raw']! as Map<String, Object?>;
  if (raw['zero'] != 0) {
    throw const FormatException('a grid whose ring is rotated');
  }
  final inner = (raw['inner']! as List<Object?>).reversed.toList();
  final out = StringBuffer(
    jsonEncode({
      'cols': cols,
      'lines': lines,
      'history': inner.length - lines,
      'limit': limit,
    }),
  )..write('\n');
  for (final r in inner) {
    final cells = (r! as Map<String, Object?>)['inner']! as List<Object?>;
    final runs = <RefRun>[];
    for (final cell in cells) {
      final c = cell! as Map<String, Object?>;
      final extra = c['extra'] as Map<String, Object?>?;
      final zw = ((extra?['zerowidth'] as List<Object?>?) ?? const []).join();
      final link = extra?['hyperlink'] as Map<String, Object?>?;
      final run = RefRun(
        1,
        c['c']! as String,
        _color(c['fg'], fg: true),
        _color(c['bg'], fg: false),
        c['flags']! as String,
        zw.isEmpty ? null : zw,
        extra?['underline_color'] == null
            ? null
            : _color(extra!['underline_color'], fg: true),
        link == null
            ? null
            : ((link['inner']! as Map<String, Object?>)['uri']! as String),
      );
      if (runs.isNotEmpty && _same(runs.last, run)) {
        final l = runs.removeLast();
        runs.add(
          RefRun(l.n + 1, l.c, l.fg, l.bg, l.flags, l.zerowidth, l.ul, l.link),
        );
      } else {
        runs.add(run);
      }
    }
    out
      ..write(jsonEncode([for (final r in runs) r.toJson()]))
      ..write('\n');
  }
  return out.toString();
}

bool _same(RefRun a, RefRun b) =>
    a.c == b.c &&
    a.fg == b.fg &&
    a.bg == b.bg &&
    a.flags == b.flags &&
    a.zerowidth == b.zerowidth &&
    a.ul == b.ul &&
    a.link == b.link;
