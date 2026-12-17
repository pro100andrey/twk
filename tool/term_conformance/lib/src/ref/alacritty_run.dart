/// Alacritty's ref tests run against twk_term: each case's recording fed to an
/// emulator of the recorded size and its grid compared with Alacritty's.
library;

import 'dart:io';

import 'package:twk_core/twk_core.dart' show Attr;

import '../scene.dart';
import 'alacritty_convert.dart';
import 'cells.dart';
import 'ref_paths.dart';

/// What differed in a cell or a row.
enum Kind {
  /// The characters.
  text,

  /// The foreground color.
  fg,

  /// The background color.
  bg,

  /// The underline color.
  ul,

  /// Attributes (bold, underline style, reverse and the rest).
  attrs,

  /// The hyperlink.
  link,

  /// The row ended wrapped in one and not the other.
  wrap,

  /// The rows of history, or their number.
  history,

  /// The grid's size.
  size,
}

/// One difference, [row] counted from the first row of history.
final class Diff {
  /// A difference.
  const Diff(this.kind, this.row, this.col, this.message);

  /// What differed.
  final Kind kind;

  /// The row.
  final int row;

  /// The column, -1 for a row's.
  final int col;

  /// Expected and actual, in a line.
  final String message;

  @override
  String toString() => '[$row][$col] ${kind.name}: $message';
}

/// The result of one case.
final class CaseResult {
  /// The result of [name].
  const CaseResult(this.name, this.cells, this.diffs);

  /// The case's name.
  final String name;

  /// How many cells were compared.
  final int cells;

  /// Every difference found.
  final List<Diff> diffs;

  /// The kinds of difference found.
  Set<Kind> get kinds => {for (final d in diffs) d.kind};

  /// Whether there was none.
  bool get ok => diffs.isEmpty;
}

/// The names of the imported cases, sorted.
List<String> alacrittyCases() => [
  for (final f in Directory('${refRoot()}/alacritty').listSync())
    if (f.path.endsWith('.rec')) f.uri.pathSegments.last.split('.').first,
]..sort();

/// Runs the case [name]; [mutate] changes the recording first, which a test
/// uses to see that a changed program is found out.
CaseResult runAlacritty(String name, {List<int> Function(List<int>)? mutate}) {
  final dir = '${refRoot()}/alacritty';
  final grid = RefGrid.decode(File('$dir/$name.grid').readAsStringSync());
  final recorded = File('$dir/$name.rec').readAsBytesSync();
  final rec = mutate == null ? recorded : mutate(recorded);
  final s = Scene(width: grid.cols, height: grid.lines, strict: false);
  s.t
    ..scrollbackLimit = grid.limit
    ..feed(rec);
  final diffs = <Diff>[];
  var cells = 0;

  // Alacritty's grid holds as many rows of history as its limit, the oldest
  // blank while the history is shorter: the rows are matched from the screen
  // up, and the blank ones left over must be blank.
  final have = s.t.alternateScreen ? 0 : scrollbackLength(s);
  if (have > grid.history) {
    diffs.add(
      Diff(
        Kind.history,
        0,
        -1,
        'history rows: at most ${grid.history}, got $have',
      ),
    );
  }
  final blanks = grid.history - have;
  for (var r = 0; r < grid.rows.length; r++) {
    final expected = grid.rows[r];
    final List<Cell> actual;
    final bool wrapped;
    if (r < blanks) {
      for (final run in expected) {
        if (run.c != ' ' || run.fg != 'd' || run.bg != 'd' || run.flags != '') {
          diffs.add(
            Diff(Kind.history, r, -1, 'a row the history lacks is not blank'),
          );
          break;
        }
      }
      continue;
    } else if (r < grid.history) {
      actual = scrollbackCells(s, r - blanks);
      wrapped = scrollbackWrapped(s, r - blanks);
    } else {
      actual = screenCells(s, r - grid.history);
      wrapped = screenWrapped(s, r - grid.history);
    }
    var x = 0;
    var expectWrapped = false;
    for (final run in expected) {
      for (var i = 0; i < run.n; i++, x++) {
        if (x >= actual.length) {
          break;
        }
        cells++;
        _compare(diffs, r, x, run, actual[x]);
        expectWrapped = run.flags.contains('WRAPLINE');
      }
    }
    if (expectWrapped != wrapped) {
      diffs.add(
        Diff(
          Kind.wrap,
          r,
          -1,
          'wrapped: expected $expectWrapped, got $wrapped',
        ),
      );
    }
  }
  return CaseResult(name, cells, diffs);
}

int _color(String c) {
  if (c == 'd') {
    return defaultValue;
  }
  if (c.startsWith('i')) {
    return indexedValue(int.parse(c.substring(1)));
  }
  final v = int.parse(c.substring(1), radix: 16);
  return rgbValue(v >> 16, (v >> 8) & 255, v & 255);
}

const _flagAttrs = <String, int>{
  'BOLD': Attr.bold,
  'DIM': Attr.dim,
  'ITALIC': Attr.italic,
  'UNDERLINE': Attr.underline,
  'DOUBLE_UNDERLINE': Attr.doubleUnderline,
  'UNDERCURL': Attr.curlyUnderline,
  'DOTTED_UNDERLINE': Attr.dottedUnderline,
  'DASHED_UNDERLINE': Attr.dashedUnderline,
  'INVERSE': Attr.reverse,
  'HIDDEN': Attr.hidden,
  'STRIKEOUT': Attr.strike,
};

void _compare(List<Diff> out, int r, int x, RefRun e, Cell a) {
  final flags = e.flags.isEmpty ? const <String>[] : e.flags.split(' | ');
  final spacer = flags.contains('WIDE_CHAR_SPACER');
  final lead = flags.contains('LEADING_WIDE_CHAR_SPACER');
  // A cell a tab moved over holds a tab, to be copied out as one.
  final c = e.c == '\t' ? ' ' : e.c;
  var want = spacer ? '' : c + (e.zerowidth ?? '');
  if (lead) {
    want = ' ';
  }
  if (a.text != want) {
    out.add(Diff(Kind.text, r, x, 'expected ${_q(want)}, got ${_q(a.text)}'));
  }
  if (_color(e.fg) != a.fg) {
    out.add(Diff(Kind.fg, r, x, 'expected ${e.fg}, got ${_name(a.fg)}'));
  }
  if (_color(e.bg) != a.bg) {
    out.add(Diff(Kind.bg, r, x, 'expected ${e.bg}, got ${_name(a.bg)}'));
  }
  final ul = e.ul == null ? defaultValue : _color(e.ul!);
  if (ul != a.ul) {
    out.add(Diff(Kind.ul, r, x, 'expected ${e.ul}, got ${_name(a.ul)}'));
  }
  var attrs = 0;
  for (final f in flags) {
    attrs |= _flagAttrs[f] ?? 0;
  }
  if (attrs != a.attrs) {
    out.add(Diff(Kind.attrs, r, x, 'expected $attrs, got ${a.attrs}'));
  }
  if (e.link != a.link) {
    out.add(Diff(Kind.link, r, x, 'expected ${e.link}, got ${a.link}'));
  }
}

String _q(String s) => "'${s.replaceAll('\n', r'\n')}'";

String _name(int v) => 'value 0x${v.toRadixString(16)}';
