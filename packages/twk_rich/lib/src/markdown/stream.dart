/// Markdown parsed into blocks, whole or as it streams in: [parseMarkdown],
/// [MarkdownStream].
library;

import 'dart:collection' show ListBase, UnmodifiableMapBase;

import 'package:twk/twk.dart' show ChangeNotifier;

import '../highlight/highlight.dart' show languageNamed;
import 'blocks.dart';
import 'code_source.dart';
import 'footnotes.dart';
import 'inlines.dart' show WindowLost;
import 'nodes.dart';
import 'references.dart';
import 'streamed.dart';
import 'syntax.dart';

// Examples can assume:
// import 'package:twk/twk.dart';
// late MarkdownStream answer;
// late List<MdBlock> history;
// late Widget prompt;
// void setState(void Function() fn) {}

/// The blocks of the Markdown document [text].
///
/// ```dart
/// parseMarkdown('# Title\n\nSome *text*.');
/// // [MdHeading(1, [MdText('Title')]),
/// //  MdParagraph([MdText('Some '), MdEmphasis([MdText('text')]), MdText('.')])]
/// ```
///
/// CommonMark without HTML, which is text, and with GFM's tables, task list
/// items, strikethrough and links of URLs and addresses in the text. Block
/// quotes and list items nest at most 32 deep: a `>` or list marker that
/// would go deeper is text, so that no text nests past what the stack
/// holds.
///
/// Link reference definitions are left out of the blocks, and the reference
/// links and images that may use them are [MdReference]s: the
/// [MarkdownStream.definitions] of [text] has the definitions, which
/// [resolveReferences] makes them links or text by.
///
/// With a [syntax], also what it adds: [MarkdownSyntax.github] has GitHub's
/// alerts, [MdAlert]s, and an app's own block and inline extensions.
/// [MarkdownSyntax.extended] has footnotes and definition lists as well; the
/// blocks then end with an [MdFootnoteSection] where the document refers to
/// a footnote it defines.
List<MdBlock> parseMarkdown(String text, [MarkdownSyntax? syntax]) {
  final stream = MarkdownStream(text, SettlePolicy.block, syntax);
  if (syntax?.footnotes ?? false) {
    // the document is whole: its footnotes are numbered, after its blocks
    stream.close();
  }
  return stream.blocks;
}

/// What [MarkdownStream.takeSettled] gives of the blocks that are not whole
/// yet.
enum SettlePolicy {
  /// Whole blocks only: a block is given once a complete line closes it,
  /// its references resolved by the definitions settled by then. A block of
  /// code, a list or a table is live until it ends.
  block,

  /// As [block], and the finished lines of a fenced block of code, too, as
  /// it goes: the lines, which no line after them changes, are given as
  /// blocks of code of their own, a continuation of the one before them
  /// ([MdCodeBlock.continued]) that shows the lines from the same
  /// highlighter, so that they have the colors they would have in the
  /// whole block, and the lines of a block of any length leave the region
  /// that shows what is live as they come. A table, whose columns the
  /// rows after it may widen, and any other block, settles whole.
  eagerLines,
}

/// What changed in a [MarkdownStream] since its [MarkdownStream.delta] was
/// last taken ([MarkdownStream.takeDelta]).
///
/// Blocks are known by their index in [MarkdownStream.blocks], which
/// settled ones never change and a new one takes after the last.
final class MdDelta {
  /// A change from block [firstDirtyBlock] on, in [dirtyBlockIds], of
  /// [blockCount] blocks of which [settledCount] are settled.
  const MdDelta({
    required this.firstDirtyBlock,
    required this.dirtyBlockIds,
    required this.blockCount,
    required this.settledCount,
    required this.definitionsRevision,
    required this.headingsRevision,
    this.footnotesRevision = 0,
  });

  /// The index of the first block that is not what it was, or one that is
  /// new; [blockCount] where none is.
  final int firstDirtyBlock;

  /// The indices of the blocks that are not what they were, new ones
  /// included, in order; each is from [firstDirtyBlock] on. Blocks gone from
  /// the end are not listed: [blockCount] says them.
  final List<int> dirtyBlockIds;

  /// How many blocks the stream has.
  final int blockCount;

  /// How many of the blocks, from the first, no text added later changes.
  final int settledCount;

  /// [MarkdownStream.definitionsRevision] after the change.
  final int definitionsRevision;

  /// [MarkdownStream.headingsRevision] after the change.
  final int headingsRevision;

  /// [MarkdownStream.footnotesRevision] after the change.
  final int footnotesRevision;

  /// Whether no block changed.
  bool get isClean => firstDirtyBlock >= blockCount;

  @override
  String toString() =>
      'MdDelta(from $firstDirtyBlock, dirty $dirtyBlockIds, $blockCount '
      'blocks, $settledCount settled, definitions $definitionsRevision, '
      'headings $headingsRevision, footnotes $footnotesRevision)';
}

/// What no block is first dirty at.
const int _none = 1 << 30;

/// The definitions of the blocks settled and, after them, those of the
/// blocks not settled that the settled ones have no label of: read as one
/// map, made again only where they change.
final class _DefinitionsView<V> extends UnmodifiableMapBase<String, V> {
  _DefinitionsView(this._settled, this._open);

  final Map<String, V> _settled;
  final Map<String, V> _open;

  @override
  V? operator [](Object? key) => _settled[key] ?? _open[key];

  @override
  bool containsKey(Object? key) =>
      _settled.containsKey(key) || _open.containsKey(key);

  @override
  Iterable<String> get keys => [
    ..._settled.keys,
    for (final key in _open.keys)
      if (!_settled.containsKey(key)) key,
  ];

  @override
  int get length {
    var n = _settled.length;
    for (final key in _open.keys) {
      if (!_settled.containsKey(key)) {
        n++;
      }
    }
    return n;
  }

  @override
  bool get isEmpty => _settled.isEmpty && _open.isEmpty;
}

/// A Markdown document that arrives in pieces, such as the answer of an
/// agent.
///
/// A block is [settled] once a complete line closes it: no text added later
/// changes it, and [blocks] keeps holding it as the very object it held.
/// [add] takes its own complete lines into the parser where it left off;
/// the blocks not settled are made again when they are next read, from
/// those lines and the line after them that more text may continue, so
/// that pieces added between two reads, as an answer streams in between
/// two frames, cost one making. Of the blocks not settled, any part equal
/// to what it was is kept, such as the finished items of a list that is
/// still growing; a table parses only the rows added since, and an open
/// paragraph its text from the last point that no text after it changes
/// (no bracket open, no emphasis left to match before it). A paragraph
/// whose text has no such point is parsed whole at each read: one that
/// leaves a bracket open, a code span or an entity unfinished, or more
/// than 64 runs of `*` or `_` that may open emphasis unmatched. Its text
/// is joined again at each read too, which only a paragraph of hundreds
/// of kilobytes feels.
///
/// Text added in any pieces parses as it would whole, by [parseMarkdown];
/// [close] says that no more comes, which settles the last block.
///
/// A link reference definition may come after the references that use it,
/// so it changes [definitions] and not the blocks: a view resolves the
/// references of a block by [resolveReferences] when it shows the block.
///
/// An app in the inline mode puts each block of an answer in the
/// terminal's history as it settles, by a `Static` of the blocks
/// [takeSettled] gives, and shows the rest, [live], in its region below
/// them; so an answer taller than the terminal is all there, scrolled by
/// the terminal, and the region holds only what still changes, the rows
/// a block took in it given back as it goes (see `Static`):
///
/// ```dart
/// // in the State that shows the answer, which has
/// // final answer = MarkdownStream(), history = <MdBlock>[];
/// void onPiece(String piece) => setState(() {
///   answer.add(piece); // answer.close() once the answer ends
///   history.addAll(answer.takeSettled());
/// });
///
/// Widget build(BuildContext context) => Column(
///   crossAxisAlignment: CrossAxisAlignment.stretch,
///   children: [
///     Static(
///       items: history,
///       builder: (_, block) => spaced(MarkdownView.blocks([block])),
///     ),
///     spaced(
///       MarkdownView.blocks(answer.live, definitions: answer.definitions),
///     ),
///     prompt,
///   ],
/// );
///
/// // child with a blank row above, as the blocks of a view are apart
/// Widget spaced(Widget child) =>
///     Padding(padding: const EdgeInsets.only(top: 1), child: child);
/// ```
///
/// The history takes whole blocks: a list or a block of code is live until
/// it ends, the region showing as much of it as fits. A block in the
/// history no longer changes, so [takeSettled] resolves its references by
/// the definitions settled by then; one defined later is its text there.
/// Holding a block back until its references are defined would hold back
/// every block after it too, and text in brackets that no definition ever
/// names, as most of it in an answer is, would hold the rest of the answer
/// in the region until it ends.
final class MarkdownStream with ChangeNotifier {
  /// A stream that starts with [text], whose [takeSettled] goes by
  /// [settlePolicy], parsed with [syntax]: CommonMark with GFM where null.
  ///
  /// An alert is known by the first line of its quote: while it streams in,
  /// `> [!NO` is a quote, `> [!NOTE]` an alert and `> [!NOTE] extra` a quote
  /// again, until the line ends, when it is as it is.
  MarkdownStream([
    String text = '',
    this.settlePolicy = SettlePolicy.block,
    this.syntax,
  ]) : _parser = BlockParser(syntax) {
    add(text);
  }

  /// What the text is parsed with; null for CommonMark with GFM alone.
  final MarkdownSyntax? syntax;

  /// What [takeSettled] gives: whole blocks, or the finished lines of an
  /// open block of code as well.
  final SettlePolicy settlePolicy;

  final _settled = <MdBlock>[];

  /// The definitions of the blocks settled, by [normalizeLabel].
  final _settledDefinitions = <String, MdDefinition>{};

  /// The definitions of the blocks not settled that the settled ones have
  /// no label of, as they were when [_definitions] was made.
  Map<String, MdDefinition> _openDefinitions = const {};

  /// The complete lines from the start of the first block not settled, as
  /// one parser sees them: those of the blocks settled are forgotten.
  BlockParser _parser;

  /// The text after the last line ending.
  final _tail = StringBuffer();

  /// Whether [_tail] ends with a carriage return, which a line feed may
  /// follow.
  var _tailReturn = false;

  /// A copy of [_parser] with [_tail] added, kept while the tail is one long
  /// line that only grows ([BlockParser.extendable]): a piece is added to it
  /// ([BlockParser.extend]) in place of the tail whole to a new copy, which
  /// costs the piece and not the line. Null where there is none.
  BlockParser? _tailParser;

  /// What was written to [_tail] since [_tailParser] had it.
  final _tailMore = StringBuffer();

  /// Whether text was added since the blocks were made.
  var _added = false;

  List<MdBlock> _open = const [];
  List<MdBlock> _blocks = const [];
  Map<String, MdDefinition> _definitions = _DefinitionsView({}, const {});
  var _definitionsRevision = 0;

  /// The footnote definitions, by [normalizeLabel], kept as the link
  /// reference definitions are: out of the blocks.
  final _settledFootnotes = <String, MdFootnoteDefinition>{};
  Map<String, MdFootnoteDefinition> _openFootnotes = const {};
  Map<String, MdFootnoteDefinition> _footnotes = _DefinitionsView({}, const {});
  var _footnotesRevision = 0;

  // what changed since the delta was last taken
  int _dirtyFrom = _none;
  var _dirtyIds = <int>{};
  var _dirtyAll = false;

  /// How many of [blocks] [takeSettled] took.
  var _taken = 0;

  /// The lines of the open block of code that [takeSettled] has given
  /// ([SettlePolicy.eagerLines]), and how many it gave; null for none.
  FedCode? _eager;
  var _eagerTaken = 0;

  var _closed = false;

  var _headingsRevision = 0;

  /// What the headings were when [_headingsRevision] was made.
  var _headingsKey = '0\u0000';

  /// A number that changes whenever a heading of [blocks] may have: one
  /// begun, one that the text after the last line ending makes or changes.
  /// It stays as it is while text is added that makes none, so that a view
  /// that lists the headings looks for them again only when it is told to.
  /// The parser counts the headings as its lines make them, and no block
  /// is walked to find them.
  int get headingsRevision {
    _make();
    return _headingsRevision;
  }

  /// The blocks so far.
  List<MdBlock> get blocks {
    _make();
    return _blocks;
  }

  /// The link reference definitions so far, the first of each label, by
  /// the [normalizeLabel] of their label: what the [MdReference]s of
  /// [blocks] resolve by. One in a block not settled may still change.
  ///
  /// A map that changes only as [definitionsRevision] says: where it does
  /// not, it is the very map it was, whatever text was added.
  Map<String, MdDefinition> get definitions {
    _make();
    return _definitions;
  }

  /// A number that changes whenever [definitions] has another label or
  /// another definition of one. It stays as it is while text is added that
  /// changes none, so that a view looks at its references again only when
  /// it is told to.
  int get definitionsRevision {
    _make();
    return _definitionsRevision;
  }

  /// The footnote definitions so far, the first of each label, by the
  /// [normalizeLabel] of their label: what a view numbers the references of
  /// [blocks] by, and what the [MdFootnoteSection] [close] adds is made of.
  /// They are no blocks, so a document is shown whole without waiting for
  /// them, which come at its end.
  ///
  /// A map that changes only as [footnotesRevision] says.
  Map<String, MdFootnoteDefinition> get footnotes {
    _make();
    return _footnotes;
  }

  /// A number that changes whenever [footnotes] has another label or
  /// another definition of one.
  int get footnotesRevision {
    _make();
    return _footnotesRevision;
  }

  /// What changed since [takeDelta] was last called, or since the start,
  /// without taking it.
  MdDelta get delta {
    _make();
    return _delta();
  }

  /// What changed since the last call: the first block that is not what
  /// it was, the blocks that changed, how many are settled and which
  /// versions the definitions and the headings have. What a view that
  /// shows the stream (`MarkdownView.stream`) makes its rows from, by
  /// taking the changed blocks only.
  MdDelta takeDelta() {
    _make();
    final delta = _delta();
    _dirtyFrom = _none;
    _dirtyIds = <int>{};
    _dirtyAll = false;
    return delta;
  }

  MdDelta _delta() {
    final count = _settled.length + _open.length;
    final from = _dirtyFrom < count ? _dirtyFrom : count;
    final ids = _dirtyAll
        ? [for (var k = from; k < count; k++) k]
        : ([
            for (final id in _dirtyIds)
              if (id < count) id,
          ]..sort());
    return MdDelta(
      firstDirtyBlock: from,
      dirtyBlockIds: ids,
      blockCount: count,
      settledCount: _settled.length,
      definitionsRevision: _definitionsRevision,
      headingsRevision: _headingsRevision,
      footnotesRevision: _footnotesRevision,
    );
  }

  /// Notes that block [id] and every one from `from` on that is not what
  /// it was is dirty.
  void _dirty(int id) {
    if (id < _dirtyFrom) {
      _dirtyFrom = id;
    }
    if (!_dirtyAll) {
      _dirtyIds.add(id);
      if (_dirtyIds.length > 4096) {
        _dirtyAll = true;
        _dirtyIds = <int>{};
      }
    }
  }

  /// How many of [blocks], from the first, no text added later changes.
  int get settled {
    _make();
    return _settled.length;
  }

  /// The blocks [takeSettled] has not taken, after those it has: what an
  /// app shows live while the ones before are in its history.
  ///
  /// Under [SettlePolicy.eagerLines] a block of code of which [takeSettled]
  /// has given the lines that were finished is here as the lines it has
  /// besides ([MdCodeBlock.continued]).
  List<MdBlock> get live {
    _make();
    if (_eager case final eager?) {
      final open = _openCode();
      if (open != null &&
          _eagerTaken > 0 &&
          identical(open.lineage, eager.lineage)) {
        _feed(open);
        return [
          for (var k = _taken; k < _settled.length; k++) _settled[k],
          _segment(open, _eagerTaken, open.lineCount),
          ..._open.skip(1),
        ];
      }
    }
    return _taken == 0
        ? _blocks
        : _Blocks(_settled, _taken, _settled.length, _open);
  }

  /// The blocks settled since the last call, in order, each with its
  /// references resolved ([resolveReferences]) by the definitions of the
  /// blocks settled by now: a reference whose definition is still to come,
  /// or in a block not settled, is its text. Each is the settled block
  /// itself where it has no reference. What an app in the inline mode
  /// puts in the terminal's history as the rest streams in (see
  /// [MarkdownStream]).
  ///
  /// Under [SettlePolicy.eagerLines], the finished lines of a fenced block
  /// of code that is not settled yet are given as well, as a block of the
  /// lines it has gained since the last call ([MdCodeBlock.continued] from
  /// the second), and when the block settles, the lines of it that are
  /// left. The blocks given, put one after another, are the document, and
  /// shown in one view they are what a view of the whole document shows.
  List<MdBlock> takeSettled() {
    _make();
    final taken = _settled.sublist(_taken);
    _taken = _settled.length;
    final resolved = resolveReferences(taken, _settledDefinitions);
    if (settlePolicy != SettlePolicy.eagerLines) {
      return resolved;
    }
    final out = <MdBlock>[];
    for (final block in resolved) {
      if (_eager case final eager?
          when block is MdCodeBlock &&
              identical(block.lineage, eager.lineage)) {
        // the block that was open settled: what is left of it
        _feed(block);
        if (block.lineCount > _eagerTaken) {
          out.add(_segment(block, _eagerTaken, block.lineCount));
        }
        _eager = null;
        _eagerTaken = 0;
      } else {
        out.add(block);
      }
    }
    final open = _openCode();
    if (open == null) {
      return out;
    }
    if (_eager != null && !identical(_eager!.lineage, open.lineage)) {
      _eager = null;
      _eagerTaken = 0;
    }
    _feed(open);
    final finished = open.finishedLineCount;
    if (finished > _eagerTaken) {
      out.add(_segment(open, _eagerTaken, finished));
      _eagerTaken = finished;
    }
    return out;
  }

  /// The block of code, fenced and not settled, that [takeSettled] may
  /// give the lines of; null where the first block not settled is not one.
  MdCodeBlock? _openCode() {
    if (_open.isEmpty) {
      return null;
    }
    final block = _open.first;
    return block is MdCodeBlock && block.fenced && block.isStreamed
        ? block
        : null;
  }

  /// Gives [_eager] the lines of [block].
  void _feed(MdCodeBlock block) {
    final eager = _eager;
    if (eager != null && eager.continuedBy(block)) {
      eager.extend(block);
    } else {
      _eager = FedCode(languageNamed(block.language), block);
      _eagerTaken = 0;
    }
  }

  /// The lines of [block] from [from] to [to], of the highlighter that
  /// lexes them as they are in the whole.
  MdCodeBlock _segment(MdCodeBlock block, int from, int to) =>
      MdCodeBlock.segment(
        _eager!.source,
        from,
        to - from,
        info: block.info,
        fenced: block.fenced,
        continued: from > 0,
      );

  /// Ends the document: no text comes after, the last line is complete
  /// without its line ending, and every block is settled. [add] is then an
  /// error, [close] nothing.
  void close() {
    if (_closed) {
      return;
    }
    _make();
    _closed = true;
    _settled.addAll(_open);
    _open = const [];
    _settledDefinitions.addAll(_definitions);
    _openDefinitions = const {};
    _definitions = _DefinitionsView(_settledDefinitions, const {});
    if (syntax?.footnotes ?? false) {
      for (final MapEntry(:key, :value) in _footnotes.entries) {
        _settledFootnotes.putIfAbsent(key, () => value);
      }
      _openFootnotes = const {};
      _footnotes = _DefinitionsView(_settledFootnotes, const {});
      if (numberFootnotes(_settled, _settledFootnotes) case final section?) {
        _settled.add(section);
        _dirty(_settled.length - 1);
      }
    }
    _blocks = _Blocks(_settled, 0, _settled.length, const []);
    _parser = BlockParser(syntax);
    _tail.clear();
    _tailReturn = false;
    _tailParser = null;
    _tailMore.clear();
    notifyListeners();
  }

  /// Appends [text]; a [StateError] once [close]d.
  ///
  /// The complete lines of [text] go on in the parser where the last ones
  /// left it, and the blocks they may change are made again when next
  /// read.
  void add(String text) {
    if (_closed) {
      throw StateError('text added to a closed MarkdownStream');
    }
    if (text.isEmpty) {
      return;
    }
    _split(text);
    _added = true;
    notifyListeners();
  }

  /// Makes the blocks again where text was added since they were made: the
  /// line after the last line ending, which more text may continue, is
  /// parsed by a copy of the parser. So the making costs the lines added
  /// and the blocks still open, of which a closed list item or block in a
  /// quote is the very block it was.
  void _make() {
    if (!_added) {
      return;
    }
    _added = false;
    final done = _parser.settleable;
    var parser = _tailParserNow() ?? _parser;
    final headings =
        '${parser.headingCount}\u0000'
        '${parser.bornHeadings.join('\u0000')}';
    if (headings != _headingsKey) {
      _headingsKey = headings;
      _headingsRevision++;
    }
    List<Converted> converted;
    try {
      converted = parser.finish();
    } on WindowLost {
      // the kept tail parser lost the text its paragraph is read from: the
      // tail is added to a new copy whole
      _tailParser = null;
      parser = _tailParserNow()!;
      converted = parser.finish();
    }
    final fresh = [for (final top in converted) ?top.block];
    final kept = [
      for (var k = 0; k < fresh.length; k++)
        if (k < _open.length) _keep(_open[k], fresh[k]) else fresh[k],
    ];
    var doneBlocks = 0;
    final settledBefore = _settled.length;
    final oldOpen = _open;
    final newlySettled = <MapEntry<String, MdDefinition>>[];
    final footnotesSettled = <MapEntry<String, MdFootnoteDefinition>>[];
    if (done > 0) {
      // the blocks the tail parser shares with the parser are dropped
      _tailParser = null;
      for (final top in converted.take(done)) {
        if (top.footnote case final footnote?) {
          final key = normalizeLabel(footnote.label);
          if (!_settledFootnotes.containsKey(key)) {
            _settledFootnotes[key] = footnote;
            footnotesSettled.add(MapEntry(key, footnote));
          }
        }
        if (top.block != null) {
          doneBlocks++;
        }
        for (final definition in top.definitions) {
          final key = normalizeLabel(definition.label);
          if (!_settledDefinitions.containsKey(key)) {
            _settledDefinitions[key] = definition;
            newlySettled.add(MapEntry(key, definition));
          }
        }
      }
      _settled.addAll(kept.take(doneBlocks));
      _parser.forget(done);
    }
    _open = kept.sublist(doneBlocks);
    _blocks = _Blocks(_settled, 0, _settled.length, _open);
    _noteChanged(settledBefore, oldOpen);
    _makeDefinitions(converted.skip(done), newlySettled);
    if (syntax?.footnotes ?? false) {
      _makeFootnotes(converted.skip(done), footnotesSettled);
    }
  }

  /// The parser of the lines and the tail, null where there is no tail.
  /// A carriage return at the end ends the line before it, a line feed may
  /// still follow.
  BlockParser? _tailParserNow() {
    if (_tail.isEmpty) {
      _tailParser = null;
      _tailMore.clear();
      return null;
    }
    if (_tailParser case final kept? when !_tailReturn) {
      if (_tailMore.isNotEmpty) {
        kept.extend(_tailMore.toString());
        _tailMore.clear();
      }
      return kept;
    }
    final tail = _tail.toString();
    copiedUnits += tail.length;
    final parser = _parser.copy()
      ..add(_tailReturn ? tail.substring(0, tail.length - 1) : tail);
    _tailMore.clear();
    _tailParser = !_tailReturn && parser.extendable ? parser : null;
    return parser;
  }

  /// Makes [footnotes] of the settled definitions and those of the blocks
  /// not settled, [open], as [_makeDefinitions] does those of links.
  void _makeFootnotes(
    Iterable<Converted> open,
    List<MapEntry<String, MdFootnoteDefinition>> newlySettled,
  ) {
    var changed = false;
    for (final MapEntry(:key, :value) in newlySettled) {
      if (_openFootnotes[key] != value) {
        changed = true;
      }
    }
    var fresh = const <String, MdFootnoteDefinition>{};
    for (final top in open) {
      if (top.footnote case final footnote?) {
        final key = normalizeLabel(footnote.label);
        if (_settledFootnotes.containsKey(key)) {
          continue;
        }
        if (fresh.isEmpty) {
          fresh = <String, MdFootnoteDefinition>{};
        }
        fresh.putIfAbsent(key, () => footnote);
      }
    }
    if (!changed) {
      var old = 0;
      for (final MapEntry(:key, :value) in _openFootnotes.entries) {
        if (_settledFootnotes.containsKey(key)) {
          continue;
        }
        old++;
        if (fresh[key] != value) {
          changed = true;
          break;
        }
      }
      if (old != fresh.length) {
        changed = true;
      }
    }
    if (changed) {
      _footnotesRevision++;
      _openFootnotes = fresh;
      _footnotes = _DefinitionsView(_settledFootnotes, fresh);
    }
  }

  /// Notes the blocks that are not what they were: from [settledBefore],
  /// the blocks settled up to then having stayed as they were, [oldOpen]
  /// being the blocks not settled that were.
  void _noteChanged(int settledBefore, List<MdBlock> oldOpen) {
    final count = _settled.length + _open.length;
    final before = settledBefore + oldOpen.length;
    for (var k = settledBefore; k < count; k++) {
      final was = k - settledBefore < oldOpen.length
          ? oldOpen[k - settledBefore]
          : null;
      final now = k < _settled.length
          ? _settled[k]
          : _open[k - _settled.length];
      if (!identical(was, now)) {
        _dirty(k);
      }
    }
    if (count < before) {
      // blocks gone from the end: what is there from [count] on is not what
      // it was
      _dirty(count);
    }
  }

  /// Makes [definitions] of the settled ones and those of the blocks not
  /// settled, [open]; moves [definitionsRevision] where the labels and the
  /// definitions they have are other than they were. [newlySettled] are
  /// the entries the settled ones gained.
  void _makeDefinitions(
    Iterable<Converted> open,
    List<MapEntry<String, MdDefinition>> newlySettled,
  ) {
    var changed = false;
    for (final MapEntry(:key, :value) in newlySettled) {
      // a label the blocks open had, defined so, is not another definition
      if (_openDefinitions[key] != value) {
        changed = true;
      }
    }
    var fresh = const <String, MdDefinition>{};
    for (final top in open) {
      for (final definition in top.definitions) {
        final key = normalizeLabel(definition.label);
        if (_settledDefinitions.containsKey(key)) {
          continue;
        }
        if (fresh.isEmpty) {
          fresh = <String, MdDefinition>{};
        }
        fresh.putIfAbsent(key, () => definition);
      }
    }
    if (!changed) {
      // the labels the open ones had that the settled ones have by now are
      // out of the old, which are then compared with the new
      var old = 0;
      for (final MapEntry(:key, :value) in _openDefinitions.entries) {
        if (_settledDefinitions.containsKey(key)) {
          continue;
        }
        old++;
        if (fresh[key] != value) {
          changed = true;
          break;
        }
      }
      if (old != fresh.length) {
        changed = true;
      }
    }
    if (changed) {
      _definitionsRevision++;
      _openDefinitions = fresh;
      _definitions = _DefinitionsView(_settledDefinitions, fresh);
    }
  }

  /// Adds the complete lines of [_tail] and [text] to [_parser]; a
  /// carriage return at the end stays in [_tail] for the line feed that
  /// may follow. A piece of no line ending after a tail of none is only
  /// written to the tail, so that a long line in many pieces is not copied
  /// for each.
  void _split(String text) {
    final clean = text.contains('\u0000')
        ? text.replaceAll('\u0000', '�')
        : text;
    if (!_tailReturn && !clean.contains('\n') && !clean.contains('\r')) {
      _tail.write(clean);
      if (_tailParser != null) {
        _tailMore.write(clean);
      }
      return;
    }
    _tailParser = null;
    _tailMore.clear();
    final told = _tail.length;
    final s = '$_tail$clean';
    _tail.clear();
    var start = 0;
    // the tail has no line ending but a carriage return at its end
    for (var k = told == 0 ? 0 : told - 1; k < s.length; k++) {
      final c = s.codeUnitAt(k);
      if (c == 0x0A) {
        _parser.add(s.substring(start, k));
        start = k + 1;
      } else if (c == 0x0D && k + 1 < s.length) {
        _parser.add(s.substring(start, k));
        if (s.codeUnitAt(k + 1) == 0x0A) {
          k++;
        }
        start = k + 1;
      }
    }
    _tail.write(s.substring(start));
    _tailReturn = s.endsWith('\r') && start < s.length;
  }
}

/// The blocks settled from [_from] to [_to], then the open ones: a list
/// that stays as it is, as [MarkdownStream._settled] only grows, made
/// without copying either.
final class _Blocks extends ListBase<MdBlock> {
  _Blocks(this._settled, this._from, this._to, this._open);

  final List<MdBlock> _settled;
  final int _from;
  final int _to;
  final List<MdBlock> _open;

  @override
  int get length => _to - _from + _open.length;

  @override
  MdBlock operator [](int index) {
    RangeError.checkValidIndex(index, this);
    final k = _from + index;
    return k < _to ? _settled[k] : _open[k - _to];
  }

  @override
  void operator []=(int index, MdBlock value) =>
      throw UnsupportedError('the blocks of a MarkdownStream are unmodifiable');

  @override
  set length(int length) =>
      throw UnsupportedError('the blocks of a MarkdownStream are unmodifiable');
}

/// [fresh], with each part of it that equals the matching part of [old]
/// replaced by that part of [old]: [old] itself where all of it is equal.
///
/// A part the parser gave again, a closed item or block, is the very part,
/// so only the rest is compared.
MdBlock _keep(MdBlock old, MdBlock fresh) {
  if (identical(old, fresh)) {
    return old;
  }
  switch ((old, fresh)) {
    case (MdBlockQuote(children: final was), MdBlockQuote(children: final now)):
      final children = _keepAll(was, now);
      return identical(children, was) ? old : MdBlockQuote(children);
    case (
          MdAlert(:final kind, children: final was, :final title),
          MdAlert(
            kind: final kindNow,
            children: final now,
            title: final titleNow,
          ),
        )
        when kind == kindNow && title == titleNow:
      final children = _keepAll(was, now);
      return identical(children, was)
          ? old
          : MdAlert(kind, children, title: title);
    case (final MdList was, final MdList now):
      final items = _keepEach(was.items, now.items, _keepItem);
      return identical(items, was.items) &&
              was.start == now.start &&
              was.marker == now.marker &&
              was.tight == now.tight
          ? old
          : MdList(
              items,
              start: now.start,
              marker: now.marker,
              tight: now.tight,
            );
    case _:
      return old == fresh ? old : fresh;
  }
}

MdListItem _keepItem(MdListItem old, MdListItem fresh) {
  if (identical(old, fresh)) {
    return old;
  }
  final children = _keepAll(old.children, fresh.children);
  return identical(children, old.children) && old.checked == fresh.checked
      ? old
      : MdListItem(children, checked: fresh.checked);
}

List<MdBlock> _keepAll(List<MdBlock> old, List<MdBlock> fresh) =>
    _keepEach(old, fresh, _keep);

/// [fresh], each of it kept of the one of [old] at its index by [keep]:
/// [old] itself where every one is kept and there are as many.
///
/// Of two lists of one stream's rows or items the elements before the
/// shorter's own are the very ones, so only those after are compared. A
/// [fresh] that shares elements of a list keeps sharing them: an element
/// that was kept of an old one is put in that list in place of the one it
/// holds, the same as it.
List<T> _keepEach<T>(List<T> old, List<T> fresh, T Function(T, T) keep) {
  var from = 0;
  var shared = 0;
  if (fresh is SharedList<T>) {
    shared = fresh.shared;
    if (old is SharedList<T> && identical(old.backing, fresh.backing)) {
      from = old.shared < shared ? old.shared : shared;
    }
  }
  var same = old.length == fresh.length;
  final kept = <T>[];
  for (var k = from; k < fresh.length; k++) {
    comparedElements++;
    final one = k < old.length ? keep(old[k], fresh[k]) : fresh[k];
    same = same && identical(one, old[k]);
    if (k >= shared) {
      kept.add(one);
    } else if (!identical(one, fresh[k])) {
      (fresh as SharedList<T>).backing[k] = one;
    }
  }
  if (same) {
    return old;
  }
  return fresh is SharedList<T>
      ? SharedList(fresh.backing, shared, kept)
      : kept;
}
