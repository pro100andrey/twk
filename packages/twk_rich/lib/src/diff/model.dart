/// What a diff is made of: [Diff], its [FileDiff]s, their [DiffHunk]s and
/// [DiffLine]s; read from a unified diff ([Diff.parse]) or found between
/// two texts ([Diff.between]).
///
/// @docImport 'package:twk/twk.dart';
/// @docImport 'diff_view.dart';
library;

import 'dart:convert' show utf8;
import 'dart:math' as math;

import '../source/source_document.dart';
import 'diff_index.dart';
import 'histogram.dart';

/// What a line of a diff does.
enum DiffLineKind {
  /// A line both sides have, shown around the changes.
  context,

  /// A line the old side has and the new one does not.
  removed,

  /// A line the new side has and the old one does not.
  added,
}

/// A line of a [DiffHunk]: [text] of [kind], and its numbers on the sides
/// that have it.
final class DiffLine {
  /// A line of [kind] holding [text], numbered [oldNumber] in the old
  /// file and [newNumber] in the new, each null on a side without it.
  const DiffLine(this.kind, this.text, {this.oldNumber, this.newNumber});

  /// Whether both sides have the line, the old side only or the new side
  /// only.
  final DiffLineKind kind;

  /// The line, without its line break.
  final String text;

  /// The number of the line in the old file, from 1; null for an added
  /// line.
  final int? oldNumber;

  /// The number of the line in the new file, from 1; null for a removed
  /// line.
  final int? newNumber;

  @override
  bool operator ==(Object other) =>
      other is DiffLine &&
      other.kind == kind &&
      other.text == text &&
      other.oldNumber == oldNumber &&
      other.newNumber == newNumber;

  @override
  int get hashCode => Object.hash(kind, text, oldNumber, newNumber);

  @override
  String toString() =>
      'DiffLine(${kind.name}, $oldNumber, $newNumber, "$text")';
}

/// A run of changed lines and the [DiffLineKind.context] around them, as
/// a unified diff's `@@ -oldStart,oldCount +newStart,newCount @@ section`
/// heads it.
final class DiffHunk {
  /// A hunk of [lines] from line [oldStart] of the old file and
  /// [newStart] of the new, [oldCount] and [newCount] of them, in
  /// [section], none by default.
  const DiffHunk({
    required this.oldStart,
    required this.oldCount,
    required this.newStart,
    required this.newCount,
    required this.lines,
    this.section = '',
  });

  /// The number of the hunk's first line in the old file, or of the line
  /// before it when it has none of that side ([oldCount] 0).
  final int oldStart;

  /// How many lines of the old file it has.
  final int oldCount;

  /// [oldStart] of the new file.
  final int newStart;

  /// [oldCount] of the new file.
  final int newCount;

  /// What the header names after the line numbers, such as the function
  /// the hunk is in; empty for nothing.
  final String section;

  /// The lines of the hunk, context, removed and added, in the order of
  /// the diff.
  final List<DiffLine> lines;
}

/// The changes to a file: its paths, the lines of a diff's header for it,
/// and its [hunks].
final class FileDiff {
  /// The changes to the file at [oldPath] and [newPath]: [hunks] after the
  /// [headers] lines, and the whole of both texts as [oldLines] and
  /// [newLines] where they are known; every list empty, and every path
  /// and text null, by default.
  const FileDiff({
    this.oldPath,
    this.newPath,
    this.headers = const [],
    this.hunks = const [],
    this.oldLines,
    this.newLines,
  });

  /// The path of the old file; null where there was none (a file added)
  /// or the diff does not name one.
  final String? oldPath;

  /// The path of the new file; null where there is none (a file deleted)
  /// or the diff does not name one.
  final String? newPath;

  /// The lines of the diff from the start of the file's part to its first
  /// hunk: `diff --git …`, `index …`, `--- a/…`, `+++ b/…`.
  final List<String> headers;

  /// The hunks, in the order of the file; empty for a file whose part
  /// has none, such as a renamed file with the same content.
  final List<DiffHunk> hunks;

  /// The lines of the old file, all of them, when the diff was found from
  /// it ([Diff.between]); null when only the hunks are known.
  final List<String>? oldLines;

  /// [oldLines] of the new file.
  final List<String>? newLines;

  /// The path that names the file: the new one, or the old one where it
  /// was deleted.
  String? get path => newPath ?? oldPath;
}

/// The changes to one file or more ([files]).
///
/// The changes between two versions of a text, in one hunk:
///
/// ```dart
/// final diff = Diff.between('a\nb\nc\n', 'a\nB\nc\n', path: 'notes.txt');
/// diff.files.single.hunks.single.lines.length; // 4: a, -b, +B, c
/// ```
final class Diff {
  /// The changes to [files].
  const Diff(this.files) : _origin = null;

  const Diff._(this.files, this._origin);

  /// The diff [text] is in unified form, as `diff -u` and `git diff` write
  /// it, of any number of files.
  ///
  /// A file's part starts at a `diff ` line, or at a `--- ` line that a
  /// `+++ ` line follows out of a hunk, unless it is the first of a part a
  /// `diff --git` line started. Its paths are those of its `--- ` and
  /// `+++ ` lines (`/dev/null` none), without the time `diff -u` adds after
  /// a tab, or else of its `rename from` and `rename to` lines or its
  /// `diff --git` line; the `a/` and `b/` that start them are taken off
  /// where both have theirs, as `git diff` writes them. A hunk takes as
  /// many lines of each side as its header counts: an empty line in it is
  /// an empty line of context, and a `\` line (no line break at the end of
  /// the file) is left out. The lines of a part before its first hunk are
  /// its [FileDiff.headers]; the other lines out of hunks are left out.
  ///
  /// The text is read as it is: an escape sequence in it is part of its
  /// line, as in a diff of a file that has them. The colors of
  /// `git diff --color` come off with twk's [stripAnsi] first.
  factory Diff.parse(String text) => Diff._(_parse(_lines(text)), text);

  /// The changes that make [before] into [after] ([diffLines] of their
  /// lines), each run of them a hunk with [context] lines of context
  /// before and after; runs at most 2 × [context] lines apart are one
  /// hunk. The file's [FileDiff.oldLines] and [FileDiff.newLines] are
  /// those of the two texts, and both its paths [path].
  ///
  /// A line break is `\n` or `\r\n`, and one at the end of a text ends its
  /// last line rather than starting another.
  factory Diff.between(
    String before,
    String after, {
    int context = 3,
    String? path,
  }) {
    assert(context >= 0, 'a context of 0 lines or more');
    final old = _lines(before);
    final now = _lines(after);
    final changes = diffLines(old, now);
    final hunks = <DiffHunk>[];
    for (var k = 0; k < changes.length;) {
      var last = k;
      while (last + 1 < changes.length &&
          changes[last + 1].oldStart - changes[last].oldEnd <= 2 * context) {
        last++;
      }
      final first = changes[k];
      final oldFrom = math.max(0, first.oldStart - context);
      final newFrom = first.newStart - (first.oldStart - oldFrom);
      final oldTo = math.min(old.length, changes[last].oldEnd + context);
      final newTo = changes[last].newEnd + (oldTo - changes[last].oldEnd);
      final lines = <DiffLine>[];
      var i = oldFrom;
      var j = newFrom;
      void keep(int to) {
        for (; i < to; i++, j++) {
          lines.add(
            DiffLine(
              DiffLineKind.context,
              old[i],
              oldNumber: i + 1,
              newNumber: j + 1,
            ),
          );
        }
      }

      for (final change in changes.getRange(k, last + 1)) {
        keep(change.oldStart);
        for (; i < change.oldEnd; i++) {
          lines.add(DiffLine(DiffLineKind.removed, old[i], oldNumber: i + 1));
        }
        for (; j < change.newEnd; j++) {
          lines.add(DiffLine(DiffLineKind.added, now[j], newNumber: j + 1));
        }
      }
      keep(oldTo);
      hunks.add(
        DiffHunk(
          oldStart: oldTo > oldFrom ? oldFrom + 1 : oldFrom,
          oldCount: oldTo - oldFrom,
          newStart: newTo > newFrom ? newFrom + 1 : newFrom,
          newCount: newTo - newFrom,
          lines: lines,
        ),
      );
      k = last + 1;
    }
    return Diff._(
      [
        FileDiff(
          oldPath: path,
          newPath: path,
          hunks: hunks,
          oldLines: old,
          newLines: now,
        ),
      ],
      (before, after, context, path),
    );
  }

  // what the diff was read from: a patch's text, or the two texts, the
  // context and the path that [Diff.between] found it between
  final Object? _origin;

  static final _documents = Expando<DiffDocument>();

  /// The diff as a [DiffDocument], made once: read again from the patch
  /// [Diff.parse] read, or found again between the texts [Diff.between]
  /// found it between, and else written as a patch of its hunks. What
  /// [DiffView] shows a diff from.
  DiffDocument get document => _documents[this] ??= _makeDocument();

  DiffDocument _makeDocument() {
    switch (_origin) {
      case final String patch:
        return DiffDocument.parse(SourceDocument.fromString(patch));
      case (
        final String before,
        final String after,
        final int context,
        final String? path,
      ):
        return DiffDocument.between(
          SourceDocument.fromString(before),
          SourceDocument.fromString(after),
          context: context,
          path: path,
        );
    }
    return DiffDocument.parse(SourceDocument.fromString(_patchOf(files)));
  }

  /// The files the diff changes, in the order it names them; empty for a
  /// text that has no diff in it.
  final List<FileDiff> files;
}

/// [files] written as a unified diff: the headers of each file, or its two
/// path lines, then its hunks.
String _patchOf(List<FileDiff> files) {
  final out = StringBuffer();
  for (final file in files) {
    if (file.headers.isNotEmpty) {
      file.headers.forEach(out.writeln);
    } else if (file.path != null) {
      out
        ..writeln('--- ${file.oldPath ?? '/dev/null'}')
        ..writeln('+++ ${file.newPath ?? '/dev/null'}');
    }
    for (final hunk in file.hunks) {
      assert(_countsMatch(hunk), _countsMessage(file, hunk));
      out.writeln(
        '@@ -${hunk.oldStart},${hunk.oldCount} '
        '+${hunk.newStart},${hunk.newCount} @@'
        '${hunk.section.isEmpty ? '' : ' ${hunk.section}'}',
      );
      for (final line in hunk.lines) {
        out
          ..write(switch (line.kind) {
            DiffLineKind.context => ' ',
            DiffLineKind.removed => '-',
            DiffLineKind.added => '+',
          })
          ..writeln(line.text);
      }
    }
  }
  return out.toString();
}

// the old and new lines a hunk's lines make: the old side has the context
// and removed lines, the new side the context and added
(int, int) _linesOf(DiffHunk hunk) {
  var old = 0;
  var now = 0;
  for (final line in hunk.lines) {
    if (line.kind != DiffLineKind.added) {
      old++;
    }
    if (line.kind != DiffLineKind.removed) {
      now++;
    }
  }
  return (old, now);
}

bool _countsMatch(DiffHunk hunk) =>
    _linesOf(hunk) == (hunk.oldCount, hunk.newCount);

String _countsMessage(FileDiff file, DiffHunk hunk) {
  final (old, now) = _linesOf(hunk);
  return 'The hunk @@ -${hunk.oldStart},${hunk.oldCount} '
      '+${hunk.newStart},${hunk.newCount} @@ of ${file.path ?? 'a diff'} '
      'has $old old and $now new lines, not ${hunk.oldCount} and '
      '${hunk.newCount}; the line numbers after it would drift.';
}

/// The lines of [text], split at `\n` and `\r\n`; a line break at its end
/// ends the last line.
List<String> _lines(String text) {
  if (text.isEmpty) {
    return [];
  }
  final lines = [
    for (final line in text.split('\n'))
      if (line.endsWith('\r')) line.substring(0, line.length - 1) else line,
  ];
  if (text.endsWith('\n')) {
    lines.removeLast();
  }
  return lines;
}

/// The header of a hunk with its counts: `@@ -1,3 +1,4 @@ section`, a
/// count left out being 1. Numbers of more than 9 digits, which no file
/// has lines for, make it no header, rather than one past an int.
final diffHunkHeader = RegExp(
  r'^@@ -(\d{1,9})(?:,(\d{1,9}))? \+(\d{1,9})(?:,(\d{1,9}))? @@ ?(.*)$',
);

/// The files of the unified diff of [lines]; see [Diff.parse].
List<FileDiff> _parse(List<String> lines) {
  final files = <DiffPart>[];
  DiffPart? part;
  // the hunk being read, and how many lines of each side it has to come
  _Hunk? hunk;
  for (var k = 0; k < lines.length; k++) {
    final line = lines[k];
    if (hunk != null) {
      if (hunk.take(line)) {
        if (hunk.oldLeft == 0 && hunk.newLeft == 0) {
          part!.hunks.add(hunk.done());
          hunk = null;
        }
        continue;
      }
      part!.hunks.add(hunk.done());
      hunk = null;
    }
    if (line.startsWith(r'\')) {
      continue;
    }
    if (line.startsWith('diff ')) {
      files.add(part = DiffPart(git: line.startsWith('diff --git ')));
      part.header(line);
      continue;
    }
    if (line.startsWith('--- ') &&
        k + 1 < lines.length &&
        lines[k + 1].startsWith('+++ ') &&
        (part == null || !part.git || part.minus || part.hunks.isNotEmpty)) {
      files.add(part = DiffPart(git: false));
    }
    if (diffHunkHeader.firstMatch(line) case final match?) {
      if (part == null) {
        files.add(part = DiffPart(git: false));
      }
      hunk = _Hunk(match);
      if (hunk.oldLeft == 0 && hunk.newLeft == 0) {
        part.hunks.add(hunk.done());
        hunk = null;
      }
      continue;
    }
    if (part != null && part.hunks.isEmpty) {
      part.header(line);
    }
  }
  if (hunk != null) {
    part!.hunks.add(hunk.done());
  }
  return [for (final part in files) part.done()];
}

/// The part of a unified diff about a file, being read: [git] when it
/// started at a `diff --git` line.
final class DiffPart {
  /// A part that started at a `diff --git` line when [git].
  DiffPart({required this.git});

  /// Whether the part started at a `diff --git` line.
  final bool git;

  /// The lines of its header.
  final headers = <String>[];

  /// Its hunks, as [Diff.parse] collects them.
  final hunks = <DiffHunk>[];

  /// Whether it had its `--- ` line.
  var minus = false;

  /// Whether it had its `+++ ` line.
  var plus = false;

  // the paths as the lines of the header name them
  String? _old;
  String? _new;
  String? _gitOld;
  String? _gitNew;
  var _added = false;
  var _deleted = false;

  /// Takes [line] as a line of the header.
  void header(String line) {
    headers.add(line);
    if (line.startsWith('--- ') && !minus) {
      minus = true;
      _old = _path(line.substring(4));
    } else if (line.startsWith('+++ ') && minus && !plus) {
      plus = true;
      _new = _path(line.substring(4));
    } else if (line.startsWith('rename from ')) {
      _gitOld = _unquoteGit(line.substring(12));
    } else if (line.startsWith('rename to ')) {
      _gitNew = _unquoteGit(line.substring(10));
    } else if (line.startsWith('new file mode')) {
      _added = true;
    } else if (line.startsWith('deleted file mode')) {
      _deleted = true;
    } else if (line.startsWith('diff --git ')) {
      final (oldGit, newGit) = _parseGitHeaderPaths(line.substring(11));
      if (oldGit != null) {
        _gitOld = oldGit;
        _gitNew = newGit;
      }
    }
  }

  /// The file the part read, with its hunks as given.
  FileDiff done() {
    var old = _old;
    var now = _new;
    if ((old != null || now != null) &&
        (old?.startsWith('a/') ?? true) &&
        (now?.startsWith('b/') ?? true)) {
      old = old?.substring(2);
      now = now?.substring(2);
    }
    return FileDiff(
      oldPath: minus ? old : (_added ? null : _gitOld),
      newPath: plus ? now : (_deleted ? null : _gitNew),
      headers: headers,
      hunks: hunks,
    );
  }
}

/// Parses `a/<old> b/<new>` after `diff --git `, supporting quoted and
/// C-escaped paths on either or both sides.
(String?, String?) _parseGitHeaderPaths(String paths) {
  String stripPrefix(String path, String prefix) =>
      path.startsWith(prefix) ? path.substring(prefix.length) : path;

  if (paths.startsWith('"')) {
    final end1 = _scanQuotedEnd(paths, 0);
    if (end1 != null && end1 < paths.length && paths.codeUnitAt(end1) == 0x20) {
      final rawOld = _unquoteGit(paths.substring(0, end1));
      final rawNew = _unquoteGit(paths.substring(end1 + 1));
      return (stripPrefix(rawOld, 'a/'), stripPrefix(rawNew, 'b/'));
    }
  } else if (paths.endsWith('"') && paths.startsWith('a/')) {
    var searchFrom = 2;
    while (true) {
      final sep = paths.indexOf(' "', searchFrom);
      if (sep < 0) {
        break;
      }
      if (_scanQuotedEnd(paths, sep + 1) == paths.length) {
        final rawOld = paths.substring(0, sep);
        final rawNew = _unquoteGit(paths.substring(sep + 1));
        if (rawNew.startsWith('b/')) {
          return (stripPrefix(rawOld, 'a/'), stripPrefix(rawNew, 'b/'));
        }
      }
      searchFrom = sep + 1;
    }
  }
  final half = (paths.length - 1) ~/ 2;
  if (paths.length.isOdd &&
      paths.startsWith('a/') &&
      paths.startsWith(' b/', half) &&
      paths.substring(2, half) == paths.substring(half + 3)) {
    final same = paths.substring(2, half);
    return (same, same);
  }
  if (paths.indexOf(' b/') case final at when at > 2) {
    return (paths.substring(2, at), paths.substring(at + 3));
  }
  return (null, null);
}

/// Returns the index just after the closing `"` of a quoted string starting at
/// [start], or null if unterminated.
int? _scanQuotedEnd(String text, int start) {
  if (start >= text.length || text.codeUnitAt(start) != 0x22) {
    return null;
  }
  for (var i = start + 1; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (c == 0x5C) {
      i++;
    } else if (c == 0x22) {
      return i + 1;
    }
  }
  return null;
}

/// Unquotes a Git C-quoted path if wrapped in `"`…`"`.
String _unquoteGit(String text) =>
    text.length > 1 && text.startsWith('"') && text.endsWith('"')
    ? _unescapeGitPath(text.substring(1, text.length - 1))
    : text;

/// Decodes Git's C-style escapes inside a quoted path, decoding consecutive
/// `\ooo` octal sequences as UTF-8 bytes.
String _unescapeGitPath(String raw) {
  final out = StringBuffer();
  final octalBytes = <int>[];
  void flushBytes() {
    if (octalBytes.isNotEmpty) {
      out.write(utf8.decode(octalBytes, allowMalformed: true));
      octalBytes.clear();
    }
  }

  for (var i = 0; i < raw.length; i++) {
    final c = raw.codeUnitAt(i);
    if (c != 0x5C || i + 1 >= raw.length) {
      flushBytes();
      out.writeCharCode(c);
      continue;
    }
    final next = raw.codeUnitAt(i + 1);
    if (i + 3 < raw.length &&
        _isOctal(next) &&
        _isOctal(raw.codeUnitAt(i + 2)) &&
        _isOctal(raw.codeUnitAt(i + 3))) {
      final byte =
          ((next - 0x30) << 6) |
          ((raw.codeUnitAt(i + 2) - 0x30) << 3) |
          (raw.codeUnitAt(i + 3) - 0x30);
      if (byte <= 0xFF) {
        octalBytes.add(byte);
        i += 3;
        continue;
      }
    }
    flushBytes();
    out.write(switch (next) {
      0x61 => '\x07', // \a
      0x62 => '\b', // \b
      0x66 => '\f', // \f
      0x6E => '\n', // \n
      0x72 => '\r', // \r
      0x74 => '\t', // \t
      0x76 => '\v', // \v
      0x5C => r'\', // \\
      0x22 => '"', // \"
      _ => String.fromCharCode(next),
    });
    i++;
  }
  flushBytes();
  return out.toString();
}

bool _isOctal(int unit) => unit >= 0x30 && unit <= 0x37;

/// The path [text] names after `--- ` or `+++ `, without the time after a
/// tab and the quotes around it; null for `/dev/null`.
String? _path(String text) {
  var path = text;
  final tab = path.indexOf('\t');
  if (tab >= 0) {
    path = path.substring(0, tab);
  }
  path = _unquoteGit(path);
  return path == '/dev/null' ? null : path;
}

/// A hunk being read: its header, its lines so far, and how many of each
/// side it has still to come.
final class _Hunk {
  _Hunk(RegExpMatch header)
    : oldStart = int.parse(header[1]!),
      oldCount = int.parse(header[2] ?? '1'),
      newStart = int.parse(header[3]!),
      newCount = int.parse(header[4] ?? '1'),
      section = header[5]!.trimRight() {
    oldLeft = oldCount;
    newLeft = newCount;
    _old = oldCount == 0 ? oldStart + 1 : oldStart;
    _new = newCount == 0 ? newStart + 1 : newStart;
  }

  final int oldStart;
  final int oldCount;
  final int newStart;
  final int newCount;
  final String section;
  final _lines = <DiffLine>[];
  late int oldLeft;
  late int newLeft;

  // the numbers of the next line of each side
  late int _old;
  late int _new;

  /// Takes [line] as the hunk's next line; false when it is not one.
  bool take(String line) {
    final sign = line.isEmpty ? ' ' : line[0];
    final text = line.isEmpty ? '' : line.substring(1);
    if (sign == ' ' && oldLeft > 0 && newLeft > 0) {
      _lines.add(
        DiffLine(
          DiffLineKind.context,
          text,
          oldNumber: _old++,
          newNumber: _new++,
        ),
      );
      oldLeft--;
      newLeft--;
    } else if (sign == '-' && oldLeft > 0) {
      _lines.add(DiffLine(DiffLineKind.removed, text, oldNumber: _old++));
      oldLeft--;
    } else if (sign == '+' && newLeft > 0) {
      _lines.add(DiffLine(DiffLineKind.added, text, newNumber: _new++));
      newLeft--;
    } else if (sign != r'\') {
      return false;
    }
    return true;
  }

  /// The hunk as read: its counts are the lines it got, which a truncated
  /// patch (or a header that counts too many) leaves short of the header's.
  DiffHunk done() => DiffHunk(
    oldStart: oldStart,
    oldCount: oldCount - oldLeft,
    newStart: newStart,
    newCount: newCount - newLeft,
    section: section,
    lines: _lines,
  );
}
