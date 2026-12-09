/// A unified diff kept as it came, with a flat index of its rows:
/// [DiffDocument].
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../source/line_source.dart';
import '../source/source_document.dart';
import 'align.dart';
import 'diff_view.dart' show DiffLayout;
import 'histogram.dart';
import 'model.dart';

/// What a row of a [DiffDocument] is.
enum DiffRowKind {
  /// The name of a file.
  file,

  /// Unchanged lines left out before a hunk.
  gap,

  /// A line (unified).
  line,

  /// A line on each side (side by side), either missing.
  pair,
}

/// A line of a diff as a row shows it: made when a row is built, kept by
/// nothing.
final class DiffLineRef {
  /// A line of [kind] numbered [oldNumber] and [newNumber] on the sides that
  /// have it, at [index] of the document's source, known as [id].
  const DiffLineRef(
    this.kind,
    this.index,
    this.oldNumber,
    this.newNumber,
    this.id, {
    this.hunkId = -1,
  });

  /// Whether both sides have the line, or the old one, or the new one.
  final DiffLineKind kind;

  /// The line's place in the source the document reads it from.
  final int index;

  /// Its number in the old file, null for an added line.
  final int? oldNumber;

  /// Its number in the new file, null for a removed line.
  final int? newNumber;

  /// The file, the hunk and the place in the hunk, as the model numbers
  /// them.
  final (int, int, int) id;

  /// The hunk it is in, counted over the whole document, -1 for a line
  /// out of hunks (an expanded gap after the last).
  final int hunkId;
}

/// A row of a [DiffDocument] in a layout.
final class DiffRow {
  /// A row of [kind].
  const DiffRow(
    this.kind, {
    this.file = 0,
    this.hunk = 0,
    this.count = 0,
    this.line,
    this.left,
    this.right,
    this.partner,
  });

  /// What it is.
  final DiffRowKind kind;

  /// The file it is in, from 0.
  final int file;

  /// The hunk of the file it is in; for a gap, the hunk it is before.
  final int hunk;

  /// How many lines a gap leaves out.
  final int count;

  /// The line of a [DiffRowKind.line].
  final DiffLineRef? line;

  /// The old side of a [DiffRowKind.pair], null for blank.
  final DiffLineRef? left;

  /// The new side of a [DiffRowKind.pair], null for blank.
  final DiffLineRef? right;

  /// For a removed line of a [DiffRowKind.line], the added line beside it
  /// side by side (the line most like it, found by aligning the lines of
  /// the change; between two such lines, those in the same place), and the
  /// other way round; null for none.
  final DiffLineRef? partner;
}

// the kinds of block: a block is a run of rows that are alike
const _file = 0;
const _hiddenFile = 1;
const _gap = 2;
const _context = 3;
const _change = 4;

// the lines left out after the last hunk of a diff found between two texts
const _tail = 5;

// the kinds of line in `_lineMeta`
const _metaContext = 0;
const _metaRemoved = 1;
const _metaAdded = 2;
const _metaMask = 0x3fffffff;

/// The rows side by side of a block of changes, and the row each of its
/// lines is in.
final class _Alignment {
  _Alignment(this.rows, this.ofRemoved, this.ofAdded);

  /// For each row the removed line and the added line, -1 for none.
  final Int32List rows;
  final Int32List ofRemoved;
  final Int32List ofAdded;
}

/// A growing list of integers in a typed list.
final class _Ints {
  var _a = Int32List(16);
  var length = 0;

  void add(int value) {
    if (length == _a.length) {
      _a = Int32List(length * 2)..setRange(0, length, _a);
    }
    _a[length++] = value;
  }

  void operator []=(int i, int value) => _a[i] = value;

  int operator [](int i) => _a[i];

  Int32List done() => _a.sublist(0, length);
}

/// A unified diff kept as it came, read by line without being split, with
/// the index of its rows in typed lists.
///
/// One pass over the patch finds its files and hunks, and records each line
/// of a hunk in a [Uint32List], four bytes: its kind in the top two bits,
/// its place in the patch in the other thirty. Rows are runs of lines that
/// are alike (a file's name, lines left out, lines of context, a run of
/// lines removed and added), each a block of seven integers, whose first
/// rows are summed in both layouts: [rowAt] is a binary search over the
/// blocks, and the switch from [DiffLayout.unified] to
/// [DiffLayout.sideBySide] and back costs nothing, as nothing is kept per
/// row.
///
/// What [Diff.parse] reads, it reads, with this difference: a line removed
/// that follows a line added is a run of its own, not part of the run of
/// lines before it (as `git diff` and `diff -u` never write it).
final class DiffDocument {
  /// The files and hunks of the unified diff [patch].
  factory DiffDocument.parse(SourceDocument patch) => _Parser(patch).run();

  /// [DiffDocument.parse] of [bytes] as UTF-8, not copied.
  factory DiffDocument.parseUtf8(Uint8List bytes) =>
      DiffDocument.parse(SourceDocument.fromUtf8(bytes));

  /// The changes between the lines of [before] and those of [after], as
  /// [Diff.between] finds them from texts ([diffLines] over the sources,
  /// no string made for a line of ASCII), each run of them a hunk with
  /// [context] lines of context before and after, runs at most 2 ×
  /// [context] lines apart one hunk. The document is of one file, named
  /// [path], and reads its lines from the two sources by index: nothing is
  /// kept per line. The lines left out are known, so [canExpandGap] is
  /// true.
  ///
  /// A text that ends in a line break ends its last line, as in
  /// [Diff.between].
  factory DiffDocument.between(
    SourceDocument before,
    SourceDocument after, {
    int context = 3,
    String? path,
  }) {
    assert(context >= 0, 'a context of 0 lines or more');
    return _between(before, after, context, path);
  }

  DiffDocument._(
    this.patch,
    this._lineMeta,
    this._b,
    this._files,
    this._hunks,
    this.digits, [
    this._old,
    this._new,
  ]) {
    final count = _b.length ~/ _stride;
    _unified = Int32List(count + 1);
    _side = Int32List(count + 1);
    _exact = Int32List(count);
    _sums();
    final starts = <int>[];
    for (var f = 0; f < _files.length; f++) {
      final first = _files[f].firstBlock;
      final next = f + 1 < _files.length ? _files[f + 1].firstBlock : count;
      if (_unified[next] > _unified[first]) {
        starts.add(f);
      }
    }
    _fileList = Int32List.fromList(starts);
  }

  // the first rows of the blocks in both layouts
  void _sums() {
    final count = _b.length ~/ _stride;
    var u = 0;
    var s = 0;
    for (var i = 0; i < count; i++) {
      _unified[i] = u;
      _side[i] = s;
      final kind = _b[i * _stride];
      final a = _b[i * _stride + 2];
      final r = _b[i * _stride + 3];
      switch (kind) {
        case _file || _gap || _tail:
          u++;
          s++;
        case _hiddenFile:
          break;
        case _context:
          u += a;
          s += a;
        default:
          u += a + r;
          s += _exact[i] > 0 ? _exact[i] : (a > r ? a : r);
      }
    }
    _unified[count] = u;
    _side[count] = s;
  }

  /// The patch the document reads its lines from; null for a diff found
  /// between two texts ([DiffDocument.between]).
  final SourceDocument? patch;

  // the old and the new text of a diff found between two
  final SourceDocument? _old;
  final SourceDocument? _new;

  /// Whether the lines the diff leaves out are known: it was found between
  /// two texts, so [expandGap] can show them.
  bool get canExpandGap => _old != null;

  /// How many times a gap was expanded: what a view of the document made
  /// its rows from is old when this is not what it was.
  int get revision => _revision;
  var _revision = 0;

  /// The digits of the largest line number.
  final int digits;

  final Uint32List _lineMeta;

  // blocks, `_stride` integers each: kind, where its lines start in
  // `_lineMeta`, first count (lines of context, lines removed, lines left
  // out), second count (lines added), old number and new number of its
  // first line, the hunk it is in (its index in `_hunks` / 4), the place of
  // its first line in the hunk
  final Int32List _b;
  static const _stride = 8;
  static const _hs = 5;

  final List<_FileInfo> _files;

  // for each hunk (`_hs` integers): its file, its place in the file, the
  // line of the patch that heads it, its first block, the block past its last
  final Int32List _hunks;

  late final Int32List _unified;
  late final Int32List _side;

  // the rows side by side of each block of changes whose lines were
  // aligned, 0 where they were not (the block is `max(removed, added)` rows)
  late final Int32List _exact;

  // the alignments of the blocks lately asked for, the last asked for last
  final _aligned = <int, _Alignment>{};
  static const _keptAlignments = 64;
  final _aligner = HunkAligner();
  final _alignListeners = <void Function(int, int, int)>[];
  late final Int32List _fileList;

  /// How many files there are.
  int get fileCount => _files.length;

  /// How many hunks there are, those with lines.
  int get hunkCount => _hunks.length ~/ _hs;

  /// How many blocks the rows are in.
  int get blockCount => _b.length ~/ _stride;

  /// The bytes of the typed lists the document keeps besides the patch.
  int get indexBytes =>
      _lineMeta.lengthInBytes +
      _b.lengthInBytes +
      _hunks.lengthInBytes +
      _unified.lengthInBytes +
      _side.lengthInBytes +
      _fileList.lengthInBytes;

  /// How many rows the document has in [layout].
  int rowCount(DiffLayout layout) =>
      (layout == DiffLayout.unified ? _unified : _side)[blockCount];

  /// How many files have rows.
  int get filesWithRows => _fileList.length;

  /// The row file number [n] of those with rows starts at.
  int fileRow(int n, DiffLayout layout) =>
      _starts(layout)[_files[_fileList[n]].firstBlock];

  /// The row hunk [n] starts at: its lines left out, or its first line.
  int hunkRow(int n, DiffLayout layout) => _starts(layout)[_hunks[n * _hs + 3]];

  Int32List _starts(DiffLayout layout) =>
      layout == DiffLayout.unified ? _unified : _side;

  /// The block row [row] is in, by a binary search over the blocks'
  /// first rows: the last block that starts at or before it.
  int blockAt(int row, DiffLayout layout) {
    RangeError.checkValidIndex(row, this, 'row', rowCount(layout));
    final starts = _starts(layout);
    var lo = 0;
    var hi = blockCount - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (starts[mid] <= row) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  /// The row [row] of [layout]. A line of a change unified has the line
  /// beside it side by side as its [DiffRow.partner] unless [partner] is
  /// false, which spares finding it (the lines of the change are aligned for
  /// it).
  DiffRow rowAt(int row, DiffLayout layout, {bool partner = true}) {
    final b = blockAt(row, layout);
    final off = row - _starts(layout)[b];
    final at = b * _stride;
    final kind = _b[at];
    final count = _b[at + 2];
    final second = _b[at + 3];
    final hunk = _b[at + 6];
    final file = hunk < 0 ? _fileOfBlock(b) : _hunks[hunk * _hs];
    final inFile = hunk < 0 ? -1 : _hunks[hunk * _hs + 1];
    switch (kind) {
      case _file:
        return DiffRow(DiffRowKind.file, file: file);
      case _gap || _tail:
        return DiffRow(
          DiffRowKind.gap,
          file: file,
          hunk: inFile,
          count: count,
        );
      case _context:
        final line = _line(b, _metaContext, off);
        return layout == DiffLayout.unified
            ? DiffRow(
                DiffRowKind.line,
                file: file,
                hunk: inFile,
                line: line,
              )
            : DiffRow(
                DiffRowKind.pair,
                file: file,
                hunk: inFile,
                left: line,
                right: line,
              );
      default:
        if (layout == DiffLayout.unified) {
          final removed = off < count;
          final j = removed ? off : off - count;
          // the line that sits beside it where the lines are aligned
          final al = partner && count > 0 && second > 0 ? _alignment(b) : null;
          final DiffLineRef? other;
          if (al == null) {
            other = removed
                ? (j < second ? _line(b, _metaAdded, j) : null)
                : (j < count ? _line(b, _metaRemoved, j) : null);
          } else {
            final beside =
                al.rows[2 * (removed ? al.ofRemoved[j] : al.ofAdded[j]) +
                    (removed ? 1 : 0)];
            other = beside < 0
                ? null
                : _line(b, removed ? _metaAdded : _metaRemoved, beside);
          }
          return DiffRow(
            DiffRowKind.line,
            file: file,
            hunk: inFile,
            line: removed ? _line(b, _metaRemoved, j) : _line(b, _metaAdded, j),
            partner: other,
          );
        }
        final al = _exact[b] > 0 ? _alignment(b) : null;
        final int left;
        final int right;
        if (al == null) {
          left = off < count ? off : -1;
          right = off < second ? off : -1;
        } else {
          left = al.rows[2 * off];
          right = al.rows[2 * off + 1];
        }
        return DiffRow(
          DiffRowKind.pair,
          file: file,
          hunk: inFile,
          left: left < 0 ? null : _line(b, _metaRemoved, left),
          right: right < 0 ? null : _line(b, _metaAdded, right),
        );
    }
  }

  /// What row [row] of [layout] is known by in any layout: for a file's
  /// name `('file', file)`, for lines left out `('gap', file, hunk)` (hunk
  /// -1 after the last), for a line its id; side by side a row with two
  /// lines is known by the old one.
  Object keyAt(int row, DiffLayout layout) {
    final b = blockAt(row, layout);
    final at = b * _stride;
    final kind = _b[at];
    final hunk = _b[at + 6];
    final file = hunk < 0 ? _fileOfBlock(b) : _hunks[hunk * _hs];
    final inFile = hunk < 0 ? -1 : _hunks[hunk * _hs + 1];
    final off = row - _starts(layout)[b];
    switch (kind) {
      case _file:
        return ('file', file);
      case _gap || _tail:
        return ('gap', file, inFile);
      case _context:
        return (file, inFile, _b[at + 7] + off);
      default:
        final count = _b[at + 2];
        final place = _b[at + 7];
        if (layout == DiffLayout.unified) {
          return (file, inFile, place + off);
        }
        // the old line of the row, else the new one
        final al = _exact[b] > 0 ? _alignment(b) : null;
        if (al == null) {
          return (file, inFile, place + (off < count ? off : count + off));
        }
        final left = al.rows[2 * off];
        return (
          file,
          inFile,
          place + (left >= 0 ? left : count + al.rows[2 * off + 1]),
        );
    }
  }

  /// Whether block [block] is a change of lines removed and lines added
  /// whose rows side by side are still those of an estimate, `max(removed,
  /// added)`: [align] finds them.
  bool needsAlignment(int block) {
    final at = block * _stride;
    return _b[at] == _change &&
        _b[at + 2] > 0 &&
        _b[at + 3] > 0 &&
        _exact[block] == 0;
  }

  /// Calls [listener] with where (the first row side by side), how many
  /// rows were there and how many are there now, when [align] finds that a
  /// block takes other rows than the estimate.
  void addAlignListener(
    void Function(int fromRow, int oldRows, int newRows) listener,
  ) {
    _alignListeners.add(listener);
  }

  /// Stops calling [listener].
  void removeAlignListener(
    void Function(int fromRow, int oldRows, int newRows) listener,
  ) {
    _alignListeners.remove(listener);
  }

  /// Pairs the lines removed and added of block [block] by what they say
  /// ([HunkAligner]): side by side the block then takes the rows of that
  /// pairing, which may be more than the estimate (a line with no partner
  /// has a blank beside it), and the first rows of all the blocks after it
  /// move. The listeners are told. False for a block that is no change of
  /// both, or is done.
  bool align(int block) {
    if (!needsAlignment(block)) {
      return false;
    }
    final rows = _alignment(block).rows.length ~/ 2;
    final start = _side[block];
    final was = _side[block + 1] - start;
    _exact[block] = rows;
    final delta = rows - was;
    if (delta != 0) {
      for (var i = block + 1; i <= blockCount; i++) {
        _side[i] += delta;
      }
    }
    for (final listener in List.of(_alignListeners)) {
      listener(start, was, rows);
    }
    return true;
  }

  /// How many blocks of changes have their lines aligned.
  int get alignedBlocks {
    var n = 0;
    for (final e in _exact) {
      if (e > 0) {
        n++;
      }
    }
    return n;
  }

  _Alignment _alignment(int block) {
    final kept = _aligned.remove(block);
    if (kept != null) {
      _aligned[block] = kept;
      return kept;
    }
    final at = block * _stride;
    final removed = _b[at + 2];
    final added = _b[at + 3];
    final rows = _aligner.align(
      removed,
      added,
      (i) => textOf(_line(block, _metaRemoved, i)),
      (j) => textOf(_line(block, _metaAdded, j)),
    );
    assert(
      _exact[block] == 0 || _exact[block] == rows.length ~/ 2,
      'a block aligned again has the rows it had',
    );
    final ofRemoved = Int32List(removed);
    final ofAdded = Int32List(added);
    for (var row = 0; row < rows.length ~/ 2; row++) {
      final r = rows[2 * row];
      final a = rows[2 * row + 1];
      if (r >= 0) {
        ofRemoved[r] = row;
      }
      if (a >= 0) {
        ofAdded[a] = row;
      }
    }
    final made = _Alignment(rows, ofRemoved, ofAdded);
    _aligned[block] = made;
    if (_aligned.length > _keptAlignments) {
      _aligned.remove(_aligned.keys.first);
    }
    return made;
  }

  int _fileOfBlock(int b) {
    var lo = 0;
    var hi = _files.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_files[mid].firstBlock <= b) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  // line [j] of block [b] of [kind] (counted among those of its kind)
  DiffLineRef _line(int b, int kind, int j) {
    final at = b * _stride;
    final count = _b[at + 2];
    final hunk = _b[at + 6];
    final place = _b[at + 7];
    final old = _b[at + 4];
    final now = _b[at + 5];
    final nth = kind == _metaAdded ? count + j : j;
    final index = _old != null
        ? (kind == _metaAdded ? now : old) - 1 + j
        : _lineMeta[_b[at + 1] + nth] & _metaMask;
    final id = hunk < 0
        ? (_fileOfBlock(at ~/ _stride), -1, place + nth)
        : (_hunks[hunk * _hs], _hunks[hunk * _hs + 1], place + nth);
    return switch (kind) {
      _metaContext => DiffLineRef(
        DiffLineKind.context,
        index,
        old + j,
        now + j,
        id,
        hunkId: hunk,
      ),
      _metaRemoved => DiffLineRef(
        DiffLineKind.removed,
        index,
        old + j,
        null,
        id,
        hunkId: hunk,
      ),
      _ => DiffLineRef(
        DiffLineKind.added,
        index,
        null,
        now + j,
        id,
        hunkId: hunk,
      ),
    };
  }

  /// The text of [line], its sign taken off.
  String textOf(DiffLineRef line) {
    final patch = this.patch;
    if (patch == null) {
      return _sourceOf(line).line(line.index);
    }
    final text = patch.line(line.index);
    return text.isEmpty ? text : text.substring(1);
  }

  /// The length of [textOf] [line], in code units, made without its
  /// string where the source can.
  int lengthOf(DiffLineRef line) {
    final patch = this.patch;
    if (patch == null) {
      return _sourceOf(line).lineLength(line.index);
    }
    final length = patch.lineLength(line.index);
    return length == 0 ? 0 : length - 1;
  }

  SourceDocument _sourceOf(DiffLineRef line) =>
      line.kind == DiffLineKind.added ? _new! : _old!;

  /// The lines of one side of hunk [hunkId] ([old]: the old side) as a
  /// source to highlight: the hunk's lines of that side, from the first, so
  /// that they are lexed from the start of a file, as a patch is the lines
  /// it shows and no more. A diff found between two texts has the whole of
  /// each text.
  LineSource sideSource(int hunkId, {required bool old}) {
    final text = old ? _old : _new;
    if (text != null) {
      return text;
    }
    final patch = this.patch!;
    final h = hunkId * _hs;
    final map = _Ints();
    for (var b = _hunks[h + 3]; b < _hunks[h + 4]; b++) {
      final at = b * _stride;
      final kind = _b[at];
      if (kind != _context && kind != _change) {
        continue;
      }
      final start = _b[at + 1];
      final a = _b[at + 2];
      if (kind == _context) {
        for (var i = 0; i < a; i++) {
          map.add(_lineMeta[start + i] & _metaMask);
        }
      } else if (old) {
        for (var i = 0; i < a; i++) {
          map.add(_lineMeta[start + i] & _metaMask);
        }
      } else {
        for (var i = 0; i < _b[at + 3]; i++) {
          map.add(_lineMeta[start + a + i] & _metaMask);
        }
      }
    }
    return _PatchSide(patch, map.done());
  }

  /// Where [line] is among the lines [sideSource] gives for its hunk's
  /// [old] side.
  int sideIndex(DiffLineRef line, {required bool old}) {
    final number = (old ? line.oldNumber : line.newNumber)!;
    if (_old != null) {
      return number - 1;
    }
    var b = _hunks[line.hunkId * _hs + 3];
    if (_b[b * _stride] == _gap) {
      b++;
    }
    return number - _b[b * _stride + (old ? 4 : 5)];
  }

  /// The section hunk [hunk] of file [file] names, empty for none.
  String sectionAt(int file, int hunk) {
    final n = hunk < 0 ? null : _hunkNumber(file, hunk);
    return n == null ? '' : sectionOf(n);
  }

  /// The paths of file [file].
  (String?, String?) pathsOf(int file) =>
      (_files[file].oldPath, _files[file].newPath);

  /// The name of file [file]: its new path, or its old one.
  String? pathOf(int file) => _files[file].newPath ?? _files[file].oldPath;

  /// The lines of the header of file [file], before its first hunk.
  List<String> headersOf(int file) => _files[file].headers;

  /// The section hunk number [n] (of those with lines) names.
  String sectionOf(int n) {
    final line = _hunks[n * _hs + 2];
    if (line < 0) {
      return '';
    }
    final match = diffHunkHeader.firstMatch(patch!.line(line));
    return match![5]!.trimRight();
  }

  /// The row that has the line [id] in [layout], null for none.
  int? rowOfLine((int, int, int) id, DiffLayout layout) {
    final (file, hunkInFile, k) = id;
    int lo;
    int hi;
    if (hunkInFile < 0) {
      // the lines of an expanded gap after the last hunk
      final b = _tailBlock(file);
      if (b == null || _b[b * _stride] != _context) {
        return null;
      }
      lo = hi = b;
    } else {
      final h = _hunkNumber(file, hunkInFile);
      if (h == null) {
        return null;
      }
      lo = _hunks[h * _hs + 3];
      if (_b[lo * _stride] == _gap) {
        lo++;
      }
      hi = _hunks[h * _hs + 4] - 1;
    }
    // the last block of the hunk whose first line is at or before k
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_b[mid * _stride + 7] <= k) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    final at = lo * _stride;
    final j = k - _b[at + 7];
    final start = _starts(layout)[lo];
    final count = _b[at + 2];
    if (_b[at] == _context) {
      return j >= 0 && j < count ? start + j : null;
    }
    if (j < 0 || j >= count + _b[at + 3]) {
      return null;
    }
    if (layout == DiffLayout.unified) {
      return start + j;
    }
    if (_exact[lo] > 0) {
      final al = _alignment(lo);
      return start + (j < count ? al.ofRemoved[j] : al.ofAdded[j - count]);
    }
    return start + (j < count ? j : j - count);
  }

  int? _hunkNumber(int file, int hunkInFile) {
    var lo = 0;
    var hi = hunkCount - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final f = _hunks[mid * _hs];
      final h = _hunks[mid * _hs + 1];
      if (f == file && h == hunkInFile) {
        return mid;
      }
      if (f < file || f == file && h < hunkInFile) {
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return null;
  }

  /// The row of the file name of file [file] or of the gap before hunk
  /// [hunk] of it, in [layout]; null for none.
  int? rowOfGap(int file, int hunk, DiffLayout layout) {
    final h = _hunkNumber(file, hunk);
    if (h == null) {
      return null;
    }
    final b = _hunks[h * _hs + 3];
    return _b[b * _stride] == _gap ? _starts(layout)[b] : null;
  }

  // the last block of file [file], where it is the lines left out after the
  // last hunk, or those lines expanded
  int? _tailBlock(int file) {
    if (file < 0 || file >= _files.length) {
      return null;
    }
    final b =
        (file + 1 < _files.length ? _files[file + 1].firstBlock : blockCount) -
        1;
    final kind = _b[b * _stride];
    return _b[b * _stride + 6] < 0 && (kind == _tail || kind == _context)
        ? b
        : null;
  }

  /// The row of the lines left out after the last hunk of file [file], null
  /// for none.
  int? rowOfTail(int file, DiffLayout layout) {
    final b = _tailBlock(file);
    return b == null || _b[b * _stride] != _tail ? null : _starts(layout)[b];
  }

  /// Shows the lines the gap before hunk [hunk] of file [file] leaves out
  /// ([hunk] -1: those after the last) as lines of context, where the diff
  /// has them ([canExpandGap]); false for none, or a gap already expanded.
  /// [revision] changes with it.
  bool expandGap(int file, int hunk) {
    if (_old == null) {
      return false;
    }
    final int? b;
    if (hunk < 0) {
      final t = _tailBlock(file);
      b = t != null && _b[t * _stride] == _tail ? t : null;
    } else {
      final h = _hunkNumber(file, hunk);
      final first = h == null ? null : _hunks[h * _hs + 3];
      b = first != null && _b[first * _stride] == _gap ? first : null;
    }
    if (b == null) {
      return false;
    }
    final at = b * _stride;
    final wasTail = _b[at] == _tail;
    _b[at] = _context;
    // the lines take the places before the hunk's own
    _b[at + 7] = wasTail ? 0 : -_b[at + 2];
    _sums();
    _revision++;
    return true;
  }

  /// The row of the name of file [file], null for none.
  int? rowOfFile(int file, DiffLayout layout) {
    if (file < 0 || file >= _files.length) {
      return null;
    }
    final b = _files[file].firstBlock;
    return _b[b * _stride] == _file ? _starts(layout)[b] : null;
  }
}

/// A file of a diff as the reader found it.
final class _FileInfo {
  _FileInfo(this.oldPath, this.newPath, this.headers, this.firstBlock);

  final String? oldPath;
  final String? newPath;
  final List<String> headers;
  final int firstBlock;
}

/// Reads a patch into the lists of a [DiffDocument].
final class _Parser {
  _Parser(this.s)
    : n = s.lineCount - (s.lineLength(s.lineCount - 1) == 0 ? 1 : 0);

  final SourceDocument s;
  final int n;

  final blocks = _Ints();
  final hunks = _Ints();
  final files = <_FileInfo>[];
  late final meta = Uint32List(n);
  var metaLength = 0;
  var largest = 1;

  // the file being read
  DiffPart? part;
  var partFirstBlock = 0;
  var partHunksSeen = 0;
  var partHunkIndex = 0;
  var nextOld = 1;
  var nextNew = 1;

  // the hunk being read
  _OpenHunk? hunk;

  bool _starts(int k, String prefix) {
    if (s.lineLength(k) < prefix.length) {
      return false;
    }
    for (var i = 0; i < prefix.length; i++) {
      if (s.codeUnitAt(k, i) != prefix.codeUnitAt(i)) {
        return false;
      }
    }
    return true;
  }

  void _block(
    int kind,
    int metaStart,
    int a,
    int b,
    int old,
    int now,
    int inHunk,
    int place,
  ) {
    blocks
      ..add(kind)
      ..add(metaStart)
      ..add(a)
      ..add(b)
      ..add(old)
      ..add(now)
      ..add(inHunk)
      ..add(place);
  }

  int get _blockCount => blocks.length ~/ DiffDocument._stride;

  void _openPart(bool git) {
    _closePart();
    part = DiffPart(git: git);
    partFirstBlock = _blockCount;
    partHunksSeen = 0;
    partHunkIndex = 0;
    nextOld = 1;
    nextNew = 1;
    _block(_file, 0, 0, 0, 0, 0, -1, 0);
  }

  void _closePart() {
    _closeHunk();
    final done = part;
    if (done == null) {
      return;
    }
    final file = done.done();
    if (file.path == null) {
      blocks[partFirstBlock * DiffDocument._stride] = _hiddenFile;
    }
    files.add(
      _FileInfo(file.oldPath, file.newPath, file.headers, partFirstBlock),
    );
    part = null;
  }

  void _closeHunk() {
    final open = hunk;
    if (open == null) {
      return;
    }
    open.flush(this);
    if (open.registered) {
      hunks[open.hunkId * DiffDocument._hs + 4] = _blockCount;
    }
    hunk = null;
    partHunksSeen++;
    partHunkIndex++;
    if (open.registered) {
      if (open.sawOld) {
        nextOld = open.old;
        largest = largest > open.old - 1 ? largest : open.old - 1;
      } else {
        nextOld += open.gap;
      }
      if (open.sawNew) {
        nextNew = open.now;
        largest = largest > open.now - 1 ? largest : open.now - 1;
      } else {
        nextNew += open.gap;
      }
    }
  }

  DiffDocument run() {
    for (var k = 0; k < n; k++) {
      final open = hunk;
      if (open != null) {
        if (open.take(this, k)) {
          if (open.oldLeft == 0 && open.newLeft == 0) {
            _closeHunk();
          }
          continue;
        }
        _closeHunk();
      }
      if (_starts(k, r'\')) {
        continue;
      }
      if (_starts(k, 'diff ')) {
        _openPart(_starts(k, 'diff --git '));
        part!.header(s.line(k));
        continue;
      }
      if (_starts(k, '--- ') &&
          k + 1 < n &&
          _starts(k + 1, '+++ ') &&
          (part == null || !part!.git || part!.minus || partHunksSeen > 0)) {
        _openPart(false);
      }
      final match = _starts(k, '@@ ')
          ? diffHunkHeader.firstMatch(s.line(k))
          : null;
      if (match != null) {
        if (part == null) {
          _openPart(false);
        }
        hunk = _OpenHunk(match, k, partHunkIndex);
        if (hunk!.oldLeft == 0 && hunk!.newLeft == 0) {
          _closeHunk();
        }
        continue;
      }
      if (part != null && partHunksSeen == 0) {
        part!.header(s.line(k));
      }
    }
    _closePart();
    return DiffDocument._(
      s,
      meta.sublist(0, metaLength),
      blocks.done(),
      files,
      hunks.done(),
      '$largest'.length,
    );
  }
}

/// A hunk being read.
final class _OpenHunk {
  _OpenHunk(RegExpMatch header, this.headerLine, this.inFile)
    : oldCount = int.parse(header[2] ?? '1'),
      newCount = int.parse(header[4] ?? '1') {
    oldLeft = oldCount;
    newLeft = newCount;
    final oldStart = int.parse(header[1]!);
    final newStart = int.parse(header[3]!);
    old = oldCount == 0 ? oldStart + 1 : oldStart;
    now = newCount == 0 ? newStart + 1 : newStart;
    firstOld = old;
    firstNew = now;
  }

  final int headerLine;
  final int inFile;
  final int oldCount;
  final int newCount;
  late int oldLeft;
  late int newLeft;

  // the numbers of the next line of each side, and of the first
  late int old;
  late int now;
  late int firstOld;
  late int firstNew;

  var registered = false;
  var sawOld = false;
  var sawNew = false;
  var gap = 0;
  late int hunkId;

  // the lines read, and the block being made of them
  var lines = 0;
  var blockKind = -1;
  var blockMeta = 0;
  var blockA = 0;
  var blockB = 0;
  var blockOld = 0;
  var blockNew = 0;
  var blockPlace = 0;

  /// Takes line [k] as the hunk's next line; false when it is not one.
  bool take(_Parser p, int k) {
    final s = p.s;
    final sign = s.lineLength(k) == 0 ? 0x20 : s.codeUnitAt(k, 0);
    if (sign == 0x20 && oldLeft > 0 && newLeft > 0) {
      _add(p, k, _metaContext);
      oldLeft--;
      newLeft--;
    } else if (sign == 0x2d && oldLeft > 0) {
      _add(p, k, _metaRemoved);
      oldLeft--;
    } else if (sign == 0x2b && newLeft > 0) {
      _add(p, k, _metaAdded);
      newLeft--;
    } else if (sign != 0x5c) {
      return false;
    }
    return true;
  }

  void _add(_Parser p, int k, int kind) {
    if (!registered) {
      registered = true;
      final first = kind == _metaAdded;
      gap = first ? firstNew - p.nextNew : firstOld - p.nextOld;
      final firstBlock = p._blockCount;
      p.hunks
        ..add(p.files.length)
        ..add(inFile)
        ..add(headerLine)
        ..add(firstBlock)
        ..add(0);
      hunkId = p.hunks.length ~/ DiffDocument._hs - 1;
      if (gap > 0) {
        p._block(_gap, 0, gap, 0, p.nextOld, p.nextNew, hunkId, 0);
      }
    }
    final isContext = kind == _metaContext;
    // a context line ends a run of changes, a removed line a run that has
    // an added one in it
    final continues = switch (blockKind) {
      _context => isContext,
      _change => !isContext && !(kind == _metaRemoved && blockB > 0),
      _ => false,
    };
    if (!continues) {
      flush(p);
      blockKind = isContext ? _context : _change;
      blockMeta = p.metaLength;
      blockA = 0;
      blockB = 0;
      blockOld = old;
      blockNew = now;
      blockPlace = lines;
    }
    p.meta[p.metaLength++] = (kind << 30) | k;
    lines++;
    switch (kind) {
      case _metaContext:
        blockA++;
        old++;
        now++;
        sawOld = sawNew = true;
      case _metaRemoved:
        blockA++;
        old++;
        sawOld = true;
      default:
        blockB++;
        now++;
        sawNew = true;
    }
  }

  /// Ends the block being made.
  void flush(_Parser p) {
    if (blockKind < 0) {
      return;
    }
    p._block(
      blockKind,
      blockMeta,
      blockA,
      blockB,
      blockOld,
      blockNew,
      hunkId,
      blockPlace,
    );
    blockKind = -1;
  }
}

/// How many lines [text] has: one at its end that is empty is the end of the
/// last line before it.
int _countOf(SourceDocument text) =>
    text.lineCount - (text.lineLength(text.lineCount - 1) == 0 ? 1 : 0);

/// The blocks of the changes between two texts: the runs of lines they
/// keep, remove and add as [Diff.between] groups them, and the lines left
/// out around them. No line is kept: a block says where its lines start in
/// each text.
DiffDocument _between(
  SourceDocument before,
  SourceDocument after,
  int context,
  String? path,
) {
  final n = _countOf(before);
  final m = _countOf(after);
  final changes = diffLineLists(SourceLines(before, n), SourceLines(after, m));
  final blocks = _Ints();
  final hunks = _Ints();
  void block(
    int kind,
    int a,
    int b,
    int old,
    int now,
    int inHunk,
    int place,
  ) {
    blocks
      ..add(kind)
      ..add(0)
      ..add(a)
      ..add(b)
      ..add(old)
      ..add(now)
      ..add(inHunk)
      ..add(place);
  }

  const stride = DiffDocument._stride;
  block(path == null ? _hiddenFile : _file, 0, 0, 0, 0, -1, 0);
  var prevOld = 0;
  var prevNew = 0;
  var largest = 1;
  var inFile = 0;
  for (var k = 0; k < changes.length;) {
    var last = k;
    while (last + 1 < changes.length &&
        changes[last + 1].oldStart - changes[last].oldEnd <= 2 * context) {
      last++;
    }
    final first = changes[k];
    final oldFrom = math.max(0, first.oldStart - context);
    final newFrom = first.newStart - (first.oldStart - oldFrom);
    final oldTo = math.min(n, changes[last].oldEnd + context);
    final newTo = changes[last].newEnd + (oldTo - changes[last].oldEnd);
    final hunkId = hunks.length ~/ DiffDocument._hs;
    hunks
      ..add(0)
      ..add(inFile)
      ..add(-1)
      ..add(blocks.length ~/ stride)
      ..add(0);
    final gap = oldFrom - prevOld;
    if (gap > 0) {
      block(_gap, gap, 0, prevOld + 1, prevNew + 1, hunkId, 0);
    }
    var place = 0;
    var i = oldFrom;
    var j = newFrom;
    void keep(int to) {
      if (to > i) {
        block(_context, to - i, 0, i + 1, j + 1, hunkId, place);
        place += to - i;
        j += to - i;
        i = to;
      }
    }

    for (var c = k; c <= last; c++) {
      final change = changes[c];
      keep(change.oldStart);
      final removed = change.oldEnd - i;
      final added = change.newEnd - j;
      block(_change, removed, added, i + 1, j + 1, hunkId, place);
      place += removed + added;
      i = change.oldEnd;
      j = change.newEnd;
    }
    keep(oldTo);
    hunks[hunkId * DiffDocument._hs + 4] = blocks.length ~/ stride;
    if (oldTo > oldFrom) {
      largest = math.max(largest, oldTo);
    }
    if (newTo > newFrom) {
      largest = math.max(largest, newTo);
    }
    prevOld = oldTo;
    prevNew = newTo;
    inFile++;
    k = last + 1;
  }
  if (n > prevOld) {
    block(_tail, n - prevOld, 0, prevOld + 1, prevNew + 1, -1, 0);
  }
  return DiffDocument._(
    null,
    Uint32List(0),
    blocks.done(),
    [_FileInfo(path, path, const [], 0)],
    hunks.done(),
    '$largest'.length,
    before,
    after,
  );
}

/// The lines of one side of a hunk of a patch, their signs taken off.
final class _PatchSide implements LineSource {
  _PatchSide(this.patch, this.map);

  final SourceDocument patch;

  /// The patch line of each line of the side.
  final Int32List map;

  @override
  int get lineCount => map.isEmpty ? 1 : map.length;

  @override
  String line(int index) => _strip(map.isEmpty ? '' : patch.line(map[index]));

  @override
  String readLine(int index) =>
      _strip(map.isEmpty ? '' : patch.readLine(map[index]));

  static String _strip(String text) => text.isEmpty ? text : text.substring(1);

  @override
  int lineLength(int index) {
    final length = map.isEmpty ? 0 : patch.lineLength(map[index]);
    return length == 0 ? 0 : length - 1;
  }
}
