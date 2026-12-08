/// A Markdown document as widgets: [MarkdownView].
library;

import 'package:twk/twk.dart';

import '../document/document.dart';
import '../highlight/highlight.dart';
import '../viewport/viewport.dart';
import 'appended.dart';
import 'layout.dart';
import 'markdown_document.dart';
import 'markdown_theme.dart';
import 'nodes.dart';
import 'references.dart';
import 'stream.dart';
import 'syntax.dart';

// Examples can assume:
// import 'package:twk/twk.dart';
// late String readme, help, answer, lastPiece;
// late MarkdownController follow;
// void setState(void Function() fn) {}
// bool open(String destination) => true;

/// The Markdown document [data] in a [RichViewport], its blocks one under
/// another with a blank row between them, in the styles of [theme], by
/// default [MarkdownTheme.from] the [Theme].
///
/// The document is flattened into one item for each paragraph, heading, line
/// of a block of code, row of a table, rule and blank row, each built only
/// while it is in view and drawn straight from a pool of painters: a
/// document of any length costs the rows on screen, not its blocks. The
/// view scrolls itself ([RichScrollMode.viewport], with the keys, the wheel,
/// the scrollbars and the search of a [RichViewport]): it takes the room it
/// is given, which must be bounded. In a scrollable of its own, or where the
/// terminal's history scrolls (a chat's `Static`), `mode:
/// RichScrollMode.inline` makes it as tall as its document.
///
/// A paragraph or a heading wraps by words: CJK text between its
/// characters, wide characters as wide as the terminal draws them. Emphasis,
/// strong and struck text, code spans, links and images take their styles
/// over the text's; a link, and an image, which shows its description (its
/// source when it has none), is a hyperlink (OSC 8) to its destination. A
/// reference is a link once a definition of its label has arrived, before it
/// or after, and its text, such as `[label]`, until then. A line ending
/// within a paragraph is a space. While the mouse is over a link or an
/// image, the pointer has the shape of a hand ([PointerShape.pointer]),
/// where the terminal shows the pointer's shape (see [MouseRegion.cursor]);
/// then, and only while the view has a link, the terminal reports the
/// mouse's motion. A paragraph of one image, where [imageBuilder] is given,
/// is the widget it builds.
///
/// A list item has its marker before its first row, its other rows under
/// its own first column: a bullet by the depth of the list, `•`, `◦`, `•`
/// and round again ([Glyphs.bullet] and [Glyphs.taskPending]); a number and
/// its delimiter, aligned at their right; a box, `[ ]` or `[x]` (the
/// theme's checkbox marks), in place of a bullet or after a number for a
/// task item. A loose list has a blank row between its items and their
/// blocks, a tight one none. A block quote has a bar down its left side,
/// its blocks in the quote style. The markers and bars are the chrome of
/// the rows inside them, not text. A block of code is a row for each of its
/// lines, in the language the first word of its info string names
/// ([languageNamed]: plain text where none does), on the code block fill, a
/// cell in from either side, its lines broken as [codeWrap] says, a tab
/// moving to the next multiple of [tabWidth] columns; all its lines share
/// one highlighter, which lexes the lines in view. A table is a row for
/// each of its rows, its columns as wide as their text within the width and
/// aligned as the delimiter row says, with lines between them and under the
/// header, the columns' widths measured once for the table. A thematic
/// break is a line across.
///
/// Below a [SelectionArea], which the app puts around the view, only the
/// text of the blocks is selected and copied: a paragraph as one line however
/// it wraps, the cells of a table row with a tab between them.
///
/// When [data] is the [data] before with text added at its end, as when
/// an answer streams in, only what that text may change is parsed again
/// ([MarkdownStream.add]), and the rows of the blocks it leaves as they were
/// are the same rows. To see that it is, the view compares the [data] before
/// with the start of the new, the whole of it, unless [appended] says what
/// was added: then only that. Other new [data] is parsed whole.
/// [MarkdownView.blocks] shows blocks parsed already.
///
/// The links can be the app's own, as a chat's or a help viewer's are: with
/// an [onLinkTap], a click on a link or an image (the left button pressed
/// and released on the same cell of it) tells it the destination and the
/// title, where the terminal would otherwise be left to open the
/// hyperlink; the innermost, of an image in a link. The hyperlink is still
/// written, unless [hyperlinks] is false, and only for the schemes of
/// [hyperlinkSchemes] (the web's and mail's by default), as a document
/// that came from outside (a model's answer) may link to `javascript:`
/// or `file:` a click would open. [onLinkTap] is told of every link,
/// whatever its scheme, as the document wrote it. Links take no focus, nor
/// keys: an app that wants them from the keyboard lists them itself. The
/// headings, with the slugs GitHub gives them ([markdownHeadings]), are
/// those of its [controller], which scrolls to one
/// ([MarkdownController.scrollToHeading]): a link to `#slug` the app
/// follows so.
///
/// A README that scrolls, its text selected and copied with the mouse:
///
/// ```dart
/// SelectionArea(child: MarkdownView(readme))
/// ```
///
/// An answer streamed in, each piece given as [appended], so that a piece
/// costs its own length and the blocks it leaves as they were keep their
/// rows, following the end of the answer while it is at the end:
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
///     MarkdownView(answer, appended: lastPiece, controller: follow);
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
    this.mode = RichScrollMode.viewport,
    this.imageBuilder,
    this.hooks,
    this.optimisticFootnotes = false,
    this.pool,
    this.autofocus = false,
    this.clipboardPolicy = ClipboardPolicy.standard,
    this.focusNode,
    this.syntax,
  }) : blocks = null,
       stream = null,
       definitions = const {},
       assert(tabWidth > 0, 'tabWidth < 1');

  /// The document of [stream], which the app adds the text of an answer to
  /// as it comes ([MarkdownStream.add]) and which tells the view, without
  /// the app keeping the text or building the view again for each piece:
  /// the view makes rows of the blocks the stream says changed, and those
  /// of the blocks it has settled are not looked at again.
  ///
  /// Rows, links, headings and the rest are as those of a view of the text,
  /// which the stream parses as it would whole.
  const MarkdownView.stream(
    MarkdownStream this.stream, {
    super.key,
    this.theme,
    this.codeWrap = TextWrap.grapheme,
    this.tabWidth = 4,
    this.onLinkTap,
    this.hyperlinks = true,
    this.hyperlinkSchemes = webSchemes,
    this.controller,
    this.mode = RichScrollMode.viewport,
    this.imageBuilder,
    this.hooks,
    this.optimisticFootnotes = false,
    this.pool,
    this.autofocus = false,
    this.clipboardPolicy = ClipboardPolicy.standard,
    this.focusNode,
  }) : data = null,
       blocks = null,
       appended = null,
       syntax = null,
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
    this.mode = RichScrollMode.viewport,
    this.imageBuilder,
    this.hooks,
    this.optimisticFootnotes = false,
    this.pool,
    this.autofocus = false,
    this.clipboardPolicy = ClipboardPolicy.standard,
    this.focusNode,
  }) : data = null,
       stream = null,
       appended = null,
       syntax = null,
       assert(tabWidth > 0, 'tabWidth < 1');

  /// What [data] is parsed with: CommonMark with GFM where null, GitHub's
  /// alerts and an app's extensions where it has them
  /// ([MarkdownSyntax.github]). A stream or blocks given are parsed already.
  final MarkdownSyntax? syntax;

  /// The document; null where [blocks] or a [stream] are given.
  final String? data;

  /// The stream the document is of; null where [data] or [blocks] are.
  final MarkdownStream? stream;

  /// The blocks given in place of a document; null where [data] or a
  /// [stream] is.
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

  /// What has the view's headings and scrolls to one, and reads and moves
  /// the viewport it shows (its scroll, its search, its selection); one
  /// view at a time has it.
  final MarkdownController? controller;

  /// How the view takes room: a window of its own room that scrolls
  /// ([RichScrollMode.viewport]), or as tall as its document, for a
  /// scrollable around it ([RichScrollMode.inline]).
  final RichScrollMode mode;

  /// The pool of painters the rows are drawn with, kept by the caller (to
  /// share it, or to read its [PainterPool.peak]); null makes one.
  final PainterPool? pool;

  /// Whether the view takes the focus, to be scrolled by the keys, when it
  /// is built.
  final bool autofocus;

  /// What a copy by Ctrl+C may be on the wire (OSC 52); a selection over
  /// the default's bound is refused, so a view of a large text says how
  /// much it lets through.
  final ClipboardPolicy clipboardPolicy;

  /// The focus of the view; one of its own when null.
  final FocusNode? focusNode;

  /// What shows a paragraph that is one image, given its source, its
  /// description and its title: null shows the description as a link.
  final MarkdownImageBuilder? imageBuilder;

  /// How the extensions of the [syntax] and the blocks an app draws itself
  /// are shown: text from builders that keep the view's painters, selection
  /// and search, and widgets mounted whole as items of the document; null
  /// for the view's own look. Its builders are compared by identity: keep
  /// them where they stay the same functions from build to build.
  final MarkdownHooks? hooks;

  /// Whether a reference to a footnote whose number is not known yet is
  /// shown as a badge, `[^label]` in the link style, or left as the text
  /// it is. The numbers come with the footnotes after the end of the
  /// document, which a stream that has not been closed has not got: until
  /// then each reference is the badge or the text, and the document that
  /// has its footnotes shows `[1]`, `[2]` as they are in order of their
  /// first reference, and a reference to a footnote the document does not
  /// define as the text it is, a badge or not.
  final bool optimisticFootnotes;

  @override
  State<MarkdownView> createState() => _MarkdownViewState();
}

/// The widget a paragraph of one image is shown as
/// ([MarkdownView.imageBuilder]).
typedef MarkdownImageBuilder = Widget Function(
  String source,
  String alt,
  String? title,
);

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
        case MdBlockQuote(:final children) ||
            MdAlert(:final children) ||
            MdCustomBlock(:final children):
          collect(children);
        case MdList(:final items):
          for (final item in items) {
            collect(item.children);
          }
        case MdParagraph() ||
            MdCodeBlock() ||
            MdThematicBreak() ||
            MdTable() ||
            MdMathBlock() ||
            MdDefinitionList() ||
            MdFootnoteSection():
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
  Uses? uses,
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
  Uses? uses,
]) {
  final kept = _headingTexts[heading];
  if (kept != null && definedAs(kept.uses, definitions)) {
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
  referIn(heading.children, definitions, own);
  _headingTexts[heading] = (text: text, base: base, uses: own);
  uses?.addAll(own);
  return (text: text, base: base);
}

/// The texts and slugs of the headings made, by the node, with the labels
/// they refer to, each with the definition it was made by.
final _headingTexts = Expando<({String text, String base, Uses uses})>();

/// Whether each label of [uses] is defined in [definitions] as it says.
bool definedAs(Uses? uses, Map<String, MdDefinition> definitions) {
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
void referIn(
  List<MdInline> inlines,
  Map<String, MdDefinition> definitions,
  Uses uses,
) {
  for (final inline in inlines) {
    switch (inline) {
      case MdReference(:final label, :final children):
        final key = normalizeLabel(label);
        uses[key] = definitions[key];
        referIn(children, definitions, uses);
      case MdEmphasis(:final children) ||
          MdStrong(:final children) ||
          MdStrikethrough(:final children) ||
          MdLink(:final children) ||
          MdImage(:final children) ||
          MdCustomInline(:final children):
        referIn(children, definitions, uses);
      case MdText() ||
          MdCode() ||
          MdSoftBreak() ||
          MdHardBreak() ||
          MdFootnoteRef() ||
          MdMathInline():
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
        case MdFootnoteRef(:final label):
          out.write('[^$label]');
        case MdMathInline(:final latex):
          out.write(latex);
        case MdImage(:final source, :final alt):
          out.write(alt.isEmpty ? source : alt);
        case MdEmphasis(:final children) ||
            MdStrong(:final children) ||
            MdStrikethrough(:final children) ||
            MdLink(:final children) ||
            MdReference(:final children) ||
            MdCustomInline(:final children):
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
/// streams in; [scrollToHeading]. It is the [RichDocumentController] of the
/// viewport the view shows, too: its scroll, its search and its
/// selection. One view at a time has it: given to one built in place of
/// its view, it goes over to that one.
///
/// A help page whose `#install` links scroll to their heading, the other
/// links left to the app:
///
/// ```dart
/// final controller = MarkdownController();
/// MarkdownView(
///   help,
///   controller: controller,
///   onLinkTap: (destination, _) => destination.startsWith('#')
///       ? controller.scrollToHeading(destination)
///       : open(destination),
/// );
/// ```
final class MarkdownController extends RichDocumentController {
  /// A controller with no headings until a [MarkdownView] has it; with
  /// [stickToEnd] it follows the end of the document as it grows.
  MarkdownController({
    super.stickToEnd,
    super.selectionArea,
    super.regexTimeout,
    super.regexInWorker,
  });

  final _hosts = ControllerHost<_MarkdownViewState>();

  _MarkdownViewState? get _state => _hosts.host;

  /// The headings of the view's document ([markdownHeadings]); none while
  /// no view has the controller.
  List<MarkdownHeading> get headings => _state?._headings ?? const [];

  /// Scrolls the view so that the heading whose [MarkdownHeading.slug] is
  /// [slug], with or without a `#` before it, is at its top, by the index of
  /// its item: no block is walked. Whether the view has such a heading; in
  /// [RichScrollMode.inline] it has no scroll of its own to move, and the
  /// answer is false.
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

final class _MarkdownViewState extends State<MarkdownView> {
  /// What the document is parsed by: [MarkdownView.stream], or the stream
  /// of its own that [MarkdownView.data] is parsed by; null where blocks
  /// are given.
  MarkdownStream? _stream;

  /// The stream [_stream] is where the app gave it, and the view is
  /// listening to it.
  MarkdownStream? _listening;

  /// The text [_stream] holds.
  var _parsed = '';

  /// What the viewport shows.
  final _document = MarkdownDocument();

  /// What the document was last made with, the pieces of it that the rows
  /// are made by.
  late MarkdownTheme _theme;

  /// [MarkdownView.hyperlinkSchemes] as a value, made again only when the
  /// set given is another object.
  Set<String>? _schemesOf;
  SchemeSet _schemes = SchemeSet.web;

  /// The theme made from [_madeFrom] ([MarkdownTheme.from]), kept while the
  /// app's theme is the same object, so that a build makes none.
  late MarkdownTheme _fromTheme;
  ThemeData? _madeFrom;
  var _definitions = const <String, MdDefinition>{};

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
  Uses _headingUses = const {};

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
    _listening?.removeListener(_streamChanged);
    if (_listening == null) {
      _stream?.dispose();
    }
    widget.controller?._detach(this);
    _document.dispose();
    super.dispose();
  }

  /// Builds again, as the stream the view shows changed.
  void _streamChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  /// Makes [_stream] the stream given, or hold [MarkdownView.data]: adds
  /// what it has at its end to the text held, parses other text whole.
  void _parse() {
    final given = widget.stream;
    if (!identical(given, _listening)) {
      _listening?.removeListener(_streamChanged);
      if (_listening != null) {
        // the stream that was given is not the one data goes into
        _stream = null;
      } else if (given != null) {
        _stream?.dispose();
        _stream = null;
      }
      _listening = given;
      given?.addListener(_streamChanged);
      _parsed = '';
    }
    final data = widget.data;
    if (given != null) {
      _stream = given;
    } else if (data == null) {
      _stream?.dispose();
      _stream = null;
    } else {
      final stream = _stream;
      if (stream == null ||
          !identical(data, _parsed) ||
          !identical(widget.syntax, stream.syntax)) {
        // a document with footnotes is whole, and made again where it
        // changes: its footnotes come after its end (a stream that is
        // closed adds them)
        final whole = widget.syntax?.footnotes ?? false;
        final added =
            whole || stream == null || !identical(widget.syntax, stream.syntax)
            ? null
            : appendedTo(_parsed, data, widget.appended);
        if (stream == null || added == null) {
          stream?.dispose();
          final made = MarkdownStream(data, SettlePolicy.block, widget.syntax);
          if (whole) {
            made.close();
          }
          _stream = made;
        } else {
          stream.add(added);
        }
        _parsed = data;
      }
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
    if (context.findRenderObject() == null) {
      // the terminal's own segmenter is known once the view is mounted: the
      // widths of the markers and the cells are made again if it differs
      final measured = (segmenter.mode, segmenter.ambiguousWidth);
      AppBinding.maybeOf(context)?.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        final now = segmenterOf(context);
        if ((now.mode, now.ambiguousWidth) != measured) {
          setState(() {});
        }
      });
    }
    if (!identical(widget.hyperlinkSchemes, _schemesOf)) {
      _schemesOf = widget.hyperlinkSchemes;
      _schemes = SchemeSet.of(widget.hyperlinkSchemes);
    }
    // the code's colors: the scope's, else the theme given, else the app's
    final scope = context
        .dependOnInheritedWidgetOfExactType<SyntaxThemeScope>()
        ?.theme;
    final marks = ThemeMarks.of(context);
    final options = MarkdownRenderOptions(
      theme: _theme,
      syntaxTheme:
          scope ??
          (widget.theme != null && _theme.syntax == const SyntaxTheme()
              ? SyntaxTheme.from(app)
              : null),
      glyphs: app.glyphs,
      marks: marks,
      codeWrap: widget.codeWrap,
      tabWidth: widget.tabWidth,
      hyperlinks: widget.hyperlinks,
      schemes: _schemes,
      imageBuilder: widget.imageBuilder,
      hooks: widget.hooks,
      optimisticFootnotes: widget.optimisticFootnotes,
    );
    final stream = _stream;
    final madeWith = (
      options,
      // what the widths of a table's cells are measured by
      segmenter.mode,
      segmenter.ambiguousWidth,
    );
    final List<MdBlock> blocks;
    if (stream != null) {
      _document.updateFrom(
        stream,
        options: options,
        segmenter: segmenter,
        marks: marks,
        madeWith: madeWith,
      );
      _definitions = stream.definitions;
      blocks = stream.blocks;
    } else {
      _definitions = widget.definitions;
      blocks = widget.blocks!;
      _document.update(
        blocks,
        definitions: _definitions,
        options: options,
        segmenter: segmenter,
        marks: marks,
        madeWith: madeWith,
      );
    }
    if (widget.controller case final controller?) {
      _findHeadings(blocks, controller);
    }
    return _LinkPointer(
      document: _document,
      linked: _document.linked,
      shaped: widget.hyperlinks || widget.onLinkTap != null,
      onLinkTap: widget.onLinkTap,
      child: RichViewport(
        document: _document,
        controller: widget.controller,
        mode: widget.mode,
        pool: widget.pool,
        // the app's background is under the rows, as under any widget
        background: app.background.pen,
        autofocus: widget.autofocus,
        focusNode: widget.focusNode,
        clipboardPolicy: widget.clipboardPolicy,
        semanticsRole: (item) =>
            _document.isHeading(item.key) ? SemanticsRole.heading : null,
      ),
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
        definedAs(_headingUses, _definitions)) {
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
        definedAs(_headingUses, _definitions)) {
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
    final controller = widget.controller;
    final k = _headings.indexWhere((heading) => heading.slug == slug);
    if (k < 0 || !mounted || controller == null) {
      return false;
    }
    final index = _document.indexOfHeading(_headingNodes[k]);
    if (index == null || widget.mode == RichScrollMode.inline) {
      return false;
    }
    controller.jumpToItem(index);
    return true;
  }
}

/// [child] in a [MouseRegion] whose pointer has the shape of a hand while
/// the mouse is over a link: a run of a paragraph or a cell of a table
/// whose pane has a link there. Only where the view has a link ([linked])
/// and a link does something ([shaped]), by the theme's rule, as a `Text`'s
/// link ([ThemeData.pointerMode]). A click on a link, pressed and released
/// on the same cell, it tells [onLinkTap].
final class _LinkPointer extends StatefulWidget {
  const _LinkPointer({
    required this.document,
    required this.linked,
    required this.shaped,
    required this.onLinkTap,
    required this.child,
  });

  final MarkdownDocument document;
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
  DocLink? _linkUnder(int x, int y) {
    final region = context.findRenderObject();
    if (region == null) {
      return null;
    }
    var dx = 0;
    var dy = 0;
    RenderRichViewport? view;
    void find(RenderObject object, int ox, int oy) {
      if (view != null) {
        return;
      }
      if (object is RenderRichViewport) {
        view = object;
        dx = ox;
        dy = oy;
        return;
      }
      object.visitChildren((child) {
        find(child, ox + child.parentData.dx, oy + child.parentData.dy);
      });
    }

    find(region, 0, 0);
    final found = view;
    final vx = x - dx;
    final vy = y - dy;
    if (found == null ||
        vx < 0 ||
        vy < 0 ||
        vx >= found.width ||
        vy >= found.height) {
      return null;
    }
    final hit = found.hitTestSelection(vx, vy);
    if (hit == null) {
      return null;
    }
    final at = hit.start as DocPosition;
    final end = hit.end as DocPosition;
    if (end.offset <= at.offset || end.paneId != at.paneId) {
      // no character is at the cell
      return null;
    }
    return widget.document.linkAt(
      at.indexHint,
      at.paneId,
      at.offset,
      vx,
      found.width,
    );
  }
}
