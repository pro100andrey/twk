/// The block structure of Markdown, line by line: [BlockParser].
library;

import 'dart:typed_data';

import 'inlines.dart';
import 'nodes.dart';
import 'streamed.dart';
import 'syntax.dart';

/// A top-level block of a document converted: the block, null for a
/// paragraph of link reference definitions alone or a footnote definition,
/// the definitions in it, in order, and the footnote it defines, null for
/// any other block.
typedef Converted = ({
  MdBlock? block,
  List<MdDefinition> definitions,
  MdFootnoteDefinition? footnote,
});

/// How many block quotes and list items a block can be in, itself counted:
/// a `>` or list marker that would start one deeper is text.
const maxNesting = 32;

/// Parses Markdown into blocks one line at a time, after CommonMark's
/// algorithm, with GFM's tables and task list items. HTML blocks are
/// paragraphs; the link reference definitions a paragraph starts with are
/// taken out of it.
///
/// A block quote or list item starts only within fewer than [maxNesting]
/// of them; deeper, its marker is text. A document of nothing but `>`
/// would otherwise nest as deep as it is long, past what the stack holds
/// for the passes that walk the blocks.
///
/// A closed block stays as it is whatever lines are added later.
final class BlockParser {
  /// A parser of no lines yet.
  ///
  /// With a [syntax], the lines are read by it as well: its alerts and the
  /// blocks and inlines of its extensions. Without one, or with one that
  /// has none of them, the parser takes the steps CommonMark with GFM does.
  BlockParser([MarkdownSyntax? syntax])
    : this._(
        <int, InlineMemo>{},
        _Block(_Kind.document, 0, null),
        syntax,
        copied: false,
      );

  BlockParser._(
    this._memos,
    this._document,
    this._syntax, {
    required this._copied,
  }) : _alerts = _syntax?.alerts ?? false,
       _footnotes = _syntax?.footnotes ?? false,
       _definitionLists = _syntax?.definitionLists ?? false,
       _math = _syntax?.math ?? false,
       _blockTriggers = _syntax?.blockTriggers,
       _inlineSyntax =
           _syntax != null &&
               (_syntax.inlineTriggers != null ||
                   _syntax.footnotes ||
                   _syntax.math)
           ? _syntax
           : null;

  /// What the lines are read by; null for CommonMark with GFM alone.
  final MarkdownSyntax? _syntax;

  /// Whether a block quote that starts with `[!NOTE]` is an alert.
  final bool _alerts;

  /// Whether `[^label]:` opens a footnote definition.
  final bool _footnotes;

  /// Whether `Term` and `: definition` make a definition list.
  final bool _definitionLists;

  /// Whether `$$` alone on a line opens a block of mathematics: fenced
  /// code of the fence `$$`, made into an [MdMathBlock].
  final bool _math;

  /// The first characters of lines that a block extension may open with;
  /// null where there is no extension.
  final Uint8List? _blockTriggers;

  /// The syntax where it has inline extensions, that the inlines are parsed
  /// by; null where it has none.
  final MarkdownSyntax? _inlineSyntax;

  /// What the inlines of the paragraphs parsed last keep for the next, by
  /// the line each starts on: the text of an open paragraph, made again as
  /// lines stream in, is parsed from where it stopped changing. One for
  /// each paragraph, so that the first paragraph of an open list item and
  /// the open one after it do not take each other's. Shared with the
  /// parser's copies, whose paragraphs are the original's or new ones that
  /// start on the same line again at each copy; a memo is only a guess at
  /// where a text goes on from the last, checked against it.
  final Map<int, InlineMemo> _memos;

  /// Whether this is a [copy], which reads what the original keeps but
  /// closes blocks for the reading alone and lets go of nothing.
  final bool _copied;

  /// The memo of the paragraph that starts on [line].
  InlineMemo _memoOf(int line) => _memos[line] ??= InlineMemo();

  void _dropMemo(int line) {
    if (!_copied) {
      _memos.remove(line);
    }
  }

  final _Block _document;
  late _Block _tip = _document;
  late _Block _oldTip = _document;
  late _Block _lastMatched = _document;
  var _allClosed = true;

  var _headingCount = 0;
  final _bornHeadings = <String>[];

  var _line = '';
  var _lineNumber = -1;
  var _offset = 0;
  var _column = 0;
  var _nextNonspace = 0;
  var _nextNonspaceColumn = 0;
  var _indent = 0;
  var _indented = false;
  var _blank = false;
  var _partiallyConsumedTab = false;

  /// The line each top-level block starts on, counting from 0.
  List<int> get starts => [for (final block in _document.children) block.start];

  /// How many headings, setext ones too, the lines added made, those a
  /// [copy] made counted: a number that a document of the same headings
  /// has again, and that grows by the heading each line makes.
  int get headingCount => _headingCount;

  /// The headings, by level and text, that this [copy] made after the
  /// lines of the parser it was copied from: the text of the line
  /// after the last line ending, which more text may change.
  List<String> get bornHeadings => _bornHeadings;

  /// How many of the top-level blocks, from the first, are closed: all but
  /// the last, and the last too when no line can continue it.
  int get closed {
    final blocks = _document.children;
    return blocks.isNotEmpty && blocks.last.open
        ? blocks.length - 1
        : blocks.length;
  }

  /// How many of the blocks of the document no line after the ones added
  /// changes: [closed], but for a definition list that the paragraph of one
  /// line after it may still join, as a term of its own, when the next
  /// line is a definition.
  int get settleable {
    final done = closed;
    if (!_definitionLists || done == 0) {
      return done;
    }
    final blocks = _document.children;
    if (done < blocks.length && blocks[done - 1].kind == _Kind.deflist) {
      final next = blocks[done];
      if (next.kind == _Kind.paragraph && next.lines.length == 1) {
        return done - 1;
      }
    }
    return done;
  }

  /// Parses [line], which has no line ending.
  void add(String line) {
    _lineNumber++;
    _line = line;
    _offset = 0;
    _column = 0;
    _blank = false;
    _partiallyConsumedTab = false;
    _oldTip = _tip;

    var container = _document;
    matching:
    while (true) {
      final last = container.lastChild;
      if (last == null || !last.open) {
        break;
      }
      container = last;
      _findNextNonspace();
      switch (_continue(container)) {
        case _Match.yes:
          continue;
        case _Match.no:
          container = container.parent!;
          break matching;
        case _Match.done:
          return;
      }
    }

    _allClosed = identical(container, _oldTip);
    _lastMatched = container;
    var matchedLeaf =
        container.kind == _Kind.code || container.kind == _Kind.custom;
    var startedBlock = false;
    while (!matchedLeaf) {
      _findNextNonspace();
      if (!_indented && !_maybeSpecial()) {
        _advanceNextNonspace();
        break;
      }
      final started = _start(container);
      if (started == _Match.no) {
        _advanceNextNonspace();
        break;
      }
      container = _tip;
      startedBlock = true;
      matchedLeaf = started == _Match.done;
    }

    if (!_allClosed && !_blank && _tip.kind == _Kind.paragraph) {
      _addLine();
    } else {
      _closeUnmatched();
      switch (container.kind) {
        case _Kind.code || _Kind.paragraph || _Kind.custom:
          _addLine();
        case _Kind.table:
          if (_offset < _line.length && !_blank) {
            container.cells.add(
              _cells(_line.substring(_offset), container.columns),
            );
          }
        case _Kind.document ||
            _Kind.blockQuote ||
            _Kind.list ||
            _Kind.item ||
            _Kind.footnote ||
            _Kind.deflist ||
            _Kind.definition ||
            _Kind.term ||
            _Kind.heading ||
            _Kind.thematicBreak:
          if (_offset < _line.length && !_blank) {
            _addChild(_Kind.paragraph);
            _advanceNextNonspace();
            _addLine();
          }
      }
    }
    // a line with nothing left after the containers' prefixes (a `>` alone)
    // is blank, not content, for the blocks in the quote it is in: it
    // counts only for the quote and the blocks around it (CommonMark has a
    // quote not end with a blank line, but what it holds does)
    final fenced = _tip.kind == _Kind.code && _tip.fenced;
    final written = _line.codeUnits.any((c) => !_isSpaceOrTab(c));
    if (fenced || (written && (!_blank || startedBlock))) {
      _tip.touch(_lineNumber);
    } else if (written) {
      for (_Block? b = _tip; b != null; b = b.parent) {
        if (b.kind == _Kind.blockQuote) {
          b.touch(_lineNumber);
          break;
        }
      }
    }
  }

  /// The blocks of the lines added, one for each of [starts].
  ///
  /// A closed block is converted once: asked again, it is the very block it
  /// was.
  List<Converted> finish() => [
    for (final block in _document.children) _convertTop(block),
  ];

  /// A parser in the state of this one: lines added to either leave the
  /// other as it is. The two share the closed blocks, which no line
  /// changes, so this costs the open ones.
  BlockParser copy() {
    final copy =
        BlockParser._(
            _memos,
            _Block(
              _Kind.document,
              0,
              null,
              children: _document.children.fork(
                dropLast: _document.lastChild?.open ?? false,
              ),
            ),
            _syntax,
            copied: true,
          )
          .._lineNumber = _lineNumber
          .._allClosed = true
          .._headingCount = _headingCount;
    var from = _document;
    var to = copy._document;
    while (true) {
      final last = from.lastChild;
      if (last == null || !last.open) {
        break;
      }
      final open = last._copy(to);
      to.children.add(open);
      from = last;
      to = open;
    }
    assert(identical(from, _tip), 'the tip is not the deepest open block');
    return copy
      .._tip = to
      .._oldTip = to
      .._lastMatched = to;
  }

  /// Whether the line added last, which has no line ending yet, goes on as
  /// the text of the paragraph it is in when more of it comes
  /// ([extend]): it is the one line of a paragraph of the top level, long
  /// enough that what the start of a line is read by (a marker, a fence, a
  /// rule, a heading, an HTML tag) is settled, and not a definition's.
  bool get extendable {
    final tip = _tip;
    if (tip.kind != _Kind.paragraph ||
        tip.parent != _document ||
        tip.lines.length != 1 ||
        tip.start != _lineNumber ||
        tip.skipped != 0 ||
        _blockTriggers != null ||
        _syntax?.inlineTriggers != null) {
      return false;
    }
    final line = tip.lines.first;
    return line.length >= _extendableAt &&
        _cannotStartWithDefinition(tip.lines);
  }

  /// Goes on with the line added last, which [extendable] held to be
  /// extendable, with [more] of it: the same as adding the whole line
  /// again, but the text of the paragraph before the window of its memo
  /// is dropped, so that this costs [more] and the window, not the line.
  void extend(String more) {
    final tip = _tip;
    assert(extendable || tip.skipped > 0, 'a line that cannot be extended');
    var line = tip.lines.first;
    final keep = _memos[tip.start]?.keepFrom ?? 0;
    if (keep > tip.skipped) {
      line = line.substring(keep - tip.skipped);
      tip.skipped = keep;
    }
    copiedUnits += line.length + more.length;
    tip.lines[0] = line + more;
  }

  /// Drops the first [count] top-level blocks, which are [closed]: what
  /// [starts] and [finish] give begins after them.
  void forget(int count) {
    assert(count <= closed, 'an open block forgotten');
    _document.children.removeRange(0, count);
  }

  int _peek(int at) => at < _line.length ? _line.codeUnitAt(at) : -1;

  bool _isSpaceOrTab(int c) => c == _space || c == _tab;

  void _findNextNonspace() {
    var k = _offset;
    var columns = _column;
    var c = _peek(k);
    while (_isSpaceOrTab(c)) {
      columns += c == _space ? 1 : 4 - columns % 4;
      c = _peek(++k);
    }
    _blank = c < 0;
    _nextNonspace = k;
    _nextNonspaceColumn = columns;
    _indent = columns - _column;
    _indented = _indent >= 4;
  }

  void _advanceNextNonspace() {
    _offset = _nextNonspace;
    _column = _nextNonspaceColumn;
    _partiallyConsumedTab = false;
  }

  /// Moves past [count] characters or, when [columns], [count] columns, of
  /// which a tab may cover several.
  void _advanceOffset(int count, {bool columns = false}) {
    var left = count;
    while (left > 0 && _offset < _line.length) {
      if (_line.codeUnitAt(_offset) == _tab) {
        final toTab = 4 - _column % 4;
        if (columns) {
          _partiallyConsumedTab = toTab > left;
          final advance = toTab > left ? left : toTab;
          _column += advance;
          _offset += _partiallyConsumedTab ? 0 : 1;
          left -= advance;
        } else {
          _partiallyConsumedTab = false;
          _column += toTab;
          _offset++;
          left--;
        }
      } else {
        _partiallyConsumedTab = false;
        _offset++;
        _column++;
        left--;
      }
    }
  }

  void _addLine() {
    if (_partiallyConsumedTab) {
      _offset++;
      final toTab = 4 - _column % 4;
      _tip.lines.add(' ' * toTab + _line.substring(_offset));
    } else {
      _tip.lines.add(_line.substring(_offset));
    }
  }

  _Block _addChild(_Kind kind, {int? start}) {
    while (!_tip.canContain(kind)) {
      _close(_tip);
    }
    final block = _Block(
      kind,
      start ?? _lineNumber,
      _tip,
      temporary: _copied,
    );
    _tip.children.add(block);
    return _tip = block;
  }

  void _close(_Block block) {
    block.open = false;
    _tip = block.parent!;
  }

  void _closeUnmatched() {
    if (!_allClosed) {
      while (!identical(_oldTip, _lastMatched)) {
        final parent = _oldTip.parent!;
        _close(_oldTip);
        _oldTip = parent;
      }
      _allClosed = true;
    }
  }

  /// Replaces [old] with [block] among the children of its parent.
  void _replace(_Block old, _Block block) {
    final siblings = old.parent!.children;
    siblings[siblings.lastIndexOf(old)] = block;
    old.open = false;
    _tip = block;
  }

  bool _maybeSpecial() => switch (_peek(_nextNonspace)) {
    0x23 || 0x60 || 0x7E || 0x2A || 0x2B || 0x5F || 0x3D || 0x3E => true,
    0x2D || 0x7C || 0x3A => true,
    0x24 => _math,
    final c => (c >= 0x30 && c <= 0x39) || _isBlockTrigger(c),
  };

  /// Whether a block extension has the character [c] as a trigger: one
  /// null test where there is none.
  bool _isBlockTrigger(int c) {
    final triggers = _blockTriggers;
    return triggers != null && c >= 0 && c < 128 && triggers[c] != 0;
  }

  _Match _continue(_Block block) {
    switch (block.kind) {
      case _Kind.document || _Kind.list || _Kind.deflist:
        return _Match.yes;
      case _Kind.footnote || _Kind.definition:
        // indented to the content, as an item of a list is; a blank line
        // goes on one that has a block
        if (_blank) {
          if (block.children.isEmpty) {
            return _Match.no;
          }
          _advanceNextNonspace();
        } else if (_indent >= (block.kind == _Kind.footnote ? 4 : 2)) {
          _advanceOffset(
            block.kind == _Kind.footnote ? 4 : 2,
            columns: true,
          );
        } else {
          return _Match.no;
        }
        return _Match.yes;
      case _Kind.term:
        return _Match.no;
      case _Kind.blockQuote:
        if (_indented || _peek(_nextNonspace) != 0x3E) {
          return _Match.no;
        }
        _advanceNextNonspace();
        _advanceOffset(1);
        if (_isSpaceOrTab(_peek(_offset))) {
          _advanceOffset(1, columns: true);
        }
        return _Match.yes;
      case _Kind.item:
        final width = block.list!.markerOffset + block.list!.padding;
        if (_blank) {
          if (block.children.isEmpty) {
            return _Match.no;
          }
          _advanceNextNonspace();
        } else if (_indent >= width) {
          _advanceOffset(width, columns: true);
        } else {
          return _Match.no;
        }
        return _Match.yes;
      case _Kind.heading || _Kind.thematicBreak:
        return _Match.no;
      case _Kind.code:
        if (block.fenced) {
          if (_indent <= 3 && _closingFence(block)) {
            block.touch(_lineNumber);
            _close(block);
            return _Match.done;
          }
          for (var k = block.fenceOffset; k > 0; k--) {
            if (!_isSpaceOrTab(_peek(_offset))) {
              break;
            }
            _advanceOffset(1, columns: true);
          }
        } else if (_indent >= 4) {
          _advanceOffset(4, columns: true);
        } else if (_blank) {
          _advanceNextNonspace();
        } else {
          return _Match.no;
        }
        return _Match.yes;
      case _Kind.paragraph || _Kind.table:
        return _blank ? _Match.no : _Match.yes;
      case _Kind.custom:
        final extension = block.extension!;
        syntaxProbes++;
        if (_indented ||
            !extension.continues(block.lines, _line.substring(_offset))) {
          return _Match.no;
        }
        return _Match.yes;
    }
  }

  bool _closingFence(_Block code) {
    var k = _nextNonspace;
    while (_peek(k) == code.fenceChar) {
      k++;
    }
    if (k - _nextNonspace < code.fenceLength) {
      return false;
    }
    while (_isSpaceOrTab(_peek(k))) {
      k++;
    }
    return k == _line.length;
  }

  /// Starts the block the line opens with, if any: [_Match.yes] for a
  /// container that more blocks may start in, [_Match.done] for a leaf.
  _Match _start(_Block container) {
    final c = _peek(_nextNonspace);
    final nests = container.nesting < maxNesting;
    if (!_indented) {
      if (c == 0x3E && nests) {
        _advanceNextNonspace();
        _advanceOffset(1);
        if (_isSpaceOrTab(_peek(_offset))) {
          _advanceOffset(1, columns: true);
        }
        _closeUnmatched();
        _addChild(_Kind.blockQuote);
        return _Match.yes;
      }
      if (c == 0x23 && _atxHeading()) {
        return _Match.done;
      }
      if ((c == 0x60 || c == 0x7E) && _fence(c)) {
        return _Match.done;
      }
      if (c == 0x24 && _math && _mathFence()) {
        return _Match.done;
      }
      if (container.kind == _Kind.paragraph &&
          (c == 0x3D || c == 0x2D) &&
          _setextHeading(container)) {
        return _Match.done;
      }
      if ((c == 0x2A || c == 0x5F || c == 0x2D) && _thematicBreak(c)) {
        _closeUnmatched();
        _addChild(_Kind.thematicBreak);
        _advanceOffset(_line.length - _offset);
        return _Match.done;
      }
    }
    if (nests && (!_indented || container.kind == _Kind.list)) {
      final list = _listMarker(container);
      if (list != null) {
        _closeUnmatched();
        if (_tip.kind != _Kind.list || !_tip.list!.matches(list)) {
          _addChild(_Kind.list).list = list;
        }
        _addChild(_Kind.item).list = list;
        return _Match.yes;
      }
    }
    if (_indented && _tip.kind != _Kind.paragraph && !_blank) {
      _advanceOffset(4, columns: true);
      _closeUnmatched();
      _addChild(_Kind.code);
      return _Match.done;
    }
    if (!_indented && container.kind == _Kind.paragraph && _table(container)) {
      return _Match.done;
    }
    if (!_indented && c == 0x3A && _definitionLists && _definition(container)) {
      return _Match.yes;
    }
    if (!_indented &&
        c == 0x5B &&
        _footnotes &&
        container.kind == _Kind.document &&
        nests &&
        _footnote()) {
      return _Match.yes;
    }
    if (_isBlockTrigger(c) &&
        !_indented &&
        _syntax!.blockExtensions.isNotEmpty &&
        _extension(container)) {
      return _Match.done;
    }
    return _Match.no;
  }

  /// Opens a footnote definition, `[^label]:`, at the top of the document:
  /// the lines after it, indented four columns, are its blocks. A line like
  /// it inside a block, or a footnote, is text.
  bool _footnote() {
    syntaxProbes++;
    final at = _nextNonspace;
    if (_peek(at + 1) != 0x5E) {
      return false;
    }
    var k = at + 2;
    while (k < _line.length) {
      final d = _line.codeUnitAt(k);
      if (d == 0x5D) {
        break;
      }
      if (d == 0x5B || d == _space || d == _tab) {
        return false;
      }
      k++;
    }
    if (k == at + 2 || _peek(k + 1) != 0x3A) {
      return false;
    }
    final label = _line.substring(at + 2, k);
    _advanceNextNonspace();
    _advanceOffset(k + 2 - _offset);
    if (_isSpaceOrTab(_peek(_offset))) {
      _advanceOffset(1, columns: true);
    }
    _closeUnmatched();
    _addChild(_Kind.footnote).label = label;
    return true;
  }

  /// Opens a definition, `: text`, of the term that is the last line of
  /// the open paragraph [container], or of the term of the definition list
  /// [container] is: there is no other way to a definition list, so that a
  /// blank line after a paragraph settles it.
  bool _definition(_Block container) {
    if (container.kind != _Kind.paragraph && container.kind != _Kind.deflist) {
      return false;
    }
    syntaxProbes++;
    final at = _nextNonspace;
    if (container.nesting >= maxNesting || !_isSpaceOrTab(_peek(at + 1))) {
      return false;
    }
    var k = at + 2;
    while (k < _line.length && _isSpaceOrTab(_line.codeUnitAt(k))) {
      k++;
    }
    if (k == _line.length) {
      return false;
    }
    _closeUnmatched();
    if (container.kind == _Kind.paragraph) {
      final termLine = container.lines.last;
      final siblings = container.parent!.children;
      final before = siblings.length - 2;
      if (container.lines.length == 1 &&
          identical(container.parent, _document) &&
          before >= 0 &&
          identical(siblings.last, container) &&
          siblings[before].kind == _Kind.deflist &&
          !siblings[before].open) {
        // the term of a definition list that the document has just before:
        // another of its terms, so that the list is one
        var list = siblings[before];
        if (_copied && !list.temporary) {
          // the list of the parser this one was copied from is not
          // changed: its copy is
          list = list._copy(_document);
          siblings[before] = list;
        }
        siblings.removeLast();
        container.open = false;
        list
          ..open = true
          ..converted = null
          ..end = _lineNumber - 1;
        _tip = list;
        list.children.add(
          _Block(_Kind.term, _lineNumber - 1, list, temporary: _copied)
            ..lines.add(termLine.trim())
            ..open = false,
        );
      } else {
        final list = _Block(
          _Kind.deflist,
          _lineNumber - 1,
          container.parent,
          temporary: _copied,
        );
        if (container.lines.length == 1) {
          _replace(container, list);
        } else {
          container
            ..lines.removeLast()
            ..end = _lineNumber - 2;
          _close(container);
          container.parent!.children.add(list);
          _tip = list;
        }
        list.children.add(
          _Block(_Kind.term, list.start, list, temporary: _copied)
            ..lines.add(termLine.trim())
            ..open = false,
        );
      }
    }
    _advanceNextNonspace();
    _advanceOffset(1);
    if (_isSpaceOrTab(_peek(_offset))) {
      _advanceOffset(1, columns: true);
    }
    _addChild(_Kind.definition);
    return true;
  }

  void _madeHeading(int level, String text) {
    _headingCount++;
    if (_copied) {
      _bornHeadings.add('$level $text');
    }
  }

  bool _atxHeading() {
    var k = _nextNonspace;
    while (_peek(k) == 0x23) {
      k++;
    }
    final level = k - _nextNonspace;
    if (level > 6 || (k < _line.length && !_isSpaceOrTab(_peek(k)))) {
      return false;
    }
    while (_isSpaceOrTab(_peek(k))) {
      k++;
    }
    _advanceNextNonspace();
    _advanceOffset(k - _offset);
    _closeUnmatched();
    final text = _stripClosingSequence(_line, _offset);
    _addChild(_Kind.heading)
      ..level = level
      ..lines.add(text);
    _madeHeading(level, text);
    _advanceOffset(_line.length - _offset);
    return true;
  }

  bool _fence(int c) {
    var k = _nextNonspace;
    while (_peek(k) == c) {
      k++;
    }
    final length = k - _nextNonspace;
    if (length < 3 || (c == 0x60 && _line.indexOf('`', k) >= 0)) {
      return false;
    }
    _closeUnmatched();
    _addChild(_Kind.code)
      ..fenced = true
      ..fenceChar = c
      ..fenceLength = length
      ..fenceOffset = _indent;
    _advanceNextNonspace();
    _advanceOffset(length);
    return true;
  }

  /// Opens a block of mathematics on a line of `$$` and blanks: fenced
  /// code of the fence `$$`, whose lines [_mathOf] makes the formula of.
  bool _mathFence() {
    syntaxProbes++;
    final k = _nextNonspace;
    if (_peek(k + 1) != 0x24) {
      return false;
    }
    for (var j = k + 2; j < _line.length; j++) {
      if (!_isSpaceOrTab(_line.codeUnitAt(j))) {
        return false;
      }
    }
    _closeUnmatched();
    _addChild(_Kind.code)
      ..fenced = true
      ..fenceChar = 0x24
      ..fenceLength = 2
      ..fenceOffset = _indent;
    _advanceNextNonspace();
    _advanceOffset(2);
    return true;
  }

  bool _setextHeading(_Block paragraph) {
    final c = _peek(_nextNonspace);
    var k = _nextNonspace;
    while (_peek(k) == c) {
      k++;
    }
    while (_isSpaceOrTab(_peek(k))) {
      k++;
    }
    if (k < _line.length) {
      return false;
    }
    final definitions = <MdDefinition>[];
    final text = _takeDefinitions(
      _trim(paragraph.lines),
      definitions,
      footnotes: _footnotes,
    );
    if (text.isEmpty) {
      return false;
    }
    _closeUnmatched();
    _replace(
      paragraph,
      _Block(
          _Kind.heading,
          paragraph.start,
          paragraph.parent,
          temporary: _copied,
        )
        ..level = c == 0x3D ? 1 : 2
        ..lines.add(text)
        ..definitions.addAll(definitions),
    );
    _madeHeading(c == 0x3D ? 1 : 2, text);
    _advanceOffset(_line.length - _offset);
    return true;
  }

  /// Opens the block of an extension on this line, where one does.
  bool _extension(_Block container) {
    syntaxProbes++;
    final extension = _syntax!.blockOpening(
      _line,
      _nextNonspace,
      inParagraph: _tip.kind == _Kind.paragraph,
    );
    if (extension == null) {
      return false;
    }
    _closeUnmatched();
    _addChild(_Kind.custom).extension = extension;
    _advanceNextNonspace();
    return true;
  }

  /// Turns the last line of [paragraph] into the header of a table when
  /// this line is a delimiter row with as many cells.
  bool _table(_Block paragraph) {
    final row = _line.substring(_nextNonspace).trim();
    if (!row.contains('|')) {
      return false;
    }
    final align = <MdAlign>[];
    for (final cell in _split(row)) {
      final match = _delimiterCell.matchAsPrefix(cell.trim());
      if (match == null) {
        return false;
      }
      final left = match[1]!.isNotEmpty;
      final right = match[2]!.isNotEmpty;
      align.add(
        left && right
            ? MdAlign.center
            : left
            ? MdAlign.left
            : right
            ? MdAlign.right
            : MdAlign.none,
      );
    }
    final header = _split(paragraph.lines.last);
    if (header.length != align.length) {
      return false;
    }
    _closeUnmatched();
    final table =
        _Block(
            _Kind.table,
            _lineNumber - 1,
            paragraph.parent,
            temporary: _copied,
          )
          ..align = align
          ..cells.add([for (final cell in header) _cell(cell)]);
    if (paragraph.lines.length == 1) {
      _replace(paragraph, table);
    } else {
      paragraph
        ..lines.removeLast()
        ..end = _lineNumber - 2;
      _close(paragraph);
      paragraph.parent!.children.add(table);
      _tip = table;
    }
    _advanceOffset(_line.length - _offset);
    return true;
  }

  bool _thematicBreak(int c) {
    var count = 0;
    for (var k = _nextNonspace; k < _line.length; k++) {
      final d = _line.codeUnitAt(k);
      if (d == c) {
        count++;
      } else if (!_isSpaceOrTab(d)) {
        return false;
      }
    }
    return count >= 3;
  }

  _ListData? _listMarker(_Block container) {
    if (_indent >= 4) {
      return null;
    }
    final c = _peek(_nextNonspace);
    final interrupts = container.kind == _Kind.paragraph;
    final _ListData list;
    var length = 1;
    if (c == 0x2A || c == 0x2B || c == 0x2D) {
      list = _ListData(c, null, _indent);
    } else {
      while (length <= 9 && _isDigit(_peek(_nextNonspace + length - 1))) {
        length++;
      }
      final d = _peek(_nextNonspace + length - 1);
      if (length == 1 || length > 10 || (d != 0x2E && d != 0x29)) {
        return null;
      }
      final start = int.parse(
        _line.substring(_nextNonspace, _nextNonspace + length - 1),
      );
      if (interrupts && start != 1) {
        return null;
      }
      list = _ListData(d, start, _indent);
    }
    final after = _peek(_nextNonspace + length);
    if (after >= 0 && !_isSpaceOrTab(after)) {
      return null;
    }
    if (interrupts && _line.substring(_nextNonspace + length).trim().isEmpty) {
      return null;
    }
    _advanceNextNonspace();
    _advanceOffset(length, columns: true);
    final startColumn = _column;
    final startOffset = _offset;
    do {
      _advanceOffset(1, columns: true);
    } while (_column - startColumn < 5 && _isSpaceOrTab(_peek(_offset)));
    final spaces = _column - startColumn;
    if (spaces >= 5 || spaces < 1 || _offset >= _line.length) {
      list.padding = length + 1;
      _column = startColumn;
      _offset = startOffset;
      if (_isSpaceOrTab(_peek(_offset))) {
        _advanceOffset(1, columns: true);
      }
    } else {
      list.padding = length + spaces;
    }
    return list;
  }

  Converted _convertTop(_Block block) {
    final definitions = <MdDefinition>[];
    if (block.kind == _Kind.footnote) {
      return _convertFootnote(block);
    }
    return (
      block: _convert(block, definitions),
      definitions: definitions,
      footnote: null,
    );
  }

  /// The footnote definition [block]: no block of the document, the
  /// footnote it defines and the link reference definitions in it; made
  /// once where it is closed.
  Converted _convertFootnote(_Block block) {
    if (block.converted case final converted?) {
      return converted;
    }
    final own = <MdDefinition>[];
    final children = _convertedChildren(block, own);
    final made = (
      block: null,
      definitions: own,
      footnote: MdFootnoteDefinition(block.label, children),
    );
    if (!block.open) {
      block.converted = made;
    }
    return made;
  }

  /// The definition list [list]: its terms, each with its definitions. The
  /// terms of the original that a later term closes are converted once and
  /// kept on it, and the rest of them, converted again as they are open.
  MdDefinitionList _convertDeflist(
    _Block list,
    List<MdDefinition> definitions,
  ) {
    final memo = list.origin ?? list;
    final real = memo.children;
    // a term and its definitions: those of the original that a term after
    // them closes, which no line added later changes
    while (memo.termAt < real.length) {
      var end = memo.termAt + 1;
      while (end < real.length && real[end].kind == _Kind.definition) {
        end++;
      }
      visitedItems++;
      if (end >= real.length) {
        break;
      }
      var closed = true;
      for (var k = end - 1; k > memo.termAt; k--) {
        final block = real[k];
        if (block.open || block.temporary || block.origin != null) {
          closed = false;
          break;
        }
      }
      if (!closed) {
        break;
      }
      memo.termItems.add(
        _convertTerm(real, memo.termAt, end, memo.termDefinitions),
      );
      memo.termAt = end;
    }
    final children = list.children;
    final extra = <MdDefinitionItem>[];
    var k = memo.termAt;
    while (k < children.length) {
      var end = k + 1;
      while (end < children.length && children[end].kind == _Kind.definition) {
        end++;
      }
      visitedItems++;
      extra.add(_convertTerm(children, k, end, definitions));
      k = end;
    }
    definitions.addAll(memo.termDefinitions);
    return MdDefinitionList(
      SharedList(memo.termItems, memo.termItems.length, extra),
    );
  }

  /// The term at [from] of [children] and the definitions after it up to
  /// [to].
  MdDefinitionItem _convertTerm(
    List<_Block> children,
    int from,
    int to,
    List<MdDefinition> definitions,
  ) => MdDefinitionItem(
    parseInlines(children[from].lines.first, null, _inlineSyntax),
    [
      for (var k = from + 1; k < to; k++)
        _convertAll(children[k].children, definitions),
    ],
  );

  /// [block] as an [MdBlock], null for a paragraph of link reference
  /// definitions alone; the definitions in it are added to [definitions].
  MdBlock? _convert(_Block block, List<MdDefinition> definitions) {
    if (block.converted case final converted?) {
      definitions.addAll(converted.definitions);
      return converted.block;
    }
    if (block.open) {
      return _make(block, definitions);
    }
    final own = <MdDefinition>[];
    final made = _make(block, own);
    _dropMemo(block.start);
    block.converted = (block: made, definitions: own, footnote: null);
    definitions.addAll(own);
    return made;
  }

  /// The code block [block]: its lines, those of the block it was copied
  /// from as the very list that block keeps and the lines added since
  /// beside them, so that a long block streaming in a line at a time is
  /// not joined or copied again for each; an indented block without the
  /// blank lines at its end, which a count kept as they come tells.
  static MdCodeBlock _codeOf(_Block block, {required bool fenced}) {
    final memo = block.origin ?? block;
    final first = fenced ? 1 : 0;
    final known = memo.lines.length;
    final lines = block.lines;
    var blank = 0;
    if (!fenced) {
      // the lines of a block of the original are counted once
      for (; memo.blankScanned < known; memo.blankScanned++) {
        memo.blankTail = _isBlankLine(memo.lines[memo.blankScanned])
            ? memo.blankTail + 1
            : 0;
      }
      blank = memo.blankTail;
      var added = 0;
      for (var k = known; k < lines.length; k++) {
        if (_isBlankLine(lines[k])) {
          added++;
        } else {
          blank = 0;
          added = 0;
        }
      }
      blank += added;
    }
    final shown = lines.length - first - blank;
    final shared = shown < known - first ? shown : known - first;
    final extra = [for (var k = known; k < first + shown; k++) lines[k]];
    final code = CodeLines(memo.lines, first, shared, extra);
    if (!block.open) {
      // settled: its text is made once, and holds none of the lines
      return fenced
          ? MdCodeBlock(
              code.text,
              info: unescape(lines.first.trim()),
              fenced: true,
              lineage: code.backing,
            )
          : MdCodeBlock(code.text, lineage: code.backing);
    }
    return fenced
        ? MdCodeBlock.streamed(
            code,
            info: unescape(lines.first.trim()),
            fenced: true,
          )
        : MdCodeBlock.streamed(code);
  }

  /// The block of mathematics [block], fenced code of `$$`: its lines after
  /// the opening one, those of the block it was copied from as the very list
  /// that block keeps and the lines added since beside them, as [_codeOf]
  /// has them.
  static MdMathBlock _mathOf(_Block block) {
    final memo = block.origin ?? block;
    final known = memo.lines.length;
    final lines = block.lines;
    final shared = lines.length - 1 < known - 1 ? lines.length - 1 : known - 1;
    return MdMathBlock(
      SharedList(memo.lines, shared < 0 ? 0 : shared, [
        for (var k = known; k < lines.length; k++) lines[k],
      ], 1),
    );
  }

  /// The table [block]: the rows of it that the block it was copied from
  /// has too are parsed once, kept on that block, and only the rows added
  /// since parsed again, as a long table streams in a row at a time.
  MdTable _tableOf(_Block block) {
    final memo = block.origin ?? block;
    final known = memo.cells.length;
    final parsed = memo.parsedRows;
    while (memo.parsedCount < known) {
      final row = [
        for (final cell in memo.cells[memo.parsedCount])
          parseInlines(cell, null, _inlineSyntax),
      ];
      if (memo.parsedCount == 0) {
        memo.parsedHeader = row;
      } else {
        parsed.add(row);
      }
      memo.parsedCount++;
    }
    final cells = block.cells;
    return MdTable(
      block.align,
      memo.parsedHeader!,
      SharedList(parsed, known - 1, [
        for (var k = known; k < cells.length; k++)
          [
            for (final cell in cells[k])
              parseInlines(cell, null, _inlineSyntax),
          ],
      ]),
    );
  }

  MdBlock? _make(_Block block, List<MdDefinition> definitions) {
    definitions.addAll(block.definitions);
    return switch (block.kind) {
      _Kind.paragraph => _paragraph(
        block.lines,
        definitions,
        _memoOf(block.start),
        _inlineSyntax,
        skipped: block.skipped,
      ),
      _Kind.heading => MdHeading(
        block.level,
        parseInlines(_trim(block.lines), null, _inlineSyntax),
      ),
      _Kind.thematicBreak => const MdThematicBreak(),
      _Kind.code =>
        block.fenceChar == 0x24
            ? _mathOf(block)
            : _codeOf(block, fenced: block.fenced),
      _Kind.blockQuote => _convertQuote(block, definitions),
      _Kind.list => _convertList(block, definitions),
      _Kind.table => _tableOf(block),
      _Kind.deflist => _convertDeflist(block, definitions),
      _Kind.custom => block.extension!.build(block.lines.toList()),
      _Kind.document ||
      _Kind.item ||
      _Kind.footnote ||
      _Kind.definition ||
      _Kind.term => throw StateError('$block is converted'),
    };
  }

  /// The blocks of [blocks], paragraphs of link reference definitions alone
  /// left out.
  List<MdBlock> _convertAll(
    Iterable<_Block> blocks,
    List<MdDefinition> definitions,
  ) => [for (final block in blocks) ?_convert(block, definitions)];

  /// The block quote [quote]: its blocks the original's closed ones,
  /// converted once and kept on it, and the rest of them as they are.
  MdBlock _convertQuote(_Block quote, List<MdDefinition> definitions) {
    // an alert: the first line of its first paragraph is the marker
    final alert = _alerts ? _alertOf(quote.children) : null;
    final list = _convertedChildren(
      quote,
      definitions,
      afterMarker: alert != null,
    );
    return alert == null ? MdBlockQuote(list) : MdAlert(alert, list);
  }

  /// The blocks of [parent], a quote or a footnote: the original's closed
  /// ones, converted once and kept on it, and the rest of them as they are,
  /// so that what it costs is the blocks open and the blocks added since,
  /// and not those closed before. Where [afterMarker], the first block is
  /// an alert's paragraph of the marker.
  SharedList<MdBlock> _convertedChildren(
    _Block parent,
    List<MdDefinition> definitions, {
    bool afterMarker = false,
  }) {
    final memo = parent.origin ?? parent;
    final real = memo.children;
    final children = parent.children;
    // all but the last block of the original: none of the lines added later
    // changes the others
    while (memo.quoteCount < real.length - 1) {
      final block = real[memo.quoteCount];
      visitedItems++;
      if (block.open || block.temporary || block.origin != null) {
        break;
      }
      final own = <MdDefinition>[];
      final made = afterMarker && memo.quoteCount == 0
          ? _afterMarker(block, own)
          : _convert(block, own);
      if (made != null) {
        memo.quoteBlocks.add(made);
      }
      memo.quoteDefinitions.addAll(own);
      memo.quoteCount++;
    }
    visitedItems += children.length - memo.quoteCount;
    definitions.addAll(memo.quoteDefinitions);
    return SharedList(memo.quoteBlocks, memo.quoteBlocks.length, [
      for (var k = memo.quoteCount; k < children.length; k++)
        ?(afterMarker && k == 0
            ? _afterMarker(children[k], definitions)
            : _convert(children[k], definitions)),
    ]);
  }

  /// The kind of alert the block quote of [children] is, null for a quote:
  /// its first block is a paragraph whose first line is nothing but a
  /// marker, `[!NOTE]` for one.
  MdAlertKind? _alertOf(List<_Block> children) {
    syntaxProbes++;
    if (children.isEmpty || children.first.kind != _Kind.paragraph) {
      return null;
    }
    final lines = children.first.lines;
    return lines.isEmpty ? null : _alertMarker(lines.first);
  }

  /// The paragraph [block], an alert's first, without its first line, the
  /// marker; null where nothing is left.
  MdBlock? _afterMarker(_Block block, List<MdDefinition> definitions) {
    final lines = block.lines;
    if (!block.open && !block.temporary) {
      _dropMemo(block.start);
    }
    if (lines.length == 1) {
      return null;
    }
    // the lines after the first, parsed as the lines of a paragraph that
    // starts on the line of the marker: the memo is the paragraph's, which
    // the marker never was part of
    return _paragraph(
      lines.skip(1).toList(),
      definitions,
      _memoOf(block.start),
      _inlineSyntax,
    );
  }

  /// The list [list]: its items the original's closed ones, converted
  /// once and kept on it, and the rest of them, converted again as they
  /// are open; so is whether it is tight, over the items that are
  /// closed.
  MdList _convertList(_Block list, List<MdDefinition> definitions) {
    final memo = list.origin ?? list;
    final real = memo.children;
    // all but the last item of the original, which none of the lines added
    // later changes: the next item, or the end of the list, closes it
    while (memo.items.length < real.length - 1) {
      final k = memo.items.length;
      visitedItems++;
      final item = real[k];
      if (item.open || item.temporary || item.origin != null) {
        break;
      }
      final own = <MdDefinition>[];
      memo.items.add(_convertItem(item, own));
      memo.itemDefinitions.addAll(own);
      memo.itemsTight = memo.itemsTight && _itemTight(real, k);
    }
    final items = list.children;
    final shared = memo.items.length;
    definitions.addAll(memo.itemDefinitions);
    var tight = memo.itemsTight;
    visitedItems += items.length - shared;
    for (var k = shared; k < items.length && tight; k++) {
      tight = _itemTight(items, k);
    }
    final data = list.list!;
    return MdList(
      SharedList(memo.items, shared, [
        for (var k = shared; k < items.length; k++)
          _convertItem(items[k], definitions),
      ]),
      start: data.start,
      marker: String.fromCharCode(data.marker),
      tight: tight,
    );
  }

  /// Whether the item [k] of [items] is not followed by a blank line before
  /// the next, nor holds blocks that one separates.
  static bool _itemTight(List<_Block> items, int k) {
    if (k + 1 < items.length && items[k + 1].start > items[k].end + 1) {
      return false;
    }
    final children = items[k].children;
    for (var j = 0; j + 1 < children.length; j++) {
      if (children[j + 1].start > children[j].end + 1) {
        return false;
      }
    }
    return true;
  }

  MdListItem _convertItem(_Block item, List<MdDefinition> definitions) {
    if (item.convertedItem case (final made, final own)) {
      definitions.addAll(own);
      return made;
    }
    if (item.open) {
      return _makeItem(item, definitions);
    }
    final own = <MdDefinition>[];
    final made = _makeItem(item, own);
    if (item.children.isNotEmpty) {
      _dropMemo(item.children.first.start);
    }
    item.convertedItem = (made, own);
    definitions.addAll(own);
    return made;
  }

  MdListItem _makeItem(_Block item, List<MdDefinition> definitions) {
    final children = item.children;
    if (children.isNotEmpty &&
        children.first.kind == _Kind.paragraph &&
        !_withoutBracket(children.first.lines)) {
      final afterDefs = _takeDefinitions(
        _trim(children.first.lines),
        definitions,
        footnotes: _footnotes,
      );
      final match = _taskMarker.matchAsPrefix(afterDefs);
      if (match != null) {
        final rest = _takeDefinitions(
          afterDefs.substring(match.end).trimLeft(),
          definitions,
          footnotes: _footnotes,
        );
        return MdListItem([
          if (rest.isNotEmpty)
            MdParagraph(
              parseInlines(rest, _memoOf(children.first.start), _inlineSyntax),
            ),
          ..._convertAll(children.skip(1), definitions),
        ], checked: match[1] != ' ' && match[1] != '\t');
      }
    }
    return MdListItem(_convertAll(children, definitions));
  }
}

const _tab = 0x09;
const _space = 0x20;

/// How long the line of a paragraph has to be to be [BlockParser.extendable]:
/// the longest start of a line that is read as a block's is a few characters
/// of marker after at most three of indentation.
const _extendableAt = 128;

/// The content of an ATX heading, [line] from [start], without its closing
/// sequence: blanks, `#`s and blanks at the end, the `#`s preceded by a
/// blank or being all there is. Scanned from the end, once.
String _stripClosingSequence(String line, int start) {
  var end = line.length;
  while (end > start && _isSpaceOrTabUnit(line.codeUnitAt(end - 1))) {
    end--;
  }
  var hashes = end;
  while (hashes > start && line.codeUnitAt(hashes - 1) == 0x23) {
    hashes--;
  }
  if (hashes == end) {
    return line.substring(start);
  }
  if (hashes == start) {
    return '';
  }
  if (!_isSpaceOrTabUnit(line.codeUnitAt(hashes - 1))) {
    return line.substring(start);
  }
  var cut = hashes;
  while (cut > start && _isSpaceOrTabUnit(line.codeUnitAt(cut - 1))) {
    cut--;
  }
  return line.substring(start, cut);
}

bool _isSpaceOrTabUnit(int c) => c == 0x20 || c == 0x09;

/// Whether [line] holds nothing but spaces: a line that ends indented
/// code is not part of it.
bool _isBlankLine(String line) {
  for (var k = 0; k < line.length; k++) {
    if (line.codeUnitAt(k) != _space) {
      return false;
    }
  }
  return true;
}

final _delimiterCell = RegExp(r'^(:?)-+(:?)$');
final _taskMarker = RegExp(r'\[([ \txX])\](?=[ \t\n]|$)');

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

/// The paragraph of [lines] after the link reference definitions it starts
/// with, which are added to [definitions]; null when nothing follows them.
MdParagraph? _paragraph(
  List<String> lines,
  List<MdDefinition> definitions,
  InlineMemo memo,
  MarkdownSyntax? syntax, {
  int skipped = 0,
}) {
  if (skipped > 0 || _cannotStartWithDefinition(lines)) {
    // no definition to take, no text to trim at its start: only the
    // words at its end are joined and parsed again
    return MdParagraph(parseLines(lines, memo, syntax, skipped));
  }
  final text = _takeDefinitions(
    _trim(lines),
    definitions,
    footnotes: syntax?.footnotes ?? false,
  );
  return text.isEmpty ? null : MdParagraph(parseInlines(text, memo, syntax));
}

/// The kind of alert that [line] is the marker of, case aside, with blanks
/// around it allowed; null for any other line.
MdAlertKind? _alertMarker(String line) {
  var start = 0;
  var end = line.length;
  while (start < end && _isSpaceOrTabUnit(line.codeUnitAt(start))) {
    start++;
  }
  while (end > start && _isSpaceOrTabUnit(line.codeUnitAt(end - 1))) {
    end--;
  }
  // `[!` and `]` around the name
  if (end - start < 6 ||
      line.codeUnitAt(start) != 0x5B ||
      line.codeUnitAt(start + 1) != 0x21 ||
      line.codeUnitAt(end - 1) != 0x5D) {
    return null;
  }
  return switch (line.substring(start + 2, end - 1).toUpperCase()) {
    'NOTE' => MdAlertKind.note,
    'TIP' => MdAlertKind.tip,
    'IMPORTANT' => MdAlertKind.important,
    'WARNING' => MdAlertKind.warning,
    'CAUTION' => MdAlertKind.caution,
    _ => null,
  };
}

/// Whether the first line of [lines] has something in it that is not a `[`
/// first: the paragraph has no link reference definition, nor task marker, at
/// its start.
bool _withoutBracket(List<String> lines) {
  final line = lines.first;
  var k = 0;
  while (k < line.length && _isSpaceOrTabUnit(line.codeUnitAt(k))) {
    k++;
  }
  return k < line.length && line.codeUnitAt(k) != 0x5B;
}

/// Whether the paragraph of [lines] has text, which is not the start of a
/// link reference definition, however much comes after: it does not start
/// with a `[`, or its first line has a bracket in what would be the label,
/// or something but `:` after it.
bool _cannotStartWithDefinition(List<String> lines) {
  final line = lines.first;
  var k = 0;
  while (k < line.length && _isSpaceOrTabUnit(line.codeUnitAt(k))) {
    k++;
  }
  if (k == line.length) {
    return false;
  }
  if (line.codeUnitAt(k) != 0x5B) {
    return true;
  }
  for (k++; k < line.length; k++) {
    final c = line.codeUnitAt(k);
    if (c == 0x5C) {
      k++;
    } else if (c == 0x5B) {
      return true;
    } else if (c == 0x5D) {
      return k + 1 < line.length && line.codeUnitAt(k + 1) != 0x3A;
    }
  }
  return false;
}

/// [text], the content of a paragraph, after the link reference
/// definitions it starts with, which are added to [definitions].
String _takeDefinitions(
  String text,
  List<MdDefinition> definitions, {
  bool footnotes = false,
}) {
  var start = 0;
  while (start < text.length && text.codeUnitAt(start) == 0x5B) {
    // with footnotes `[^label]:` is not a link definition
    if (footnotes && text.startsWith('[^', start)) {
      break;
    }
    final found = parseDefinition(text, start);
    if (found == null) {
      break;
    }
    definitions.add(found.definition);
    start = found.end;
  }
  return start == 0 ? text : _trimText(text.substring(start));
}

/// The lines joined, without spaces, tabs or line endings at either end.
String _trim(List<String> lines) {
  final text = lines.join('\n');
  joinedUnits += text.length;
  return _trimText(text);
}

/// [text] without spaces, tabs or line endings at either end.
String _trimText(String text) {
  var start = 0;
  var end = text.length;
  bool space(int c) => c == _space || c == _tab || c == 0x0A;
  while (start < end && space(text.codeUnitAt(start))) {
    start++;
  }
  while (end > start && space(text.codeUnitAt(end - 1))) {
    end--;
  }
  return text.substring(start, end);
}

/// Whether the character at [index] of [s] is preceded by an odd number of
/// backslashes.
bool _isEscaped(String s, int index) {
  var slashes = 0;
  for (var k = index - 1; k >= 0 && s.codeUnitAt(k) == 0x5C; k--) {
    slashes++;
  }
  return slashes.isOdd;
}

/// The cells of the table row [row], split at pipes a backslash does not
/// escape; a pipe at either end is left out.
List<String> _split(String row) {
  var text = row.trim();
  if (text.startsWith('|')) {
    text = text.substring(1);
  }
  if (text.endsWith('|') && !_isEscaped(text, text.length - 1)) {
    text = text.substring(0, text.length - 1);
  }
  final cells = <String>[];
  var start = 0;
  for (var k = 0; k < text.length; k++) {
    final c = text.codeUnitAt(k);
    if (c == 0x5C) {
      k++;
    } else if (c == 0x7C) {
      cells.add(text.substring(start, k));
      start = k + 1;
    }
  }
  cells.add(text.substring(start));
  return cells;
}

/// The content of a cell: trimmed, its escaped pipes unescaped without
/// corrupting escaped backslashes (`\\|`).
String _cell(String cell) {
  final trimmed = cell.trim();
  if (!trimmed.contains(r'\|')) {
    return trimmed;
  }
  final out = StringBuffer();
  for (var k = 0; k < trimmed.length; k++) {
    final c = trimmed.codeUnitAt(k);
    if (c == 0x5C && k + 1 < trimmed.length) {
      final next = trimmed.codeUnitAt(k + 1);
      if (next == 0x7C) {
        out.writeCharCode(0x7C);
        k++;
        continue;
      }
      if (next == 0x5C) {
        out.write(r'\\');
        k++;
        continue;
      }
    }
    out.writeCharCode(c);
  }
  return out.toString();
}

/// The cells of the table row [row], as many as [columns].
List<String> _cells(String row, int columns) {
  final cells = _split(row);
  return [
    for (var k = 0; k < columns; k++)
      if (k < cells.length) _cell(cells[k]) else '',
  ];
}

enum _Match { no, yes, done }

enum _Kind {
  document,
  blockQuote,
  list,
  item,
  paragraph,
  heading,
  code,
  thematicBreak,
  table,

  /// A footnote definition, `[^label]:`; at the top of a document only.
  footnote,

  /// A definition list: the term, then its definitions.
  deflist,

  /// A definition of a [deflist].
  definition,

  /// The term of a [deflist], a leaf of one line.
  term,

  /// A block of a [MdBlockExtension].
  custom,
}

/// A block while the parser builds it.
final class _Block {
  _Block(
    this.kind,
    this.start,
    this.parent, {
    this.temporary = false,
    ForkList<_Block>? children,
    ForkList<String>? lines,
    ForkList<List<String>>? cells,
  }) : end = start,
       children = children ?? ForkList(),
       lines = lines ?? ForkList(),
       cells = cells ?? ForkList(),
       nesting =
           (parent?.nesting ?? 0) +
           (kind == _Kind.blockQuote ||
                   kind == _Kind.item ||
                   kind == _Kind.footnote ||
                   kind == _Kind.definition
               ? 1
               : 0);

  /// Whether a copy of the parser made the block, or this is a copy of an
  /// open one: it lasts one reading of the text, and what is kept on a
  /// block that stays is not kept of it.
  final bool temporary;

  final _Kind kind;

  /// How many block quotes and list items the block is in, itself counted.
  final int nesting;

  /// The line the block starts on.
  final int start;

  /// The last line that has content of the block: blank lines count only
  /// within fenced code.
  int end;

  final _Block? parent;
  final ForkList<_Block> children;
  var open = true;

  /// The lines of a paragraph, heading or code block; of fenced code, the
  /// info string first.
  final ForkList<String> lines;

  /// Of a paragraph of one line, how many columns of it [BlockParser.extend]
  /// dropped from [lines]: the text before the window of its memo.
  var skipped = 0;

  var level = 0;

  var fenced = false;
  var fenceChar = 0;
  var fenceLength = 0;
  var fenceOffset = 0;

  /// How a list or item is marked.
  _ListData? list;

  List<MdAlign> align = const [];

  /// The extension a custom block is of.
  MdBlockExtension? extension;

  /// The label of a footnote definition.
  var label = '';

  /// The header row of a table, then its rows.
  final ForkList<List<String>> cells;

  /// The link reference definitions taken out of a paragraph that turned
  /// into this heading.
  final definitions = <MdDefinition>[];

  /// What the block converted to once closed, with the definitions in it.
  Converted? converted;

  /// The block of the parser this one's was copied from; null for one of
  /// that parser's own.
  _Block? origin;

  /// Of indented code, how many of its [lines] [blankTail] has counted, and
  /// how many blank lines end them ([BlockParser._codeOf]).
  var blankScanned = 0;
  var blankTail = 0;

  /// Of a table, how many of its rows are parsed, the header first, the
  /// header and the inlines of the cells of the rows after it
  /// ([BlockParser._tableOf]).
  var parsedCount = 0;
  List<List<MdInline>>? parsedHeader;
  final parsedRows = <List<List<MdInline>>>[];

  /// Of a block quote, the blocks of it that are closed, converted, how
  /// many of its children they are of, and the definitions in them
  /// ([BlockParser._convertQuote]).
  final quoteBlocks = <MdBlock>[];
  final quoteDefinitions = <MdDefinition>[];
  var quoteCount = 0;

  /// Of a list, the items that are closed, converted, as far as the
  /// converted ones go, the definitions in them, and whether they are
  /// tight ([BlockParser._convertList]).
  final items = <MdListItem>[];
  final itemDefinitions = <MdDefinition>[];
  var itemsTight = true;

  /// What the item converted to once closed, with the definitions in it.
  (MdListItem, List<MdDefinition>)? convertedItem;

  /// Of a definition list, the terms of it that are closed, converted, the
  /// definitions in them, and how many of its children they are of
  /// ([BlockParser._convertDeflist]).
  final termItems = <MdDefinitionItem>[];
  final termDefinitions = <MdDefinition>[];
  var termAt = 0;

  int get columns => align.length;

  /// This open block, under [parent]: its own lists copied, the closed
  /// blocks in them shared.
  _Block _copy(_Block parent) {
    final copy =
        _Block(
            kind,
            start,
            parent,
            temporary: true,
            children: children.fork(dropLast: lastChild?.open ?? false),
            lines: lines.fork(),
            cells: cells.fork(),
          )
          ..origin = origin ?? this
          ..end = end
          ..skipped = skipped
          ..level = level
          ..fenced = fenced
          ..fenceChar = fenceChar
          ..fenceLength = fenceLength
          ..fenceOffset = fenceOffset
          ..list = list
          ..align = align
          ..extension = extension
          ..label = label;
    copy.definitions.addAll(definitions);
    return copy;
  }

  _Block? get lastChild => children.isEmpty ? null : children.last;

  bool canContain(_Kind child) => switch (kind) {
    _Kind.document => child != _Kind.item && !_isDefinitionPart(child),
    _Kind.blockQuote || _Kind.item || _Kind.footnote || _Kind.definition =>
      child != _Kind.item &&
          child != _Kind.footnote &&
          !_isDefinitionPart(child),
    _Kind.list => child == _Kind.item,
    _Kind.deflist => child == _Kind.definition,
    _ => false,
  };

  /// Marks [line] as one with content of this block and those around it.
  void touch(int line) {
    for (_Block? block = this; block != null; block = block.parent) {
      block.end = line;
    }
  }

  @override
  String toString() => '_Block($kind, $start..$end)';
}

bool _isDefinitionPart(_Kind kind) =>
    kind == _Kind.definition || kind == _Kind.term;

/// How a list item is marked.
final class _ListData {
  _ListData(this.marker, this.start, this.markerOffset);

  /// The bullet, or the delimiter after the number.
  final int marker;

  /// The number of an ordered item; null for a bullet.
  final int? start;

  /// The columns before the marker.
  final int markerOffset;

  /// The columns from the marker to the content.
  var padding = 0;

  /// Whether an item marked by [other] continues a list marked by this.
  bool matches(_ListData other) =>
      (start == null) == (other.start == null) && marker == other.marker;
}
