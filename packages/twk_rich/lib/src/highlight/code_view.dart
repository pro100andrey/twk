/// Highlighted source as a widget: [CodeView], and the [CodeController]
/// that scrolls it, highlights its lines and finds text in them.
///
/// @docImport 'package:twk/twk.dart';
/// @docImport 'languages.dart';
library;

import 'dart:math' as math;

import 'package:twk/twk.dart';

import '../source/source.dart';
import '../viewport/viewport.dart';
import 'code_document.dart';
import 'highlighter.dart';
import 'lexer.dart';
import 'syntax_theme.dart';

// Examples can assume:
// import 'package:twk/twk.dart';
// late BuildContext context;
// late String source;
// late CodeController code;

/// [code] in [language], each token in the style the [SyntaxTheme] at its
/// place ([SyntaxTheme.of]) gives its kind: its lines one under another in
/// a [RichViewport] that scrolls, and with [lineNumbers] each line's number
/// in a gutter before it.
///
/// A line break at the end of [code] ends its last line rather than
/// starting another. A tab moves to the next multiple of [tabWidth]
/// columns. Lines are broken as [wrap] says: by default not at all, so
/// that a line wider than the view is cut off and the view scrolls along it
/// (Left and Right, the wheel and the scrollbars of a [RichViewport]) as
/// far as the widest line it has shown. The numbers count from
/// [firstLineNumber], right-aligned, in the [ThemeData.muted] style of the
/// [Theme], a blank between them and the code; a line wrapped onto more
/// rows has its number on the first.
///
/// [signs] puts an app's own marks in the gutter, a [CodeSign] by the
/// number of the line it is beside (as the gutter numbers it, from
/// [firstLineNumber]): a diagnostic, a breakpoint, a change since the last
/// commit. They are a column of their own, before the numbers, or before
/// the code without them, a blank after it; as wide as the widest sign as
/// the canvas draws it, one column at least, each sign at its left on the
/// first row of its line, in its own style. A line with none has blanks
/// there, and with [signs] empty the column is there all the same, so that
/// the code does not move as signs come and go; null for no column.
///
/// Only the lines in view and a few past them are built and drawn, straight
/// from a pool of painters, with no widget for a line: the tokens of a line
/// are lexed when it is first shown ([Highlighter.lineTokens]), a source of
/// any length costs its text, and one line of a megabyte is selected,
/// searched and copied as it is, its tabs tabs. The view takes all the room
/// it is given, which must be bounded; in a scrollable of its own, or where
/// the terminal's history scrolls, `mode: RichScrollMode.inline` makes it
/// as tall as its lines.
///
/// Below a [SelectionArea] its code is selected with the mouse and copied
/// as the lines read, joined by line breaks and its tabs as tabs; the signs
/// and the numbers are not text, left out of what is selected and copied.
/// The [controller] scrolls it to a line, says which lines are in view,
/// highlights lines (in [highlightStyle] by default, a tint of the
/// [ThemeData.primary] color) and, as any [RichDocumentController] does,
/// finds text in them: `/` opens the search row, and `n` and `N` go to the
/// next and the previous match while there is a query.
///
/// When [code] changes, only the lines an edit changed are lexed again
/// ([Highlighter.update]); a new [language] lexes it whole.
///
/// A Dart file with its line numbers and a mark beside the line with an
/// error, in a box of 20 rows that scrolls with the keys once focused:
///
/// ```dart
/// SizedBox(
///   height: 20,
///   child: CodeView(
///     source,
///     language: languageNamed('dart'),
///     lineNumbers: true,
///     signs: {12: CodeSign('●', style: Theme.of(context).error)},
///     autofocus: true,
///   ),
/// )
/// ```
///
/// See also:
///
///  * [CodeController], to scroll it to a line, highlight lines and
///    find text in it.
///  * [SyntaxThemeScope], to set the colors of the code.
///  * [Highlighter], the tokens of the lines without a widget.
final class CodeView extends StatefulWidget {
  /// Shows [code] in [language], plain text by default: no line numbers,
  /// counting from 1 when shown, tabs 4 columns apart, lines not wrapped,
  /// no column of signs, in a window of its own room that scrolls.
  const CodeView(
    String this.code, {
    super.key,
    this.language = Language.plain,
    this.lineNumbers = false,
    this.firstLineNumber = 1,
    this.tabWidth = 4,
    this.wrap = TextWrap.none,
    this.signs,
    this.controller,
    this.mode = RichScrollMode.viewport,
    this.pool,
    this.focusNode,
    this.autofocus = false,
    this.clipboardPolicy = ClipboardPolicy.standard,
    this.highlightStyle,
  }) : assert(tabWidth > 0, 'tabWidth < 1'),
       source = null;

  /// Shows the lines of [source] in [language], as [CodeView.new] does the
  /// lines of a string, but without holding them as strings: the view reads
  /// the lines in view from the document, so a file of a hundred thousand
  /// lines read as bytes ([SourceDocument.fromUtf8]) is shown for its
  /// bytes and an index. Another document is another text.
  const CodeView.source(
    LineSource this.source, {
    super.key,
    this.language = Language.plain,
    this.lineNumbers = false,
    this.firstLineNumber = 1,
    this.tabWidth = 4,
    this.wrap = TextWrap.none,
    this.signs,
    this.controller,
    this.mode = RichScrollMode.viewport,
    this.pool,
    this.focusNode,
    this.autofocus = false,
    this.clipboardPolicy = ClipboardPolicy.standard,
    this.highlightStyle,
  }) : assert(tabWidth > 0, 'tabWidth < 1'),
       code = null;

  /// The source shown, its lines apart at each `\n` or `\r\n`; null where
  /// it is a [source].
  final String? code;

  /// The document whose lines are shown ([CodeView.source]); null where the
  /// source is a [code].
  final LineSource? source;

  /// The language of [code]; [languageNamed] finds one by name.
  final Language language;

  /// Whether a gutter before the lines shows their numbers. A value the
  /// [controller] was given ([CodeController.lineNumbers]) is the view's
  /// until this one changes.
  final bool lineNumbers;

  /// The number of the first line.
  final int firstLineNumber;

  /// Columns between tab stops. A value the [controller] was given
  /// ([CodeController.tabWidth]) is the view's until this one changes.
  final int tabWidth;

  /// How a line wider than the view is broken onto more rows:
  /// [TextWrap.none] by default, cut off at the view's right edge. A value
  /// the [controller] was given ([CodeController.wrap]) is the view's until
  /// this one changes.
  final TextWrap wrap;

  /// The sign beside each line that has one, by its number; null for no
  /// column of signs.
  final Map<int, CodeSign>? signs;

  /// What reads and moves the view: its scroll, its search, its selection,
  /// its lines highlighted. One view at a time has it.
  final CodeController? controller;

  /// How the view takes room: a window of its own room that scrolls
  /// ([RichScrollMode.viewport]), or as tall as its lines, for a scrollable
  /// around it ([RichScrollMode.inline]).
  final RichScrollMode mode;

  /// The pool of painters the lines are drawn with, kept by the caller (to
  /// share it, or to read its [PainterPool.peak]); null makes one.
  final PainterPool? pool;

  /// The focus of the view; one of its own when null.
  final FocusNode? focusNode;

  /// Whether the view takes the focus, to be scrolled by the keys, when it
  /// is built.
  final bool autofocus;

  /// What a copy by Ctrl+C may be on the wire (OSC 52); a selection over
  /// the default's bound is refused, so a view of a large source says how
  /// much it lets through. Read when the view is built.
  final ClipboardPolicy clipboardPolicy;

  /// Merged onto a line the [controller] highlights without a style of its
  /// own, across the view; a tint of the [ThemeData.primary] color when
  /// null (reverse video where that is a color of the terminal's palette).
  final Style? highlightStyle;

  @override
  State<CodeView> createState() => _CodeViewState();
}

/// A mark in the gutter of a [CodeView] beside a line ([CodeView.signs]):
/// [glyph], a character or a few (`●`, `E`, `▎`), in [style] merged onto
/// the text's.
final class CodeSign {
  /// A sign showing [glyph] in [style], by default the style of the text.
  const CodeSign(this.glyph, {this.style = const Style()});

  /// What the sign shows.
  final String glyph;

  /// Merged onto the style of the text where the sign is drawn.
  final Style style;

  @override
  bool operator ==(Object other) =>
      other is CodeSign && other.glyph == glyph && other.style == style;

  @override
  int get hashCode => Object.hash(glyph, style);

  @override
  String toString() => 'CodeSign($glyph)';
}

/// What reads and moves a [CodeView]: the [RichDocumentController] of the
/// viewport it shows (its scroll, its search, its selection), a move to a
/// line ([scrollToLine]) with the lines in its window read back
/// ([linesInView]), lines highlighted ([highlightLines]), an error or the
/// line a debugger stopped at, and the view's [lineNumbers], [tabWidth] and
/// [wrap]. A line is named by its number, as the gutter numbers it, from
/// [CodeView.firstLineNumber].
///
/// Text is found as in any viewport: [searchQuery] and [nextMatch], the
/// matches by the item they are in, which is the line, counted from 0:
/// `matchAt(i).item + firstLineNumber` is its number.
///
/// One view at a time has it: given to one built in place of its view, it
/// goes over to that one.
///
/// The line a debugger stopped at, highlighted in the middle of the view;
/// then every `TODO` in the code found:
///
/// ```dart
/// final code = CodeController();
/// // in build: CodeView(source, controller: code, lineNumbers: true)
/// code
///   ..clearHighlights()
///   ..highlightLines([42])
///   ..scrollToLine(42, alignment: 0.5);
/// code.searchQuery = const DocSearchQuery('TODO');
/// code.nextMatch();
/// ```
final class CodeController extends RichDocumentController {
  /// A controller of a view that, with [lineNumbers], [tabWidth] and
  /// [wrap], shows its code so until the view's own settings change.
  CodeController({
    bool? lineNumbers,
    int? tabWidth,
    TextWrap? wrap,
    super.stickToEnd,
    super.selectionArea,
    super.regexTimeout,
    super.regexInWorker,
  }) : assert(tabWidth == null || tabWidth > 0, 'tabWidth < 1'),
       _numbersGiven = lineNumbers,
       _tabGiven = tabWidth,
       _wrapGiven = wrap;

  final _hosts = ControllerHost<_CodeViewState>();

  // settings made while no view had the controller
  bool? _numbersGiven;
  int? _tabGiven;
  TextWrap? _wrapGiven;

  // the move asked for before a view had the controller
  ({int line, double? alignment})? _pending;

  final _lit = <int, Style?>{};

  _CodeViewState? get _state => _hosts.host;

  /// Whether the gutter shows the line numbers. Setting it changes the view
  /// in its next build and keeps the line at its top; a value set before a
  /// view has the controller is the one the view starts with.
  bool get lineNumbers => _state?._numbers ?? _numbersGiven ?? false;
  set lineNumbers(bool value) {
    _numbersGiven = value;
    _state?._setNumbers(value);
  }

  /// The columns between tab stops, as [lineNumbers] is set.
  int get tabWidth => _state?._tab ?? _tabGiven ?? 4;
  set tabWidth(int value) {
    assert(value > 0, 'tabWidth < 1');
    _tabGiven = value;
    _state?._setTab(value);
  }

  /// How lines wider than the view break, as [lineNumbers] is set.
  TextWrap get wrap => _state?._wrap ?? _wrapGiven ?? TextWrap.none;
  set wrap(TextWrap value) {
    _wrapGiven = value;
    _state?._setWrap(value);
  }

  /// How many lines the view shows; 0 while it is given to none.
  int get lineCount => _state?._document.itemCount ?? 0;

  /// Scrolls the view to show line [line], as the gutter numbers it: with
  /// no [alignment] the least that shows it, else to put it that far down
  /// the window, 0 at the top, 0.5 in the middle and 1 at the bottom, as
  /// far as the ends allow. A line before the first or after the last is
  /// taken as that one. Asked for before a view has the controller, it is
  /// made as the view is first built; with lines wrapped onto more rows,
  /// [alignment] counts the lines above it as a row each.
  void scrollToLine(int line, {double? alignment}) {
    assert(
      alignment == null || (alignment >= 0 && alignment <= 1),
      'an alignment from 0 to 1',
    );
    final state = _state;
    if (state == null) {
      _pending = (line: line, alignment: alignment);
    } else {
      state._scrollTo(line, alignment);
    }
  }

  /// The numbers of the first and the last line with a row in the window,
  /// as the view was last laid out; null while it is given to no view or
  /// before the view is laid out.
  ({int first, int last})? get linesInView {
    final state = _state;
    final visible = visibleItems;
    if (state == null || visible == null) {
      return null;
    }
    final n = state.widget.firstLineNumber;
    return (first: n + visible.firstItem, last: n + visible.lastItem);
  }

  /// The lines highlighted, by number, each with its style; null for the
  /// view's [CodeView.highlightStyle].
  Map<int, Style?> get highlights => Map.unmodifiable(_lit);

  /// Highlights [lines], by number, in [style] merged onto them across the
  /// view, or in the view's [CodeView.highlightStyle] without one.
  void highlightLines(Iterable<int> lines, {Style? style}) {
    for (final line in lines) {
      _lit[line] = style;
    }
    _changed();
  }

  /// Highlights the lines from [first] to [last], both of them too, as
  /// [highlightLines] does.
  void highlightRange(int first, int last, {Style? style}) =>
      highlightLines([for (var n = first; n <= last; n++) n], style: style);

  /// Takes the highlight off [lines].
  void unhighlightLines(Iterable<int> lines) {
    lines.forEach(_lit.remove);
    _changed();
  }

  /// Takes the highlight off every line.
  void clearHighlights() {
    _lit.clear();
    _changed();
  }

  void _changed() {
    _state?._refresh();
    notifyListeners();
  }

  void _toldOf() => notifyListeners();

  @override
  void dispose() {
    _hosts.dispose();
    super.dispose();
  }
}

final class _CodeViewState extends State<CodeView> {
  /// What the viewport shows.
  final _document = CodeDocument();

  CodeController? _ownController;
  CodeController get _controller =>
      widget.controller ?? (_ownController ??= CodeController());

  late bool _numbers;
  late int _tab;
  late TextWrap _wrap;

  // the line at the top when a setting changed the rows, to be at the top
  // again once the view has them
  int? _anchor;

  // the checkpoints of the code made known in the background, a slice a
  // frame, so that a jump to its end finds them
  WorkHandle? _catchUp;

  // the widest line of a large source found out in the background
  WorkHandle? _measure;

  @override
  void initState() {
    super.initState();
    final controller = _controller;
    _numbers = controller._numbersGiven ?? widget.lineNumbers;
    _tab = controller._tabGiven ?? widget.tabWidth;
    _wrap = controller._wrapGiven ?? widget.wrap;
    _document.onEdited = _edited;
    controller
      .._numbersGiven = null
      .._tabGiven = null
      .._wrapGiven = null
      .._hosts.attach(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scheduleCatchUp();
  }

  // the text shown was edited in place
  void _edited() {
    if (mounted) {
      _scheduleCatchUp();
      _scheduleMeasure();
    }
  }

  void _scheduleCatchUp() {
    final source = _document.source;
    if (source == null || source.isCaughtUp || (_catchUp?.isActive ?? false)) {
      return;
    }
    _catchUp = AppBinding.maybeOf(
      context,
    )?.frameWork.schedule(HighlighterCatchUp(source), priority: -1);
  }

  void _scheduleMeasure() {
    if (_document.isMeasured || (_measure?.isActive ?? false)) {
      return;
    }
    _measure = AppBinding.maybeOf(
      context,
    )?.frameWork.schedule(CodeWidthJob(_document), priority: -2);
  }

  @override
  void didUpdateWidget(CodeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.controller, oldWidget.controller)) {
      (oldWidget.controller ?? _ownController)?._hosts.detach(this);
      _controller._hosts.attach(this);
    }
    if (widget.lineNumbers != oldWidget.lineNumbers) {
      _setNumbers(widget.lineNumbers, rebuild: false);
    }
    if (widget.tabWidth != oldWidget.tabWidth) {
      _setTab(widget.tabWidth, rebuild: false);
    }
    if (widget.wrap != oldWidget.wrap) {
      _setWrap(widget.wrap, rebuild: false);
    }
    if (widget.code != oldWidget.code ||
        !identical(widget.source, oldWidget.source) ||
        !identical(widget.language, oldWidget.language)) {
      _catchUp?.cancel();
      _measure?.cancel();
    }
  }

  @override
  void dispose() {
    _catchUp?.cancel();
    _measure?.cancel();
    _controller._hosts.detach(this);
    _ownController?.dispose();
    _document.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) {
      setState(() {});
    }
  }

  void _setNumbers(bool value, {bool rebuild = true}) {
    if (value != _numbers) {
      _numbers = value;
      _settingChanged(rebuild);
    }
  }

  void _setTab(int value, {bool rebuild = true}) {
    if (value != _tab) {
      _tab = value;
      _settingChanged(rebuild);
    }
  }

  void _setWrap(TextWrap value, {bool rebuild = true}) {
    if (value != _wrap) {
      _wrap = value;
      _settingChanged(rebuild);
    }
  }

  void _settingChanged(bool rebuild) {
    // rows may be wrapped differently: the line at the top stays there
    final top = _controller.visibleItems?.firstItem;
    if (top != null && top < _document.itemCount) {
      _anchor = top;
    }
    if (rebuild && mounted) {
      setState(() {});
      _controller._toldOf();
    }
  }

  /// The move [CodeController.scrollToLine] asks for.
  void _scrollTo(int line, double? alignment) {
    final count = _document.itemCount;
    if (count == 0) {
      return;
    }
    final c = _controller;
    final index = (line - widget.firstLineNumber).clamp(0, count - 1);
    final rows = c.verticalPosition?.viewportDimension;
    // the row that many below the top, the first and the last of the window
    // being 0 and 1 (the viewport's own is a fraction of its height)
    double aligned(double a) =>
        rows == null || rows < 2 ? a : (a * (rows - 1)).roundToDouble() / rows;
    if (alignment != null) {
      c.jumpToItem(index, alignment: aligned(alignment));
      return;
    }
    final visible = c.visibleItems;
    if (visible == null || index < visible.firstItem) {
      c.jumpToItem(index);
    } else if (index > visible.lastItem) {
      c.jumpToItem(index, alignment: aligned(1));
    }
  }

  /// The default style of a line the controller highlights without one: a
  /// tint of the primary color.
  static Style _tint(Style style) => switch (style.fg) {
    final color? when color.isRgb => Style(bg: color, bgAlpha: 0x30),
    _ => const Style(attrs: Attr.reverse),
  };

  @override
  Widget build(BuildContext context) {
    final app = Theme.of(context);
    final syntax = SyntaxTheme.of(context);
    final segmenter = segmenterOf(context);
    final controller = _controller;
    final first = widget.firstLineNumber;
    final signs = widget.signs;
    final highlight = widget.highlightStyle ?? _tint(app.primary);
    _document.update(
      code: widget.code,
      source: widget.source,
      language: widget.language,
      paint: CodePaint(
        syntax: syntax,
        numbers: _numbers ? app.muted : null,
        first: first,
        signs: signs != null,
        tabWidth: _tab,
        wrap: _wrap,
        segmenter: segmenter,
      ),
      madeWith: (
        syntax,
        _numbers ? app.muted : null,
        first,
        signs != null,
        _tab,
        _wrap,
        segmenter.mode,
        segmenter.ambiguousWidth,
      ),
      lit: {
        for (final MapEntry(:key, :value) in controller._lit.entries)
          key - first: value ?? highlight,
      },
      signs: signs ?? const {},
    );
    _scheduleCatchUp();
    _scheduleMeasure();
    if (_anchor case final top?) {
      _anchor = null;
      controller.jumpToItem(math.min(top, _document.itemCount - 1));
    }
    if (controller._pending case final request?) {
      controller._pending = null;
      _scrollTo(request.line, request.alignment);
    }
    return RichViewport(
      document: _document,
      controller: controller,
      mode: widget.mode,
      pool: widget.pool,
      // the app's background is under the lines, as under any widget
      background: app.background.pen,
      autofocus: widget.autofocus,
      focusNode: widget.focusNode,
      clipboardPolicy: widget.clipboardPolicy,
    );
  }
}
