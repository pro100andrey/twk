/// The lists a streaming parser shares between the versions of an open
/// block, so that a version costs what was added to it and not its length:
/// [ForkList], [SharedList] and [CodeLines].
library;

import 'dart:collection' show ListBase;

/// The elements a [ForkList] copied from the list it was made of since the
/// program started: what a test reads to see that a copy of the parser
/// costs what it adds.
var copiedElements = 0;

/// The elements the comparison of two versions of a list, table or code
/// block of a stream has looked at since the program started.
var comparedElements = 0;

/// The lines [CodeLines.text] has joined since the program started.
var joinedLines = 0;

/// The items of lists that the conversion of a list has visited since the
/// program started.
var visitedItems = 0;

/// The code units of the text of an open paragraph that the parser has
/// joined from its lines since the program started.
var joinedUnits = 0;

/// The code units of text that a stream has copied to hold one line that
/// grows, since the program started: the nodes of a paragraph's text made
/// one (the texts of the inlines that run on), the tail line given to a
/// parser whole or extended.
var copiedUnits = 0;

/// The times the parser has looked at what a syntax adds to CommonMark with
/// GFM since the program started: a block quote checked for an alert marker,
/// a line offered to a block extension. A parse with no syntax adds none.
var syntaxProbes = 0;

/// The code units that the search for the closing `$` of an inline formula
/// has looked at since the program started.
var mathSteps = 0;

/// The steps of the numbering of footnotes since the program started: each
/// reference looked at and each definition taken from the worklist.
var footnoteSteps = 0;

/// The nodes (blocks, list items) a `MarkdownDocument` has looked up or
/// made the rows of since the program started.
var visitedNodes = 0;

/// The rows a `MarkdownDocument` has put in a list or looked at to find
/// what changed since the program started.
var copiedRows = 0;

/// The lines a `MarkdownDocument` has given to a highlighter since the
/// program started.
var fedLines = 0;

/// The rows of tables a `MarkdownDocument` has taken into the measure of
/// their columns since the program started.
var foldedRows = 0;

/// A list that starts as a view of the first elements of another, which
/// only the parser's own appends change, and copies them only where one of
/// them is changed.
///
/// What the open blocks of a parser keep ([fork]ed for the copy that reads
/// a line more of text): the copy reads the shared elements through, adds
/// to a list of its own and leaves the original as it was.
final class ForkList<T> extends ListBase<T> {
  /// An empty list.
  ForkList();

  ForkList._(ForkList<T> this._base, this._baseLength);

  /// The elements [_base] had when this was made, up to [_baseLength];
  /// null once copied or where there are none.
  ForkList<T>? _base;
  var _baseLength = 0;
  final _own = <T>[];

  /// A list of the elements of this, but the last where [dropLast]: those
  /// are not copied, and what is added to either does not show in the
  /// other. Valid while the elements of this up to its length now are not
  /// changed.
  ForkList<T> fork({bool dropLast = false}) {
    final count = length - (dropLast ? 1 : 0);
    return count == 0 ? ForkList<T>() : ForkList<T>._(this, count);
  }

  @override
  int get length => _baseLength + _own.length;

  @override
  set length(int length) {
    if (length > this.length) {
      throw UnsupportedError('a ForkList does not grow but by add');
    }
    if (length >= _baseLength) {
      _own.length = length - _baseLength;
    } else {
      _own.clear();
      _baseLength = length;
    }
  }

  @override
  T operator [](int index) {
    RangeError.checkValidIndex(index, this);
    return index < _baseLength ? _base![index] : _own[index - _baseLength];
  }

  @override
  void operator []=(int index, T value) {
    RangeError.checkValidIndex(index, this);
    if (index < _baseLength) {
      _copyBase();
    }
    _own[index - _baseLength] = value;
  }

  @override
  void add(T element) => _own.add(element);

  void _copyBase() {
    final base = _base;
    if (base != null) {
      copiedElements += _baseLength;
      _own.insertAll(0, [for (var k = 0; k < _baseLength; k++) base[k]]);
    }
    _base = null;
    _baseLength = 0;
  }
}

/// The first [shared] elements of [backing], which only grows, then
/// [extra]: a list as it was when made, unmodifiable, of which what a later
/// version has the same of is the very elements of [backing].
///
/// How an `MdTable` and an `MdList` that stream in hold their finished rows
/// and items once, whatever number of versions of them are read. Two of
/// them over one [backing] are equal in the elements before the shorter's
/// [shared], so that comparing them costs what differs.
final class SharedList<T> extends ListBase<T> {
  /// The first [shared] elements of [backing] from [from], then [extra].
  SharedList(
    this.backing,
    this.shared, [
    this.extra = const [],
    this.from = 0,
  ]);

  /// The index in [backing] of the first element.
  final int from;

  /// The list the elements are shared from.
  final List<T> backing;

  /// How many of [backing]'s first elements this holds.
  final int shared;

  /// The elements after those.
  final List<T> extra;

  @override
  int get length => shared + extra.length;

  @override
  set length(int length) =>
      throw UnsupportedError('a SharedList is unmodifiable');

  @override
  T operator [](int index) {
    RangeError.checkValidIndex(index, this);
    return index < shared ? backing[from + index] : extra[index - shared];
  }

  @override
  void operator []=(int index, T value) =>
      throw UnsupportedError('a SharedList is unmodifiable');

  @override
  void add(T element) => throw UnsupportedError('a SharedList is unmodifiable');
}

/// The lines of the code of an open code block: the first [_shared] of
/// [_backing] from [_from], the list the block's parser keeps, which only
/// grows, then [_extra], the lines a copy of the parser has after those.
///
/// What an `MdCodeBlock` of a stream holds in place of a string, so that
/// the code is joined when it is asked for and not for each piece of text
/// that comes, and a reader that has the lines it saw reads those added
/// since.
final class CodeLines {
  /// The `shared` lines of `backing` from `from`, then `extra`.
  CodeLines(this._backing, this._from, this._shared, this._extra);

  final List<String> _backing;
  final int _from;
  final int _shared;
  final List<String> _extra;

  String? _text;

  /// The list of lines the first of these are, which only grows: what
  /// every version of one block shares.
  Object get backing => _backing;

  /// How many lines there are.
  int get length => _shared + _extra.length;

  /// How many of the lines are those of the block's own list, which no
  /// text added later changes: the others, of the line after the last line
  /// ending, may.
  int get finished => _shared;

  /// The line [index], without its line ending.
  String operator [](int index) =>
      index < _shared ? _backing[_from + index] : _extra[index - _shared];

  /// The lines joined, each with its line feed.
  String get text {
    final known = _text;
    if (known != null) {
      return known;
    }
    joinedLines += length;
    final out = StringBuffer();
    for (var k = 0; k < length; k++) {
      out
        ..write(this[k])
        ..writeCharCode(0x0A);
    }
    return _text = out.toString();
  }

  /// The lines from [start] on, each with its line feed.
  Iterable<String> linesFrom(int start) sync* {
    for (var k = start; k < length; k++) {
      yield '${this[k]}\n';
    }
  }

  /// Whether [other] has the same lines; a line is compared where one of
  /// the two did not have it from the list of both.
  bool sameAs(CodeLines other) {
    if (length != other.length) {
      return false;
    }
    var k = 0;
    if (identical(_backing, other._backing) && _from == other._from) {
      k = _shared < other._shared ? _shared : other._shared;
    }
    for (; k < length; k++) {
      comparedElements++;
      if (this[k] != other[k]) {
        return false;
      }
    }
    return true;
  }
}
