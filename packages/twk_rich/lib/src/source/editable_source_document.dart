/// Text that is edited while it is shown: [EditableSourceDocument].
///
/// @docImport '../highlight/code_view.dart';
/// @docImport '../highlight/highlighter.dart';
/// @docImport 'source_document.dart';
library;

import 'dart:typed_data';

import 'checkpoints.dart';
import 'line_source.dart';
import 'line_tree.dart';
import 'piece_table.dart';

/// Source text that is edited in place, read by line as a [SourceDocument]
/// is.
///
/// The text is a piece table: what it began as and what is typed since are
/// two buffers, and an edit splits a piece and adds one, moving no text. The
/// lines are a B-tree of chunks of 32 to 64 lines that know their lengths,
/// so that a line, an offset or an edit is found by a descent of a few
/// nodes, and the leaves hold the states a [Highlighter] over the document
/// keeps at its checkpoints ([openCheckpoints]): an edit replaces the leaves
/// it reaches and shifts no array, so inserting or removing a line at the
/// top of a file of a hundred thousand lines touches as many nodes as it does
/// at the bottom ([lastEditNodes]).
///
/// A line break is `\n`, and a `\r` before it or at the end of the text is
/// not part of the line, as [SourceDocument] has it. An edit tells those who
/// [addEditListener] which lines it replaced, after the document is what it
/// became: a [CodeView] over the document shows the edit, with the
/// highlighting of the lines it changed lexed again from where it is
/// looked at.
///
/// ```dart
/// final doc = EditableSourceDocument('one\ntwo');
/// doc.replaceRange(3, 3, '!'); // "one!\ntwo"
/// doc.replaceRange(doc.lineStart(1), doc.lineStart(1), 'a\n');
/// doc.line(1); // 'a'
/// ```
final class EditableSourceDocument implements LineSource {
  /// A document of [text].
  EditableSourceDocument([String text = '']) : this._(text, _lengthsOf(text));

  EditableSourceDocument._(String text, Int32List lengths)
    : _table = PieceTable(text),
      _tree = LineTree(lengths, 0);

  /// How many lines' strings are kept.
  static const cacheLines = 1024;

  final PieceTable _table;
  final LineTree _tree;
  final _cache = <int, String>{};
  final _listeners = <void Function(LineEdit)>[];
  final _freeSlots = <int>[];
  var _version = 0;
  var _nodes = 0;
  var _made = 0;

  static Int32List _lengthsOf(String text) {
    var lines = 1;
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) == 0x0a) {
        lines++;
      }
    }
    final lengths = Int32List(lines);
    var line = 0;
    var from = 0;
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) == 0x0a) {
        lengths[line++] = i - from;
        from = i + 1;
      }
    }
    lengths[line] = text.length - from;
    return lengths;
  }

  /// How many edits the document has had.
  int get version => _version;

  /// How many nodes of the tree of lines the last edit looked at, and how
  /// many the lines it moved are: a count for tests to hold to a bound that
  /// does not grow with the text.
  int get lastEditNodes => _nodes;

  /// How many line strings were made for [line] and [readLine].
  int get linesMade => _made;

  /// How many levels the tree of lines has.
  int get treeHeight => _tree.height;

  /// How many leaves of lines the tree has.
  int get leafCount => _tree.leafCount;

  /// How many pieces the text is in.
  int get pieceCount => _table.pieceCount;

  /// The length of the text in UTF-16 code units, line breaks included.
  int get length => _table.length;

  /// The whole text, its line breaks as they are.
  String get text => _table.substring(0, _table.length);

  /// The text from [start] up to [end].
  String substring(int start, int end) => _table.substring(start, end);

  @override
  int get lineCount => _tree.lineCount;

  /// The offset line [line] starts at.
  int lineStart(int line) {
    RangeError.checkValidIndex(line, this, 'line', lineCount);
    return _tree.lineStart(line);
  }

  /// The line [offset] is in: the line whose break it is at, or the one it
  /// starts.
  int lineAt(int offset) {
    RangeError.checkValueInInterval(offset, 0, length, 'offset');
    return _tree.lineAt(offset);
  }

  @override
  String line(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final kept = _cache.remove(index);
    if (kept != null) {
      _cache[index] = kept;
      return kept;
    }
    final made = _make(index);
    _cache[index] = made;
    if (_cache.length > cacheLines) {
      _cache.remove(_cache.keys.first);
    }
    return made;
  }

  @override
  String readLine(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    return _cache[index] ?? _make(index);
  }

  String _make(int index) {
    final start = _tree.lineStart(index);
    var end = start + _tree.lineLength(index);
    if (end > start && _table.codeUnitAt(end - 1) == 0x0d) {
      end--;
    }
    _made++;
    return _table.substring(start, end);
  }

  @override
  int lineLength(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final raw = _tree.lineLength(index);
    if (raw > 0 &&
        _table.codeUnitAt(_tree.lineStart(index) + raw - 1) == 0x0d) {
      return raw - 1;
    }
    return raw;
  }

  /// Replaces the text from [start] up to [end] with [text], and tells the
  /// listeners which lines it replaced.
  void replaceRange(int start, int end, String text) {
    RangeError.checkValidRange(start, end, length);
    _tree.resetTouched();
    final first = _tree.lineAt(start);
    final firstStart = _tree.lineStarted;
    final head = start - firstStart;
    // an insertion has its first line for its last, found already
    final last = end == start ? first : _tree.lineAt(end);
    final tail = end == start
        ? firstStart + _tree.lineLengthOf - end
        : _tree.lineStarted + _tree.lineLengthOf - end;
    var breaks = 0;
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) == 0x0a) {
        breaks++;
      }
    }
    final lengths = Int32List(breaks + 1);
    var line = 0;
    var from = 0;
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) == 0x0a) {
        lengths[line++] = i - from;
        from = i + 1;
      }
    }
    lengths[line] = text.length - from;
    lengths[0] += head;
    lengths[breaks] += tail;
    final splice = _tree.replace(first, last + 1, lengths);
    _nodes = _tree.nodesTouched;
    _table.replace(start, end, text);
    _version++;
    _cache.clear();
    final edit = LineEdit(first, last + 1, breaks + 1, leaf: splice);
    for (final listener in List.of(_listeners)) {
      listener(edit);
    }
  }

  /// Puts [text] in at [offset].
  void insert(int offset, String text) => replaceRange(offset, offset, text);

  /// Takes out the text from [start] up to [end].
  void remove(int start, int end) => replaceRange(start, end, '');

  /// Calls [listener] after each edit with the lines it replaced, in the
  /// order the listeners were added.
  void addEditListener(void Function(LineEdit edit) listener) =>
      _listeners.add(listener);

  /// Stops calling [listener].
  void removeEditListener(void Function(LineEdit edit) listener) =>
      _listeners.remove(listener);

  /// Checkpoints for a [Highlighter] kept on the leaves of the lines: a
  /// store of its own, which [CheckpointStore.release] gives back.
  CheckpointStore openCheckpoints() {
    final slot = _freeSlots.isEmpty
        ? _tree.addSlot()
        : _tree.addSlot(_freeSlots.removeLast());
    return _LeafCheckpoints(this, slot);
  }

  /// Throws a [StateError] where what the document keeps is not what it
  /// should: a count of the tree, or the lines of the tree and the text
  /// disagreeing about the length.
  void checkInvariants() {
    _tree.check();
    if (_tree.length != _table.length) {
      throw StateError('lines ${_tree.length} of ${_table.length}');
    }
  }
}

final class _LeafCheckpoints implements CheckpointStore {
  _LeafCheckpoints(this._doc, this._slot);

  final EditableSourceDocument _doc;
  final int _slot;
  var _released = false;

  LineTree get _tree => _doc._tree;

  @override
  int get length => _tree.leafCount;

  @override
  int lineOf(int k) => _tree.leafLine(k);

  @override
  int indexOf(int line) => _tree.leafOf(line);

  @override
  int operator [](int k) => _tree.state(k, _slot);

  @override
  void operator []=(int k, int state) => _tree.setState(k, _slot, state);

  @override
  CheckpointEdit edited(LineEdit edit) {
    final splice = edit.leaf;
    return CheckpointEdit(
      head: splice.first + 1,
      barrier: splice.first + splice.added,
      from: splice.first + splice.removed,
      moved: splice.added - splice.removed,
    );
  }

  @override
  void release() {
    if (!_released) {
      _released = true;
      _doc._freeSlots.add(_slot);
    }
  }
}
