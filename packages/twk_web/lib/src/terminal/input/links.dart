/// Links in the cells: OSC 8 hyperlinks the program wrote and the URLs and
/// `file:line:col` places found in plain output (`dart analyze`, a failed
/// test, a stack trace), as runs of cells that follow soft wraps.
///
/// Plain VM code over the emulator, like the selection: the pointer asks it
/// what is under a cell and draws the run it answers with.
library;

import 'package:twk_core/twk_core.dart' show StyleId, kCont, kGlyphMask;
import 'package:twk_term/emulator.dart';

import 'selection.dart';

/// Where a link came from.
enum LinkKind {
  /// An OSC 8 hyperlink of the program's.
  osc8,

  /// A web URL found in the text.
  url,

  /// A file, with a line and a column, found in the text.
  file,
}

/// What a link opens.
final class LinkTarget {
  /// A target of [kind] whose text is [text].
  const LinkTarget({
    required this.kind,
    required this.text,
    this.uri,
    this.path,
    this.line,
    this.column,
  });

  /// Where it came from.
  final LinkKind kind;

  /// The cells' text it covers.
  final String text;

  /// The URI to open: the hyperlink's, the URL, or for a file an absolute
  /// one as a `file:` URI with a `#L<line>C<column>` fragment (the form the
  /// extension's `fileLinkOf` reads). Null for a file named relative to the
  /// program's directory, or as `package:`: the host resolves [path].
  final String? uri;

  /// The file as written, for [LinkKind.file].
  final String? path;

  /// The line, 1-based, for [LinkKind.file].
  final int? line;

  /// The column, 1-based, for [LinkKind.file]; 1 where the text has none.
  final int? column;

  @override
  bool operator ==(Object other) =>
      other is LinkTarget &&
      other.kind == kind &&
      other.text == text &&
      other.uri == uri &&
      other.path == path &&
      other.line == line &&
      other.column == column;

  @override
  int get hashCode => Object.hash(kind, text, uri, path, line, column);

  @override
  String toString() => 'LinkTarget($kind, $text)';
}

/// A link's cells, from `start` to `end` inclusive in the absolute rows, and
/// what it opens.
typedef LinkRun = ({CellPos start, CellPos end, LinkTarget target});

/// Finds the link under a cell.
final class LinkFinder {
  /// A finder over [emulator]'s lines; [plainText] says whether the URLs and
  /// files of plain output are links.
  LinkFinder(this.emulator, {this.plainText = true});

  /// The lines searched.
  final TerminalEmulator emulator;

  /// Whether plain text is searched for links (OSC 8 always is).
  bool plainText;

  /// The longest logical line, in cells, searched for plain-text links.
  static const maxLogicalCells = 4096;

  /// The link at absolute [row], [col]: the OSC 8 one if the cell has it,
  /// else a plain-text one; null for none.
  LinkRun? at(int row, int col) {
    final line = emulator.lineAtAbsolute(row);
    if (line == null || col < 0 || col >= line.width) {
      return null;
    }
    final id = _linkId(line, col);
    if (id != 0) {
      return _osc8(row, col, id);
    }
    return plainText ? _plain(row, col) : null;
  }

  int _linkId(TerminalLine line, int col) =>
      emulator.styles.linkIdOf(StyleId(line.words[col] >>> 32));

  // ---------------------------------------------------------------- OSC 8 --

  LinkRun _osc8(int row, int col, int id) {
    var sr = row;
    var sc = col;
    while (true) {
      final p = _prev(sr, sc);
      if (p == null) {
        break;
      }
      final l = emulator.lineAtAbsolute(p.row);
      if (l == null || _linkId(l, p.col) != id) {
        break;
      }
      sr = p.row;
      sc = p.col;
    }
    var er = row;
    var ec = col;
    while (true) {
      final n = _next(er, ec);
      if (n == null) {
        break;
      }
      final l = emulator.lineAtAbsolute(n.row);
      if (l == null || _linkId(l, n.col) != id) {
        break;
      }
      er = n.row;
      ec = n.col;
    }
    final uri = emulator.styles.linkUri(id);
    final text = StringBuffer();
    for (var r = sr; r <= er; r++) {
      final l = emulator.lineAtAbsolute(r)!;
      final a = r == sr ? sc : 0;
      final b = r == er ? ec : l.width - 1;
      text.write(_text(l, a, b));
    }
    return (
      start: (row: sr, col: sc),
      end: (row: er, col: ec),
      target: LinkTarget(kind: LinkKind.osc8, text: text.toString(), uri: uri),
    );
  }

  // the cell before, across a soft wrap; null at the start of the text
  CellPos? _prev(int row, int col) {
    if (col > 0) {
      return (row: row, col: col - 1);
    }
    final above = emulator.lineAtAbsolute(row - 1);
    if (above == null || !above.wrapped) {
      return null;
    }
    return (row: row - 1, col: above.width - 1);
  }

  CellPos? _next(int row, int col) {
    final line = emulator.lineAtAbsolute(row);
    if (line == null) {
      return null;
    }
    if (col + 1 < line.width) {
      return (row: row, col: col + 1);
    }
    if (!line.wrapped || emulator.lineAtAbsolute(row + 1) == null) {
      return null;
    }
    return (row: row + 1, col: 0);
  }

  String _text(TerminalLine line, int from, int to) {
    final b = StringBuffer();
    for (var x = from; x <= to && x < line.width; x++) {
      final w = line.words[x];
      if ((w & kCont) != 0) {
        continue;
      }
      b.write(_blank(w) ? ' ' : emulator.glyphs.stringOf(w));
    }
    return b.toString();
  }

  static bool _blank(int word) {
    final g = word & kGlyphMask;
    return g == 0 || g == 0x20;
  }

  // ----------------------------------------------------------- plain text --

  LinkRun? _plain(int row, int col) {
    var top = row;
    while (emulator.lineAtAbsolute(top - 1)?.wrapped ?? false) {
      top--;
    }
    // the logical line: its text, and for each UTF-16 unit the cells of its
    // glyph
    final text = StringBuffer();
    final rows = <int>[];
    final starts = <int>[];
    final ends = <int>[];
    var at = -1;
    var cells = 0;
    for (var r = top; ; r++) {
      final line = emulator.lineAtAbsolute(r);
      if (line == null) {
        break;
      }
      cells += line.width;
      if (cells > maxLogicalCells) {
        return null;
      }
      var x = 0;
      while (x < line.width) {
        final w = line.words[x];
        var e = x;
        while (e + 1 < line.width && (line.words[e + 1] & kCont) != 0) {
          e++;
        }
        final s = _blank(w) ? ' ' : emulator.glyphs.stringOf(w);
        if (r == row && col >= x && col <= e) {
          at = text.length;
        }
        for (var i = 0; i < s.length; i++) {
          rows.add(r);
          starts.add(x);
          ends.add(e);
        }
        text.write(s);
        x = e + 1;
      }
      if (!line.wrapped) {
        break;
      }
    }
    if (at < 0) {
      return null;
    }
    final s = text.toString();
    if (at >= s.length || s.codeUnitAt(at) == 0x20) {
      return null;
    }
    final hit = findLinkIn(s, at);
    if (hit == null) {
      return null;
    }
    final (from, to, target) = hit;
    return (
      start: (row: rows[from], col: starts[from]),
      end: (row: rows[to - 1], col: ends[to - 1]),
      target: target,
    );
  }

  /// The spans of the viewport of [rows] rows (the absolute row [topRow] at
  /// its top) that [run] covers.
  static List<CellSpan> spans(
    LinkRun run,
    int topRow,
    int rows,
    int columns,
  ) {
    final out = <CellSpan>[];
    for (var y = 0; y < rows; y++) {
      final r = topRow + y;
      if (r < run.start.row || r > run.end.row) {
        continue;
      }
      final x0 = r == run.start.row ? run.start.col : 0;
      var x1 = r == run.end.row ? run.end.col + 1 : columns;
      x1 = x1 > columns ? columns : x1;
      if (x0 < x1) {
        out.add((y: y, x0: x0, x1: x1));
      }
    }
    return out;
  }
}

// ------------------------------------------------------------ the providers --

const _name = r'''[^\s:()<>"'`,;|\[\]{}\\/]''';

// file:///abs/path[:line[:col]]
final _fileUri = RegExp(
  r'''file:///[^\s:()<>"'`,;|]*(?::(\d+)(?::(\d+))?)?''',
);

final _url = RegExp(r'''(?:https?|ftp)://[^\s<>"'`\x00-\x1f]+''');

// a path with an extension, then ":line[:col]" or " line:col"
final _path = RegExp(
  r'(?<![\w/.\-@~:])'
  r'((?:[A-Za-z]:[\\/]|~/|/)?(?:package:)?(?:'
  '$_name+'
  r'[\\/])*'
  '$_name+'
  r'\.[A-Za-z0-9]+)'
  r'(?::(\d+)(?::(\d+))?|\s(\d+):(\d+)(?![\w:]))',
);

/// The link in [text] that covers the UTF-16 index [at]: its start, end
/// (exclusive) and what it opens; null for none.
///
/// What the plain-text providers know: `file:` URIs, web URLs, and paths with
/// a line (`lib/a.dart:3:5`, `package:a/b.dart:3:5`, `/abs/x.js:10:5`,
/// `test/a_test.dart 12:5`).
(int, int, LinkTarget)? findLinkIn(String text, int at) {
  for (final m in _fileUri.allMatches(text)) {
    if (m.start > at) {
      break;
    }
    if (at < m.end) {
      final raw = text.substring(m.start, m.end);
      // a number too long for an int is no position
      final line = int.tryParse(m[1] ?? '') ?? 1;
      final col = int.tryParse(m[2] ?? '') ?? 1;
      final uriEnd = m[1] == null ? m.end : m.start + raw.indexOf(':${m[1]}');
      final base = text.substring(m.start, uriEnd);
      final path = _decode(base.substring('file://'.length));
      return (
        m.start,
        m.end,
        LinkTarget(
          kind: LinkKind.file,
          text: raw,
          uri: '$base#L${line}C$col',
          path: path,
          line: line,
          column: col,
        ),
      );
    }
  }
  for (final m in _url.allMatches(text)) {
    if (m.start > at) {
      break;
    }
    final end = m.start + _trimUrl(m[0]!);
    if (at < end) {
      final url = text.substring(m.start, end);
      if (url.length <= '://'.length + 5 && !url.contains('.')) {
        // "http://" alone
        return null;
      }
      return (
        m.start,
        end,
        LinkTarget(kind: LinkKind.url, text: url, uri: url),
      );
    }
  }
  for (final m in _path.allMatches(text)) {
    if (m.start > at) {
      break;
    }
    if (at < m.end) {
      final path = m[1]!;
      final line = int.tryParse(m[2] ?? m[4]!);
      if (line == null) {
        // a line too long for an int: not a position, not a link
        continue;
      }
      final col = int.tryParse(m[3] ?? m[5] ?? '1') ?? 1;
      return (
        m.start,
        m.end,
        LinkTarget(
          kind: LinkKind.file,
          text: m[0]!,
          uri: _absoluteUri(path, line, col),
          path: path,
          line: line,
          column: col,
        ),
      );
    }
  }
  return null;
}

String _decode(String path) {
  try {
    return Uri.decodeComponent(path);
  } on FormatException {
    return path;
  }
}

String? _absoluteUri(String path, int line, int col) {
  final frag = '#L${line}C$col';
  if (path.startsWith('/')) {
    return Uri(scheme: 'file', host: '', path: path).toString() + frag;
  }
  if (RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path)) {
    return Uri(
          scheme: 'file',
          host: '',
          path: '/${path.replaceAll(RegExp(r'\\'), '/')}',
        ).toString() +
        frag;
  }
  return null;
}

// how many characters of [url] are the link: closing brackets that have no
// opener inside it and sentence punctuation are not
int _trimUrl(String url) {
  var end = url.length;
  while (end > 0) {
    final c = url[end - 1];
    if ('.,;:!?\'"'.contains(c)) {
      end--;
      continue;
    }
    final open = switch (c) {
      ')' => '(',
      ']' => '[',
      '}' => '{',
      '>' => '<',
      _ => null,
    };
    if (open != null) {
      final inside = url.substring(0, end - 1);
      final opens = open.allMatches(inside).length;
      final closes = c.allMatches(inside).length;
      if (opens <= closes) {
        end--;
        continue;
      }
    }
    break;
  }
  return end;
}
