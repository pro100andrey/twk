/// A Markdown document as widgets: [MarkdownView].
library;

import 'dart:math' as math;

import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart' show RenderParagraph;

import '../highlight/highlight.dart';
import 'appended.dart';
import 'inline_spans.dart';
import 'layout.dart';
import 'markdown_theme.dart';
import 'nodes.dart';
import 'references.dart';
import 'stream.dart';

// Examples can assume:
// import 'package:twk/twk.dart';
// late String readme, help, answer, lastPiece;
// void setState(void Function() fn) {}
// bool open(String destination) => true;

/// The Markdown document [data] as widgets, its blocks one under another
/// with a blank row between them, in the styles of [theme], by default
/// [MarkdownTheme.from] the [Theme].
///
/// A paragraph or a heading is a [Text.rich] that wraps by words: CJK
/// text between its characters, wide characters as wide as the terminal
/// draws them. Emphasis, strong and struck text, code spans, links and
/// images take their styles over the text's; a link, and an image, which
/// shows its description (its source when it has none), is a hyperlink
/// (OSC 8) to its destination. A reference is a link once a definition of
/// its label has arrived, before it or after, and its text, such as
/// `[label]`, until then. A line ending within a paragraph is a space.
/// While the mouse is over a link or an image, in a paragraph, a heading
/// or a table, the pointer has the shape of a hand
/// ([PointerShape.pointer]), where the terminal shows the pointer's shape
/// (see [MouseRegion.cursor]); then, and only while the view has a link,
/// the terminal reports the mouse's motion.
///
/// A list item has its marker before its blocks, which wrap under their
/// own first column: a bullet by the depth of the list, `•`, `◦`, `•` and
/// round again ([Glyphs.bullet] and [Glyphs.taskPending]); a number and its
/// delimiter, aligned at their right; a box, `[ ]` or `[x]` (the
/// theme's checkbox marks), in place of a bullet or after a number for a
/// task item. A
/// loose list has a blank row between its items and their blocks, a tight
/// one none. A block quote has a bar down its left side, its blocks in the
/// quote style. A block of code is a [CodeView] in the language the first
/// word of its info string names ([languageNamed]: plain text where none
/// does), on the code block fill, a cell in from either side, its lines
/// broken as [codeWrap] says, a tab moving to the next multiple of
/// [tabWidth] columns. A table shows all its rows as a [Table] does, a row
/// a line, its columns as wide as their text within the width and aligned
/// as the delimiter row says, with lines between them and under the
/// header; each row is made once and kept, so that a table streaming in
/// lays out the row added alone; the mouse goes through it, so that the
/// wheel over it scrolls what is around the view. A thematic break is a
/// line across.
///
/// The bullets, numbers, boxes and bars are not text: below a
/// [SelectionArea], which the app puts around the view (around many, to
/// select across them), only the text of the blocks is selected and
/// copied.
///
/// When [data] is the [data] before with text added at its end, as when
/// an answer streams in, only what that text may change is parsed again
/// ([MarkdownStream.add]). To see that it is, the view compares the [data]
/// before with the start of the new, the whole of it, unless [appended]
/// says what was added: then only that. The widgets of a block are made
/// once: a block the text leaves as it was, the very same block, keeps its
/// widgets, and they are not built again, unless a definition one of its
/// references uses changed; so does an item a growing list keeps. Other
/// new [data] is parsed whole. [MarkdownView.blocks] shows blocks parsed
/// already. The view takes the width it is given, which must be bounded,
/// and is as tall as its blocks: in a [SingleChildScrollView] to scroll.
///
/// The links can be the app's own, as a chat's or a help viewer's are: with
/// an [onLinkTap], a click on a link or an image (the left button pressed
/// and released on the same cell of it) tells it the destination and the
/// title, where the terminal would otherwise be left to open the
/// hyperlink; the innermost, of an image in a link. The hyperlink is still
/// written, unless [hyperlinks] is false, and only for the schemes of
/// [hyperlinkSchemes] (the web's and mail's by default), as a document
/// that came from outside (a model's answer) may link to `javascript:`
/// or `file:` a click would open; a link in a table is clicked only while
/// it is. [onLinkTap] is told of every link, whatever its scheme, as the
/// document wrote it. Links take no focus, nor keys: they are runs of text
/// that wraps, many to a document and many documents to a chat, which Tab
/// would otherwise have to cross one by one; an app that wants them from
/// the keyboard lists them itself. The headings, with the slugs GitHub
/// gives them ([markdownHeadings]), are those of its [controller], which
/// scrolls to one ([MarkdownController.scrollToHeading]): a link to
/// `#slug` the app follows so.
///
/// A README that scrolls, its text selected and copied with the mouse:
///
/// ```dart
/// SelectionArea(
///   child: SingleChildScrollView(child: MarkdownView(readme)),
/// )
/// ```
///
/// An answer streamed in, each piece given as [appended], so that a piece
/// costs its own length and the blocks it leaves as they were keep their
/// widgets:
///
/// ```dart
/// // in the State of the chat, on each piece of the answer
/// void onPiece(String piece) => setState(() {
///   answer += piece;
///   lastPiece = piece;
/// });
///
/// // in its build
/// Widget build(BuildContext context) =>
///     MarkdownView(answer, appended: lastPiece);
/// ```
///
/// See also:
///
///  * [MarkdownStream], to put the blocks of an answer in the terminal's
///    history as they settle, with [MarkdownView.blocks].
///  * [MarkdownController], the headings of the view and scrolling to one.
///  * [MarkdownTheme], the styles of its parts.
final class MarkdownView extends StatefulWidget {
  /// Shows the document [data], parsing it again only where text was
  /// added at its end, [appended] if the caller says what; code blocks
  /// broken between graphemes with tabs 4 columns apart, links hyperlinks
  /// the terminal opens unless [onLinkTap] takes their clicks.
  const MarkdownView(
    String this.data, {
    super.key,
    this.appended,
    this.theme,
    this.codeWrap = TextWrap.grapheme,
    this.tabWidth = 4,
    this.onLinkTap,
    this.hyperlinks = true,
    this.hyperlinkSchemes = webSchemes,
    this.controller,
  }) : blocks = null,
       definitions = const {},
       assert(tabWidth > 0, 'tabWidth < 1');

  /// [blocks] parsed already, shown as those of a document are, their
  /// references resolved by [definitions]: such as the blocks of an answer
  /// still live, and each block of it gone to the terminal's history (see
  /// [MarkdownStream]). A block given again, the very same block, keeps its
  /// widgets, as one of [data] does.
  const MarkdownView.blocks(
    List<MdBlock> this.blocks, {
    super.key,
    this.definitions = const {},
    this.theme,
    this.codeWrap = TextWrap.grapheme,
    this.tabWidth = 4,
    this.onLinkTap,
    this.hyperlinks = true,
    this.hyperlinkSchemes = webSchemes,
    this.controller,
  }) : data = null,
       appended = null,
       assert(tabWidth > 0, 'tabWidth < 1');

  /// The document; null where [blocks] are given.
  final String? data;

  /// The blocks given in place of a document; null where [data] is.
  final List<MdBlock>? blocks;

  /// The text added at the end of the [data] of the view before to make
  /// this [data], where the caller knows it, as a chat does the piece of an
  /// answer that just arrived: the view then compares only that much of
  /// [data], as long as [data] is as long as the [data] before and this
  /// together, and the piece of a long answer costs its own length rather
  /// than the answer's. Null, or not of that length, and the whole of the
  /// [data] before is compared with the start of [data].
  ///
  /// It must be all [data] has after the [data] before, where the length
  /// says it is: the view does not read the rest again, and an assert
  /// checks it. Given again with [data] as it was, it is not added again.
  final String? appended;

  /// The link reference definitions the references of [blocks] resolve by,
  /// by the [normalizeLabel] of their label. A document's are its own.
  final Map<String, MdDefinition> definitions;

  /// The styles; null for [MarkdownTheme.from] the [Theme].
  final MarkdownTheme? theme;

  /// How the lines of a block of code break: between any two graphemes by
  /// default, so that none is cut off.
  final TextWrap codeWrap;

  /// Columns between tab stops in blocks of code.
  final int tabWidth;

  /// Told of a click on a link or an image, with its destination (an
  /// image's source) as the document wrote it, of any scheme, and its
  /// title; null leaves the click to the terminal.
  final MarkdownLinkCallback? onLinkTap;

  /// Whether a link and an image are hyperlinks (OSC 8) to their
  /// destination, which the terminal opens; false leaves them to
  /// [onLinkTap].
  final bool hyperlinks;

  /// The schemes, lowercase, of the destinations that are written as
  /// hyperlinks; a link to another (`javascript:`, `file:`, one without a
  /// scheme, as `#install` or `notes.md`) is shown as a link and left to
  /// [onLinkTap].
  final Set<String> hyperlinkSchemes;

  /// http, https and mailto: what a document from anywhere may link to.
  static const webSchemes = {'http', 'https', 'mailto'};

  /// What has the view's headings and scrolls to one; one view at a time
  /// has it.
  final MarkdownController? controller;

  @override
  State<MarkdownView> createState() => _MarkdownViewState();
}

/// What a [MarkdownView] tells a click on a link with: its [destination]
/// and its [title], null where it has none.
typedef MarkdownLinkCallback = void Function(String destination, String? title);

/// A heading of a document: its [text], its [level], from 1 to 6, and its
/// [slug], the anchor of a link to it (`#slug`).
final class MarkdownHeading {
  /// A heading showing [text], of [level], whose anchor is [slug].
  const MarkdownHeading(this.text, this.level, this.slug);

  /// The text shown, without its styles, line breaks as spaces.
  final String text;

  /// 1 for the topmost heading, `#`, to 6, `######`.
  final int level;

  /// The [text] as GitHub makes it an anchor: lowercase, of letters,
  /// digits, `_`, `-` and spaces made `-`, with `-1`, `-2` and on after it
  /// for each heading before it that had it.
  final String slug;

  @override
  bool operator ==(Object other) =>
      other is MarkdownHeading &&
      other.text == text &&
      other.level == level &&
      other.slug == slug;

  @override
  int get hashCode => Object.hash(text, level, slug);

  @override
  String toString() => 'MarkdownHeading($text, $level, #$slug)';
}

/// The headings of [blocks] in the order of the document, also those in
/// block quotes and list items, their references resolved by
/// [definitions]; as a [MarkdownView] of them shows them.
List<MarkdownHeading> markdownHeadings(
  List<MdBlock> blocks, [
  Map<String, MdDefinition> definitions = const {},
]) => _headingsOf(blocks, definitions).$1;

/// The headings of [blocks] and the nodes they are of.
(List<MarkdownHeading>, List<MdHeading>) _headingsOf(
  List<MdBlock> blocks,
  Map<String, MdDefinition> definitions,
) {
  final nodes = _headingNodesOf(blocks);
  return (_headingsFrom(nodes, definitions), nodes);
}

/// The heading nodes of [blocks], in order, those in quotes and lists too.
List<MdHeading> _headingNodesOf(List<MdBlock> blocks) {
  final nodes = <MdHeading>[];
  void collect(List<MdBlock> blocks) {
    for (final block in blocks) {
      switch (block) {
        case final MdHeading heading:
          nodes.add(heading);
        case MdBlockQuote(:final children):
          collect(children);
        case MdList(:final items):
          for (final item in items) {
            collect(item.children);
          }
        case MdParagraph() || MdCodeBlock() || MdThematicBreak() || MdTable():
          break;
      }
    }
  }

  collect(blocks);
  return nodes;
}

/// The headings of [nodes], their references resolved by [definitions],
/// each slug told apart from those before it by a number; adds the labels
/// they refer to to [uses], each with its definition.
List<MarkdownHeading> _headingsFrom(
  List<MdHeading> nodes,
  Map<String, MdDefinition> definitions, [
  _Uses? uses,
]) {
  final seen = <String, int>{};
  return [
    for (final node in nodes)
      () {
        final (:text, :base) = _headingText(node, definitions, uses);
        var slug = base;
        while (seen.containsKey(slug)) {
          final n = seen[base]! + 1;
          seen[base] = n;
          slug = '$base-$n';
        }
        seen[slug] = 0;
        return MarkdownHeading(text, node.level, slug);
      }(),
  ];
}

/// The text of [heading], its references resolved by [definitions], and
/// the slug it makes before a number tells it from another: kept by the
/// node, as a document that streams in keeps its settled headings, and
/// made again for one with a reference where a label it refers to is
/// defined otherwise now, in other definitions or in the same changed.
/// Adds those labels to [uses], each with its definition.
({String text, String base}) _headingText(
  MdHeading heading,
  Map<String, MdDefinition> definitions, [
  _Uses? uses,
]) {
  final kept = _headingTexts[heading];
  if (kept != null && _definedAs(kept.uses, definitions)) {
    if (uses != null && kept.uses.isNotEmpty) {
      uses.addAll(kept.uses);
    }
    return (text: kept.text, base: kept.base);
  }
  final text = _plain(resolveInlines(heading.children, definitions));
  final base = text
      .toLowerCase()
      .replaceAll(_notInSlug, '')
      .replaceAll(' ', '-');
  final own = <String, MdDefinition?>{};
  _referIn(heading.children, definitions, own);
  _headingTexts[heading] = (text: text, base: base, uses: own);
  uses?.addAll(own);
  return (text: text, base: base);
}

/// The texts and slugs of the headings made, by the node, with the labels
/// they refer to, each with the definition it was made by.
final _headingTexts = Expando<({String text, String base, _Uses uses})>();

/// Whether each label of [uses] is defined in [definitions] as it says.
bool _definedAs(_Uses? uses, Map<String, MdDefinition> definitions) {
  if (uses == null || uses.isEmpty) {
    return true;
  }
  for (final MapEntry(:key, :value) in uses.entries) {
    if (definitions[key] != value) {
      return false;
    }
  }
  return true;
}

/// Adds the labels of the references in [inlines] to [uses], each with
/// its definition in [definitions].
void _referIn(
  List<MdInline> inlines,
  Map<String, MdDefinition> definitions,
  _Uses uses,
) {
  for (final inline in inlines) {
    switch (inline) {
      case MdReference(:final label, :final children):
        final key = normalizeLabel(label);
        uses[key] = definitions[key];
        _referIn(children, definitions, uses);
      case MdEmphasis(:final children) ||
          MdStrong(:final children) ||
          MdStrikethrough(:final children) ||
          MdLink(:final children) ||
          MdImage(:final children):
        _referIn(children, definitions, uses);
      case MdText() || MdCode() || MdSoftBreak() || MdHardBreak():
        break;
    }
  }
}

/// What a slug leaves out of the text: all but letters, marks, digits,
/// connectors such as `_`, spaces and `-`.
final _notInSlug = RegExp(r'[^\p{L}\p{M}\p{N}\p{Pc} -]', unicode: true);

/// The text [inlines] show, resolved already, line breaks as spaces.
String _plain(List<MdInline> inlines) {
  final out = StringBuffer();
  void add(List<MdInline> inlines) {
    for (final inline in inlines) {
      switch (inline) {
        case MdText(:final text):
          out.write(text);
        case MdCode(:final code):
          out.write(code);
        case MdImage(:final source, :final alt):
          out.write(alt.isEmpty ? source : alt);
        case MdEmphasis(:final children) ||
            MdStrong(:final children) ||
            MdStrikethrough(:final children) ||
            MdLink(:final children) ||
            MdReference(:final children):
          add(children);
        case MdSoftBreak() || MdHardBreak():
          out.write(' ');
      }
    }
  }

  add(inlines);
  return out.toString();
}

/// The headings of a [MarkdownView], given to it as its `controller`, and
/// a way to scroll to one: [headings], whose listeners are told as they
/// change, after the frame that changed them, also while a document
/// streams in; [scrollToHeading]. One view at a time has it: given to
/// one built in place of its view, it goes over to that one.
///
/// A help page whose `#install` links scroll to their heading, the other
/// links left to the app:
///
/// ```dart
/// final controller = MarkdownController();
/// SingleChildScrollView(
///   child: MarkdownView(
///     help,
///     controller: controller,
///     onLinkTap: (destination, _) => destination.startsWith('#')
///         ? controller.scrollToHeading(destination)
///         : open(destination),
///   ),
/// );
/// ```
final class MarkdownController extends ChangeNotifier {
  /// A controller with no headings until a [MarkdownView] has it.
  MarkdownController();

  final _hosts = ControllerHost<_MarkdownViewState>();

  _MarkdownViewState? get _state => _hosts.host;

  /// The headings of the view's document ([markdownHeadings]); none while
  /// no view has the controller.
  List<MarkdownHeading> get headings => _state?._headings ?? const [];

  /// Scrolls each scrollable around the view, the nearest first, the least
  /// that shows the heading whose [MarkdownHeading.slug] is [slug], with or
  /// without a `#` before it ([Scrollable.ensureVisible]); whether the view
  /// shows such a heading, laid out already.
  bool scrollToHeading(String slug) =>
      _state?._scrollTo(slug.startsWith('#') ? slug.substring(1) : slug) ??
      false;

  /// [state] serves the controller, in place of the view that did.
  void _attach(_MarkdownViewState state) => _hosts.attach(state);

  /// [state] lets go of the controller: where no view takes it over and it
  /// had headings, the listeners are told after the build.
  void _detach(_MarkdownViewState state) => _hosts.detach(
    state,
    state._headings.isNotEmpty ? notifyListeners : null,
  );

  /// Tells the listeners after the build, unless the controller is
  /// disposed by then.
  void _tell() => _hosts.afterBuild(notifyListeners);

  @override
  void dispose() {
    _hosts.dispose();
    super.dispose();
  }
}

/// The labels of references a widget was made with, by [normalizeLabel],
/// and the definition each had then: null for none.
typedef _Uses = Map<String, MdDefinition?>;

/// Shared cache entry contract for checking reference definition staleness.
abstract interface class _DefsCached {
  _Uses? get uses;
  int get defsGen;
  set defsGen(int value);
}

/// The widget made for a block or a list item, what else it was made by,
/// and the definitions its references had.
final class _Made implements _DefsCached {
  _Made(
    this.widget,
    this.by,
    this.uses, {
    required this.linked,
    required this.gen,
    required this.defsGen,
  });

  final Widget widget;
  final Object by;
  @override
  final _Uses? uses;

  /// Whether the widget shows a link or an image.
  final bool linked;

  /// The build pass in which this entry was last used.
  int gen;

  /// The stream definitions generation this entry's references were last
  /// verified against.
  @override
  int defsGen;
}

final class _MarkdownViewState extends State<MarkdownView> {
  /// What [MarkdownView.data] is parsed by; null where blocks are given.
  MarkdownStream? _stream;

  /// The text [_stream] holds.
  var _parsed = '';

  /// The widget made for each block and item, by the very object.
  final _made = Map<Object, _Made>.identity();

  /// What each row of a table was made into, by the very row: a table
  /// that grows a row at a time keeps its rows and makes the new one alone.
  /// Dropped with [_made].
  final _rowsMade = Map<Object, _TableRowMade>.identity();

  /// Build generation for pruning stale entries from [_made] and [_rowsMade].
  var _gen = 0;
  var _visited = 0;
  var _rowsVisited = 0;

  /// Stream definition identity tracking for skipping reference re-checks.
  Map<String, MdDefinition>? _lastStreamDefs;
  var _defsGen = 0;

  /// What every widget in [_made] was made with; a change drops them.
  Object? _madeWith;

  late MarkdownTheme _theme;

  /// What the widgets are made with, set in each build.
  late MarkdownRenderOptions _options;

  /// [MarkdownView.hyperlinkSchemes] as a value, made again only when the
  /// set given is another object.
  Set<String>? _schemesOf;
  SchemeSet _schemes = SchemeSet.web;

  /// The theme made from [_madeFrom] ([MarkdownTheme.from]), kept while the
  /// app's theme is the same object, so that a build makes none.
  late MarkdownTheme _fromTheme;
  ThemeData? _madeFrom;
  var _definitions = const <String, MdDefinition>{};

  /// Whether a widget made or kept since this was last cleared shows a
  /// link or an image.
  var _linked = false;

  /// The headings of the blocks shown, while there is a controller, and
  /// the nodes they are of.
  var _headings = const <MarkdownHeading>[];
  var _headingNodes = const <MdHeading>[];

  // the controller the headings were found for, and the labels they refer
  // to, each with the definition they were found by
  MarkdownController? _headingsFor;

  // the stream and its headings' revision they were found at
  MarkdownStream? _headingsStream;
  int? _headingsRevision;
  _Uses _headingUses = const {};

  @override
  void initState() {
    super.initState();
    widget.controller?._attach(this);
    _parse();
  }

  @override
  void didUpdateWidget(MarkdownView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.controller, oldWidget.controller)) {
      oldWidget.controller?._detach(this);
      widget.controller?._attach(this);
      // told to the new one's listeners as found, the same one's too when
      // it comes back
      _headings = const [];
      _headingsFor = null;
    }
    _parse();
  }

  @override
  void dispose() {
    widget.controller?._detach(this);
    _made.clear();
    _rowsMade.clear();
    super.dispose();
  }

  /// Makes [_stream] hold [MarkdownView.data]: adds what it has at its end
  /// to the text held, parses other text whole.
  void _parse() {
    final data = widget.data;
    final stream = _stream;
    if (data == null) {
      if (stream != null) {
        _stream = null;
        _made.clear();
        _rowsMade.clear();
      }
    } else if (stream == null || !identical(data, _parsed)) {
      final added = stream == null
          ? null
          : appendedTo(_parsed, data, widget.appended);
      if (stream == null || added == null) {
        _stream = MarkdownStream(data);
        _made.clear();
        _rowsMade.clear();
      } else {
        stream.add(added);
      }
      _parsed = data;
    }
  }

  MarkdownTheme _themeFrom(ThemeData data) {
    if (!identical(data, _madeFrom)) {
      _madeFrom = data;
      _fromTheme = MarkdownTheme.from(data);
    }
    return _fromTheme;
  }

  @override
  Widget build(BuildContext context) {
    final app = Theme.of(context);
    _theme = widget.theme ?? _themeFrom(app);
    // the list markers are of the app's glyphs and marks, and a table's
    // fill of its background and text, apart from a theme given
    final segmenter = segmenterOf(context);
    if (!identical(widget.hyperlinkSchemes, _schemesOf)) {
      _schemesOf = widget.hyperlinkSchemes;
      _schemes = SchemeSet.of(widget.hyperlinkSchemes);
    }
    _options = MarkdownRenderOptions(
      theme: _theme,
      // the scope's, read here so that the view is made again when it changes
      syntaxTheme: context
          .dependOnInheritedWidgetOfExactType<SyntaxThemeScope>()
          ?.theme,
      glyphs: app.glyphs,
      marks: ThemeMarks.of(context),
      codeWrap: widget.codeWrap,
      tabWidth: widget.tabWidth,
      hyperlinks: widget.hyperlinks,
      schemes: _schemes,
    );
    final madeWith = (
      _options,
      app.background,
      app.text,
      // what the widths of a table's cells are measured by
      segmenter.mode,
      segmenter.ambiguousWidth,
    );
    if (madeWith != _madeWith) {
      _madeWith = madeWith;
      _made.clear();
      _rowsMade.clear();
    }
    _gen++;
    _visited = 0;
    _rowsVisited = 0;
    final stream = _stream;
    _definitions = stream?.definitions ?? widget.definitions;
    if (stream != null && !identical(_definitions, _lastStreamDefs)) {
      _lastStreamDefs = _definitions;
      _defsGen++;
    }
    _linked = false;
    final blocks = stream?.blocks ?? widget.blocks!;
    final column = _column(blocks, 0, 1, {});
    if (_made.length > _visited * 2 + 64) {
      _made.removeWhere((_, m) => m.gen != _gen);
    }
    // A settled table reused from `_made` skips row traversal (`_rowsVisited
    // == 0`); only prune `_rowsMade` when rows were actually visited or the
    // table cache grows past a higher cap.
    if ((_rowsVisited > 0 && _rowsMade.length > _rowsVisited * 2 + 64) ||
        (_rowsVisited == 0 && _rowsMade.length > 512)) {
      _rowsMade.removeWhere((_, r) => r.gen != _gen);
    }
    if (widget.controller case final controller?) {
      _findHeadings(blocks, controller);
    }
    return _LinkPointer(
      linked: _linked,
      shaped: widget.hyperlinks || widget.onLinkTap != null,
      onLinkTap: widget.onLinkTap,
      child: column,
    );
  }

  /// Keeps the headings of [blocks]; tells [controller]'s listeners, after
  /// this frame, where they changed.
  void _findHeadings(List<MdBlock> blocks, MarkdownController controller) {
    // the stream says whether a heading may have changed: no block is
    // walked while it says none did
    final stream = _stream;
    final revision = stream?.headingsRevision;
    if (revision != null &&
        identical(controller, _headingsFor) &&
        identical(stream, _headingsStream) &&
        revision == _headingsRevision &&
        _stillDefined(_headingUses)) {
      return;
    }
    _headingsStream = stream;
    _headingsRevision = revision;
    final nodes = _headingNodesOf(blocks);
    // the same nodes, their labels defined as they were: the same
    // headings, a document that streams in on past its last heading
    // counting none
    if (identical(controller, _headingsFor) &&
        _sameNodes(nodes, _headingNodes) &&
        _stillDefined(_headingUses)) {
      return;
    }
    _headingsFor = controller;
    final uses = <String, MdDefinition?>{};
    final headings = _headingsFrom(nodes, _definitions, uses);
    _headingUses = uses;
    _headingNodes = nodes;
    if (!_sameHeadings(headings, _headings)) {
      _headings = headings;
      controller._tell();
    }
  }

  static bool _sameNodes(List<MdHeading> a, List<MdHeading> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var k = 0; k < a.length; k++) {
      if (!identical(a[k], b[k])) {
        return false;
      }
    }
    return true;
  }

  static bool _sameHeadings(List<MarkdownHeading> a, List<MarkdownHeading> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var k = 0; k < a.length; k++) {
      if (a[k] != b[k]) {
        return false;
      }
    }
    return true;
  }

  /// See [MarkdownController.scrollToHeading].
  bool _scrollTo(String slug) {
    final k = _headings.indexWhere((heading) => heading.slug == slug);
    if (k < 0 || !mounted) {
      return false;
    }
    final node = _headingNodes[k];
    Element? found;
    void visit(Element element) {
      if (found != null) {
        return;
      }
      if (element.widget case _HeadingMark(:final heading)
          when identical(heading, node)) {
        found = element;
      } else {
        element.visitChildren(visit);
      }
    }

    (context as Element).visitChildren(visit);
    final element = found;
    if (element == null || element.findRenderObject() == null) {
      return false;
    }
    Scrollable.ensureVisible(element);
    return true;
  }

  /// [blocks] one under another, [gap] rows apart, lists in them [depth]
  /// lists deep; adds the definitions their references use to [uses].
  Widget _column(List<MdBlock> blocks, int depth, int gap, _Uses uses) =>
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: gap,
        children: [for (final block in blocks) _block(block, depth, uses)],
      );

  /// The widget made for [node], a block or a list item, where that was
  /// made [by] the same and its references have the definitions they had;
  /// adds the definitions its references use to [uses]. Null where it is
  /// to be made again, by [_made].
  Widget? _kept(Object node, Object by, _Uses uses) {
    final made = _made[node];
    if (made == null || made.by != by || !_stillDefinedCached(made)) {
      return null;
    }
    made.gen = _gen;
    _visited++;
    final keptUses = made.uses;
    if (keptUses != null && keptUses.isNotEmpty) {
      uses.addAll(keptUses);
    }
    _linked = _linked || made.linked;
    return made.widget;
  }

  /// The widget [make] makes for [node], remembered as made [by] what it
  /// was; adds the definitions its references use to [uses].
  Widget _make(
    Object node,
    Object by,
    _Uses uses,
    Widget Function(_Uses uses) make,
  ) {
    final own = <String, MdDefinition?>{};
    final outer = _linked;
    _linked = false;
    final widget = make(own);
    _made[node] = _Made(
      widget,
      by,
      own.isEmpty ? null : own,
      linked: _linked,
      gen: _gen,
      defsGen: _stream != null ? _defsGen : -1,
    );
    _visited++;
    if (own.isNotEmpty) {
      uses.addAll(own);
    }
    _linked = outer || _linked;
    return widget;
  }

  bool _stillDefinedCached(_DefsCached entry) {
    final u = entry.uses;
    if (u == null || u.isEmpty) {
      return true;
    }
    if (_stream != null && entry.defsGen == _defsGen) {
      return true;
    }
    if (_definedAs(u, _definitions)) {
      if (_stream != null) {
        entry.defsGen = _defsGen;
      }
      return true;
    }
    return false;
  }

  bool _stillDefined(_Uses? uses) => _definedAs(uses, _definitions);

  Widget _block(MdBlock block, int depth, _Uses uses) =>
      _kept(block, depth, uses) ?? _newBlock(block, depth, uses);

  /// Apart from [_block], whose context the closure would otherwise cost
  /// for every block kept.
  Widget _newBlock(MdBlock block, int depth, _Uses uses) =>
      _make(block, depth, uses, (uses) => _makeBlock(block, depth, uses));

  Widget _makeBlock(MdBlock block, int depth, _Uses uses) => switch (block) {
    MdParagraph(:final children) => _text(children, uses),
    final MdHeading heading => _HeadingMark(
      heading,
      child: _text(
        heading.children,
        uses,
        style: _theme.heading(heading.level),
      ),
    ),
    MdCodeBlock(:final code, :final language) => () {
      final codeView = CodeView(
        code,
        language: languageNamed(language),
        tabWidth: widget.tabWidth,
        wrap: widget.codeWrap,
      );
      final needsScope =
          _options.syntaxTheme == null &&
          widget.theme != null &&
          _theme.syntax != const SyntaxTheme();
      return Box(
        style: _theme.codeBlock,
        padding: const EdgeInsets.x(1),
        child: needsScope
            ? SyntaxThemeScope(theme: _theme.syntax, child: codeView)
            : codeView,
      );
    }(),
    MdThematicBreak() => Divider(style: _theme.rule),
    MdBlockQuote(:final children) => Box(
      border: Border(left: _theme.quoteBar),
      padding: const EdgeInsets.only(left: 1),
      child: DefaultTextStyle(
        style: _theme.quote,
        child: _column(children, depth, 1, uses),
      ),
    ),
    final MdList list => _list(list, depth, uses),
    final MdTable table => _table(table, uses),
  };

  /// [inlines] as a [Text.rich] in [style], which knows its links.
  Widget _text(
    List<MdInline> inlines,
    _Uses uses, {
    Style style = const Style(),
  }) {
    final links = <InlineLink>[];
    final text = Text.rich(_spans(inlines, uses, links), style: style);
    return links.isEmpty ? text : _Links(links, child: text);
  }

  Widget _list(MdList list, int depth, _Uses uses) {
    final items = list.items;
    final start = list.start;
    final (:markers, :column) = listMarkers(
      list,
      depth,
      _options.glyphs,
      _options.marks,
      segmenterOf(context),
    );
    final gap = list.tight ? 0 : 1;
    final columnKey = column.join('\n');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: gap,
      children: [
        for (var k = 0; k < items.length; k++)
          _item(
            items[k],
            (depth, gap, markers[k], columnKey),
            markers[k],
            column,
            depth,
            uses,
            end: start != null,
          ),
      ],
    );
  }

  /// The widget of [item], marked by [marker] in a column of [column]'s
  /// width, made [by] these.
  Widget _item(
    MdListItem item,
    (int, int, String, String) by,
    String marker,
    List<String> column,
    int depth,
    _Uses uses, {
    required bool end,
  }) =>
      _kept(item, by, uses) ??
      _newItem(item, by, marker, column, depth, uses, end: end);

  /// Apart from [_item], whose context the closure would otherwise cost
  /// for every item kept.
  Widget _newItem(
    MdListItem item,
    (int, int, String, String) by,
    String marker,
    List<String> column,
    int depth,
    _Uses uses, {
    required bool end,
  }) => _make(
    item,
    by,
    uses,
    (uses) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 1,
      children: [
        _Marker(marker, column: column, end: end, style: _theme.marker),
        Expanded(child: _column(item.children, depth + 1, by.$2, uses)),
      ],
    ),
  );

  /// [table], drawn as a `Table` would draw it, one row a line: the
  /// columns as wide as their text, given up widest first where they do not
  /// fit (`computeTableColumns`, as `markdownLines` lays them out), three
  /// cells apart, one where they would not fit, with a line down the middle,
  /// a rule under the header as wide as the columns; but a row made once,
  /// kept by its row while the widths of the columns stay, so that a table
  /// that grows a row at a time lays out the new row alone (a `Table` as
  /// tall as its rows builds them all again).
  Widget _table(MdTable table, _Uses uses) {
    final theme = Theme.of(context);
    final segmenter = segmenterOf(context);
    final headerLinkLists = <List<InlineLink>>[];
    final headerCells = [
      for (final cell in table.header)
        () {
          final cellLinks = <InlineLink>[];
          final spans = _spans(cell, uses, cellLinks);
          headerLinkLists.add(cellLinks);
          return spans;
        }(),
    ];
    final rows = [for (final row in table.rows) _row(row, uses, segmenter)];
    final count = table.align.length;
    // what each column wants, and cannot do with less than
    final wants = List<int>.filled(count, 0);
    final least = List<int>.filled(count, 1);
    for (var j = 0; j < count && j < headerCells.length; j++) {
      final size = measureCell(segmenter, headerCells[j]);
      wants[j] = size.wants;
      least[j] = size.least;
    }
    for (final row in rows) {
      for (var j = 0; j < count && j < row.wants.length; j++) {
        if (row.wants[j] > wants[j]) {
          wants[j] = row.wants[j];
        }
        if (row.least[j] > least[j]) {
          least[j] = row.least[j];
        }
      }
    }
    final lines = theme.glyphs.borderOf(BorderType.single);
    final align = [
      for (final a in table.align)
        switch (a) {
          MdAlign.none || MdAlign.left => TextAlign.left,
          MdAlign.center => TextAlign.center,
          MdAlign.right => TextAlign.right,
        },
    ];
    return _Inert(
      child: _TableHeight(
        rows.length + 2,
        child: LayoutBuilder(
          builder: (cellContext, c) {
            // as a Table fills its cells: opaque, over the theme's background,
            // inheriting DefaultTextStyle from enclosing blocks (e.g. quotes)
            final base = _opaque(
              theme.background
                  .merge(theme.text)
                  .merge(DefaultTextStyle.of(cellContext)),
            );
            final look = _TableLook(
              base: base,
              header: base.merge(_theme.tableHeader),
              border: _theme.tableBorder,
              lines: lines,
              align: align,
            );
            final columns = computeTableColumns(
              wants: wants,
              least: least,
              available: c.maxWidth < BoxConstraints.unbounded
                  ? c.maxWidth
                  : null,
            );
            // the rows as wide as the room, filled, the rule across it, as a
            // Table's are; as wide as their columns where it has no bound
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: c.maxWidth < BoxConstraints.unbounded
                  ? CrossAxisAlignment.stretch
                  : CrossAxisAlignment.start,
              children: [
                _TableRow(
                  columns: columns,
                  look: look,
                  style: look.header,
                  rule: true,
                  children: [
                    for (var j = 0; j < columns.widths.length; j++)
                      () {
                        final cell = Text.rich(
                          j < headerCells.length ? headerCells[j] : const [],
                          style: look.header,
                          textAlign: look.align[j],
                        );
                        final cellLinks = j < headerLinkLists.length
                            ? headerLinkLists[j]
                            : const <InlineLink>[];
                        return cellLinks.isEmpty
                            ? cell
                            : _Links(cellLinks, child: cell);
                      }(),
                  ],
                ),
                for (final row in rows) row.widgetFor(columns, look),
              ],
            );
          },
        ),
      ),
    );
  }

  /// What [row] is made into, its cells' spans, links per cell, and the
  /// columns each wants and cannot do with less than, as [segmenter]
  /// measures them, made once for the row while the definitions its
  /// references use stay.
  _TableRowMade _row(
    List<List<MdInline>> row,
    _Uses uses,
    TextSegmenter segmenter,
  ) {
    final made = _rowsMade[row];
    if (made != null && _stillDefinedCached(made)) {
      made.gen = _gen;
      _rowsVisited++;
      final keptUses = made.uses;
      if (keptUses != null && keptUses.isNotEmpty) {
        uses.addAll(keptUses);
      }
      _linked = _linked || made.linked;
      return made;
    }
    final own = <String, MdDefinition?>{};
    final cellLinks = <List<InlineLink>>[];
    final outer = _linked;
    _linked = false;
    final cells = [
      for (final cell in row)
        () {
          final mine = <InlineLink>[];
          final spans = _spans(cell, own, mine);
          cellLinks.add(mine);
          return spans;
        }(),
    ];
    final wants = <int>[];
    final least = <int>[];
    for (final spans in cells) {
      final size = measureCell(segmenter, spans);
      wants.add(size.wants);
      least.add(size.least);
    }
    final made2 = _TableRowMade(
      cells,
      cellLinks,
      own.isEmpty ? null : own,
      linked: _linked,
      gen: _gen,
      defsGen: _stream != null ? _defsGen : -1,
      wants: wants,
      least: least,
    );
    _rowsMade[row] = made2;
    _rowsVisited++;
    _linked = outer || _linked;
    if (own.isNotEmpty) {
      uses.addAll(own);
    }
    return made2;
  }

  /// [inlines], their references resolved, as spans in their styles;
  /// adds the definitions the references use to [uses], and the links and
  /// images to [links], the innermost first.
  List<Span> _spans(
    List<MdInline> inlines,
    _Uses uses, [
    List<InlineLink>? links,
  ]) {
    final runs = resolveInlineRuns(
      inlines,
      _definitions,
      _theme,
      hyperlinks: _options.hyperlinks,
      schemes: _options.schemes,
    );
    if (runs.used case final used?) {
      uses.addAll(used);
    }
    if (runs.links.isNotEmpty) {
      _linked = true;
      links?.addAll(runs.links);
    }
    return runs.spans;
  }
}

/// [child], a heading of the view: what
/// [MarkdownController.scrollToHeading] finds [heading] by.
final class _HeadingMark extends StatelessWidget {
  const _HeadingMark(this.heading, {required this.child});

  final MdHeading heading;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// [child] in a [MouseRegion] whose pointer has the shape of a hand while
/// the mouse is over a link: a run of a paragraph that a [_Links] around it
/// covers, or a cell whose style links it (OSC 8). Only where the view has
/// a link ([linked]) and a link does something ([shaped]), by the theme's
/// rule, as a `Text`'s link ([ThemeData.pointerMode]). A click on a link,
/// pressed and released on the same cell, it tells [onLinkTap].
final class _LinkPointer extends StatefulWidget {
  const _LinkPointer({
    required this.linked,
    required this.shaped,
    required this.onLinkTap,
    required this.child,
  });

  final bool linked;
  final bool shaped;
  final MarkdownLinkCallback? onLinkTap;
  final Widget child;

  @override
  State<_LinkPointer> createState() => _LinkPointerState();
}

final class _LinkPointerState extends State<_LinkPointer> {
  /// The cell the left button was pressed on, while it is held.
  (int, int)? _pressed;

  @override
  Widget build(BuildContext context) {
    final mode = Theme.of(context).pointerMode;
    final follows = widget.linked && widget.shaped && mode != PointerMode.off;
    final taps = widget.linked && widget.onLinkTap != null;
    return MouseRegion(
      cursorAt: follows
          ? (x, y) => _linkUnder(x, y) != null ? PointerShape.pointer : null
          : null,
      cursorAsksMotion:
          TerminalStatus.of(context)?.handAsksMotion(mode) ?? false,
      behavior: HitTestBehavior.translucent,
      child: Listener(
        onPointerDown: taps ? _down : null,
        onPointerUp: taps ? _up : null,
        behavior: HitTestBehavior.translucent,
        child: widget.child,
      ),
    );
  }

  var _multi = MultiClick();

  // the count of the press under way: 1 for a first click
  var _clicks = 1;

  @override
  void dispose() {
    _multi.cancel();
    super.dispose();
  }

  void _down(PointerEvent event) {
    _pressed = event.button == 0 ? (event.x, event.y) : null;
    if (event.button == 0) {
      final interval = MultiClickScope.intervalOf(context);
      if (interval != _multi.interval) {
        _multi = MultiClick(interval: interval);
      }
      _clicks = _multi.press(event, AppBinding.of(context).twkApp.clock);
    }
  }

  void _up(PointerEvent event) {
    final pressed = _pressed;
    _pressed = null;
    if (event.button != 0) {
      return;
    }
    _multi.release(AppBinding.of(context).twkApp.clock);
    // a double or triple click selects a word or a line: only the first
    // click opens the link
    if (pressed != (event.x, event.y) || _clicks != 1) {
      return;
    }
    if (_linkUnder(event.x, event.y) case final link?) {
      widget.onLinkTap?.call(link.destination, link.title);
    }
  }

  /// The link at the cell [x], [y] of the view, if there is one.
  InlineLink? _linkUnder(int x, int y) {
    final region = context.findRenderObject();
    return region == null ? null : _linkAt(region, x, y, null);
  }

  /// The link at the cell [x], [y] of [object], in its coordinates: of the
  /// cluster there of the deepest paragraph, by the [_RenderLinks]
  /// [around] it; a cell whose style links it, in a table or outside one,
  /// for a link without a title, or with that of the first of the table's
  /// to the same destination.
  static InlineLink? _linkAt(
    RenderObject object,
    int x,
    int y,
    _RenderLinks? around,
  ) {
    if (x < 0 || y < 0 || x >= object.width || y >= object.height) {
      return null;
    }
    if (object is RenderParagraph) {
      final (start, end) = object.textRangeAt(x, y);
      if (end == start) {
        return null;
      }
      if (around != null) {
        for (final link in around.links) {
          if (link.start <= start && start < link.end) {
            return link;
          }
        }
        return null;
      }
      var at = 0;
      for (final (text, pen) in object.spans) {
        at += text.length;
        if (start < at) {
          final destination = pen.link;
          return destination == null
              ? null
              : (start: 0, end: 0, destination: destination, title: null);
        }
      }
      return null;
    }
    final inner = object is _RenderLinks ? object : around;
    InlineLink? found;
    object.visitChildren((child) {
      found ??= _linkAt(
        child,
        x - child.parentData.dx,
        y - child.parentData.dy,
        inner,
      );
    });
    return found;
  }
}

/// [child], a paragraph, a heading or a table cell, whose [links] its
/// render object keeps for the pointer of the view.
final class _Links extends SingleChildRenderObjectWidget {
  const _Links(this.links, {required Widget super.child});

  final List<InlineLink> links;

  @override
  SingleChildRenderObjectElement createElement() => OneChildElement(this);

  @override
  _RenderLinks createRenderObject(BuildContext context) => _RenderLinks(links);

  @override
  void updateRenderObject(BuildContext context, _RenderLinks renderObject) =>
      renderObject.links = links;
}

/// What a [_Links] lays out and paints: its child as its own, hit as it is.
/// Its [links] cover the text of the paragraph it is around.
final class _RenderLinks extends _RenderProxy {
  _RenderLinks(this.links);

  List<InlineLink> links;
}

/// [text] on the first row, in [style] merged onto the [DefaultTextStyle],
/// at the end of a column as wide as the widest of [column] where [end],
/// at its start otherwise. Not a [Text]: a [SelectionArea] leaves it out.
final class _Marker extends LeafRenderObjectWidget {
  const _Marker(
    this.text, {
    required this.column,
    required this.end,
    required this.style,
  });

  final String text;
  final List<String> column;
  final bool end;
  final Style style;

  @override
  _RenderMarker createRenderObject(BuildContext context) => _RenderMarker(
    text,
    column,
    end,
    DefaultTextStyle.of(context).merge(style),
  );

  @override
  void updateRenderObject(BuildContext context, _RenderMarker renderObject) {
    renderObject
      ..text = text
      ..column = column
      ..end = end
      ..style = DefaultTextStyle.of(context).merge(style);
  }
}

/// What a [_Marker] lays out and paints: a row as tall, its text measured
/// as the canvas draws it.
final class _RenderMarker extends RenderObject {
  _RenderMarker(this._text, this._column, this._end, this._style);

  String _text;
  String get text => _text;
  set text(String t) {
    if (t != _text) {
      _text = t;
      markNeedsPaint();
    }
  }

  List<String> _column;
  List<String> get column => _column;
  set column(List<String> c) {
    if (c.length == _column.length) {
      var k = 0;
      while (k < c.length && c[k] == _column[k]) {
        k++;
      }
      if (k == c.length) {
        return;
      }
    }
    _column = c;
    markNeedsLayout();
  }

  bool _end;
  bool get end => _end;
  set end(bool e) {
    if (e != _end) {
      _end = e;
      markNeedsPaint();
    }
  }

  Style _style;
  Style get style => _style;
  set style(Style s) {
    if (s != _style) {
      _style = s;
      markNeedsPaint();
    }
  }

  /// The columns [text] takes as the owner's segmenter measures it.
  int _widthOf(String text) {
    final segmenter = owner?.segmenter;
    return segmenter == null
        ? stringWidth(text)
        : stringWidth(
            text,
            mode: segmenter.mode,
            ambiguousWidth: segmenter.ambiguousWidth,
          );
  }

  int get _columnWidth =>
      _column.fold(0, (widest, text) => math.max(widest, _widthOf(text)));

  @override
  void performLayout(BoxConstraints c) {
    width = c.constrainWidth(_columnWidth);
    height = c.constrainHeight(1);
  }

  @override
  int computeMinIntrinsicWidth(int height) => _columnWidth;

  @override
  int computeMaxIntrinsicWidth(int height) => _columnWidth;

  @override
  int computeMinIntrinsicHeight(int width) => 1;

  @override
  int computeMaxIntrinsicHeight(int width) => 1;

  @override
  void paint(PaintContext ctx) {
    final canvas = ctx.canvas;
    canvas.text(
      _end ? width - _widthOf(_text) : 0,
      0,
      _text,
      _style.penIn(canvas.styles),
    );
  }
}

/// [style] over the terminal's default colors, as a `Table` fills its
/// cells: a pen that paints both colors of a cell, as a repaint boundary's
/// must.
Style _opaque(Style style) =>
    const Style(fg: Color.defaultColor, bg: Color.defaultColor).merge(style);

/// How the rows of a table are drawn: their fill, the header's, the lines'
/// style and type, and each column's alignment. Equal by them.
final class _TableLook {
  const _TableLook({
    required this.base,
    required this.header,
    required this.border,
    required this.lines,
    required this.align,
  });

  final Style base;
  final Style header;
  final Style border;
  final BorderType lines;
  final List<TextAlign> align;

  @override
  bool operator ==(Object other) {
    if (other is! _TableLook ||
        other.base != base ||
        other.header != header ||
        other.border != border ||
        other.lines != lines ||
        other.align.length != align.length) {
      return false;
    }
    for (var j = 0; j < align.length; j++) {
      if (other.align[j] != align[j]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(base, header, border, lines, align.length);
}

/// What a row of a table was made into: the spans of its cells, the links
/// and images in them, the definitions its references used, whether it
/// has a link, the columns each cell wants; and the widget made of it
/// last, kept while the widths and the look it was made for stay.
final class _TableRowMade implements _DefsCached {
  _TableRowMade(
    this.cells,
    this.cellLinks,
    this.uses, {
    required this.linked,
    required this.gen,
    required this.defsGen,
    required this.wants,
    required this.least,
  });

  final List<List<Span>> cells;
  final List<List<InlineLink>> cellLinks;
  @override
  final _Uses? uses;
  final bool linked;
  int gen;
  @override
  int defsGen;
  final List<int> wants;
  final List<int> least;

  // the widget made last, and the widths and look it was made for
  Widget? _widget;
  TableColumns? _columns;
  _TableLook? _look;

  /// The row in [columns], as [look] draws it: the one made last where
  /// they are the same.
  Widget widgetFor(TableColumns columns, _TableLook look) {
    final kept = _widget;
    if (kept != null && look == _look && columns == _columns) {
      return kept;
    }
    _columns = columns;
    _look = look;
    final widths = columns.widths;
    return _widget = _TableRow(
      columns: columns,
      look: look,
      style: look.base,
      children: [
        for (var j = 0; j < widths.length; j++)
          () {
            final cell = Text.rich(
              j < cells.length ? cells[j] : const [],
              style: look.base,
              textAlign: look.align[j],
            );
            final links = j < cellLinks.length
                ? cellLinks[j]
                : const <InlineLink>[];
            return links.isEmpty ? cell : _Links(links, child: cell);
          }(),
      ],
    );
  }
}

/// A row of a table: [children], its cells, side by side in [columns];
/// filled with [style] (over the terminal's background), the lines of
/// [look] down the middle of each gap and, with [rule], under the cells,
/// joined where they cross. One row tall, a row more with [rule].
final class _TableRow extends MultiChildRenderObjectWidget {
  const _TableRow({
    required this.columns,
    required this.look,
    required this.style,
    required super.children,
    this.rule = false,
  });

  final TableColumns columns;
  final _TableLook look;
  final Style style;
  final bool rule;

  @override
  MultiChildRenderObjectElement createElement() => ChildListElement(this);

  @override
  _RenderTableRow createRenderObject(BuildContext context) =>
      _RenderTableRow(columns, look, style, rule: rule);

  @override
  void updateRenderObject(BuildContext context, _RenderTableRow renderObject) =>
      renderObject
        ..columns = columns
        ..look = look
        ..style = style
        ..rule = rule;
}

final class _CellData extends ParentData with ContainerParentDataMixin {}

/// What a [_TableRow] lays out and paints, as a `Table`'s row does: each
/// cell as wide as its column and a row tall, cut off past it.
final class _RenderTableRow extends RenderObject
    with ContainerRenderObjectMixin<_CellData>, SelectionRow {
  _RenderTableRow(
    this._columns,
    this._look,
    this._style, {
    required this._rule,
  });

  TableColumns get columns => _columns;
  TableColumns _columns;
  set columns(TableColumns value) {
    if (value != _columns) {
      _columns = value;
      markNeedsLayout();
    }
  }

  List<int> get _widths => _columns.widths;
  int get _gap => _columns.gap;

  _TableLook get look => _look;
  _TableLook _look;
  set look(_TableLook l) {
    if (l != _look) {
      _look = l;
      markNeedsPaint();
    }
  }

  Style get style => _style;
  Style _style;
  set style(Style s) {
    if (s != _style) {
      _style = s;
      markNeedsPaint();
    }
  }

  bool get rule => _rule;
  bool _rule;
  set rule(bool r) {
    if (r != _rule) {
      _rule = r;
      markNeedsLayout();
    }
  }

  int get _total => _columns.total;

  @override
  void setupParentData(RenderObject child) {
    if (child.parentData is! _CellData) {
      child.parentData = _CellData();
    }
  }

  /// Its own: rows laid out again repaint alone.
  @override
  bool get isRepaintBoundary => true;

  var _rowHeight = 1;

  @override
  int computeMinIntrinsicWidth(int height) => _total;

  @override
  int computeMaxIntrinsicWidth(int height) => _total;

  @override
  int computeMinIntrinsicHeight(int width) => _rowHeight + (_rule ? 1 : 0);

  @override
  int computeMaxIntrinsicHeight(int width) => _rowHeight + (_rule ? 1 : 0);

  @override
  void performLayout(BoxConstraints c) {
    var x = 0;
    var i = 0;
    var maxH = 1;
    for (var child = firstChild; child != null; i++) {
      final w = i < _widths.length ? _widths[i] : 0;
      child.layout(
        w > 0
            ? BoxConstraints(minWidth: w, maxWidth: w)
            : const BoxConstraints.tightFor(width: 0, height: 1),
        parentUsesSize: true,
      );
      if (child.height > maxH) {
        maxH = child.height;
      }
      final at = child.parentData as _CellData
        ..dx = x
        ..dy = 0;
      x += w + _gap;
      child = at.nextSibling;
    }
    _rowHeight = maxH;
    width = c.constrainWidth(_total);
    height = c.constrainHeight(maxH + (_rule ? 1 : 0));
  }

  @override
  void paint(PaintContext ctx) {
    final canvas = ctx.canvas;
    final styles = canvas.styles;
    canvas.fill(0, 0, width, height, _style.penIn(styles));
    for (var child = firstChild; child != null; child = childAfter(child)) {
      final at = child.parentData as _CellData;
      if (at.dx < width && child.width > 0) {
        paintChild(ctx, child);
      }
    }
    if (_look.lines == BorderType.none) {
      return;
    }
    final type = ThemeMarks.border(canvas.segmenter, _look.lines);
    final pen = _style.merge(_look.border).penIn(styles);
    final cells = _rule ? height - 1 : height;
    if (_rule) {
      canvas.fill(
        0,
        cells,
        math.min(width, _total),
        1,
        pen,
        type.glyph(left: true, right: true),
      );
    }
    final down = type.glyph(up: true, down: true);
    final cross = type.glyph(up: true, down: true, left: true, right: true);
    var x = 0;
    for (var i = 0; i + 1 < _widths.length; i++) {
      x += _widths[i] + _gap;
      final line = x - _gap + (_gap - 1) ~/ 2;
      if (line >= 0 && line < width) {
        canvas.fill(line, 0, 1, cells, pen, down);
        if (_rule) {
          canvas.fill(line, cells, 1, 1, pen, cross);
        }
      }
    }
  }
}

/// Gives its [LayoutBuilder] child an initial intrinsic height [estimate] when
/// unlaid-out, while still allowing taller wrapped rows during layout.
final class _TableHeight extends SingleChildRenderObjectWidget {
  const _TableHeight(this.estimate, {required Widget super.child});

  final int estimate;

  @override
  SingleChildRenderObjectElement createElement() => OneChildElement(this);

  @override
  _RenderTableHeight createRenderObject(BuildContext context) =>
      _RenderTableHeight(estimate);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderTableHeight renderObject,
  ) => renderObject.estimate = estimate;
}

final class _RenderTableHeight extends _RenderProxy {
  _RenderTableHeight(this._estimate);

  int get estimate => _estimate;
  int _estimate;
  set estimate(int value) {
    if (_estimate != value) {
      _estimate = value;
      markNeedsLayout();
    }
  }

  @override
  int computeMinIntrinsicHeight(int width) =>
      math.max(_estimate, super.computeMinIntrinsicHeight(width));

  @override
  int computeMaxIntrinsicHeight(int width) =>
      math.max(_estimate, super.computeMaxIntrinsicHeight(width));
}

/// [child] laid out and painted as its own, but not hit by the mouse: the
/// wheel over it goes to a scrollable around it, a press to a
/// [SelectionArea] around it.
final class _Inert extends SingleChildRenderObjectWidget {
  const _Inert({required Widget super.child});

  @override
  SingleChildRenderObjectElement createElement() => OneChildElement(this);

  @override
  _RenderInert createRenderObject(BuildContext context) => _RenderInert();
}

/// What an [_Inert] lays out and paints: as big as its child, never hit.
final class _RenderInert extends _RenderProxy {
  @override
  bool hitTestChildren(HitTestResult result, int x, int y) => false;
}

/// A render object as big as its child, which it lays out and paints as
/// its own.
abstract class _RenderProxy extends RenderObject
    with RenderObjectWithChildMixin {
  @override
  void performLayout(BoxConstraints c) {
    final child = this.child;
    if (child == null) {
      width = c.minWidth;
      height = c.minHeight;
      return;
    }
    child.layout(c, parentUsesSize: true);
    width = child.width;
    height = child.height;
  }

  @override
  int computeMinIntrinsicWidth(int height) =>
      child?.getMinIntrinsicWidth(height) ?? 0;

  @override
  int computeMaxIntrinsicWidth(int height) =>
      child?.getMaxIntrinsicWidth(height) ?? 0;

  @override
  int computeMinIntrinsicHeight(int width) =>
      child?.getMinIntrinsicHeight(width) ?? 0;

  @override
  int computeMaxIntrinsicHeight(int width) =>
      child?.getMaxIntrinsicHeight(width) ?? 0;

  @override
  void paint(PaintContext ctx) {
    final child = this.child;
    if (child != null) {
      paintChild(ctx, child);
    }
  }
}
