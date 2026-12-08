/// A diff as a widget: [DiffView], in a [DiffLayout], and its
/// [DiffController].
///
/// @docImport 'package:twk/twk.dart';
/// @docImport 'words.dart';
library;

import 'package:twk/twk.dart';

import '../highlight/highlight.dart';
import '../viewport/viewport.dart';
import 'diff_document.dart';
import 'diff_index.dart';
import 'diff_theme.dart';
import 'model.dart';

// Examples can assume:
// import 'package:twk/twk.dart';
// late String output;
// late DiffController diffs;

/// How a [DiffView] puts the two sides of a diff.
enum DiffLayout {
  /// One column: a row for each line in the order of the diff, with both
  /// its numbers.
  unified,

  /// Two columns, the old side on the left and the new on the right: a
  /// line of context on both, each line removed beside the line added
  /// that pairs with it, if any, and the other side blank where none does.
  sideBySide,
}

/// [diff] in rows of a [RichViewport] that scrolls, laid out as [layout]
/// says.
///
/// A gutter before each line shows its number and a sign: `-` for a line
/// removed, `+` for one added. Its code is highlighted in [language], by
/// default the one the extension of the file's path names
/// ([languageNamed]), in the styles of the [SyntaxTheme] at its place;
/// each side is lexed as one source, from its first line down as far as
/// the rows shown need: the whole file where the diff was found from it
/// ([FileDiff.oldLines]), its lines in the hunks otherwise. In a run of
/// lines removed and added, the first removed and the first added are a
/// pair, the second and the second, and so on; the words a pair changed
/// ([changedWords]) are marked over the syntax colors. A file with a path
/// starts with a row that names it (`old → new` where it was renamed),
/// and the unchanged lines a diff leaves out before a hunk, between hunks
/// and, where it knows the whole file, after the last, are a row that
/// counts them, with the section the hunk after it names. A tab moves to
/// the next multiple of [tabWidth] columns.
///
/// A line wider than its column is cut off and the view scrolls along it
/// (the keys, the wheel and the scrollbars of a [RichViewport]; side by
/// side the two sides together, the gutters kept in place), or, with a
/// [wrap], broken into rows. Only the rows in view and a few past them are
/// built and drawn, straight from a pool of painters, with no widget for a
/// row: a diff of any length costs the index of its rows ([DiffDocument],
/// of integers in typed lists, found by number, so that a change of
/// [layout] costs none), and the lexing of each side down to the rows
/// shown; the rows are laid again when [diff] or [language] changes. The
/// view takes all the room it is given, which must be bounded, in the
/// styles of [theme], by default [DiffTheme.from] the [Theme]; in a
/// scrollable of its own, or where the terminal's history scrolls,
/// `mode: RichScrollMode.inline` makes it as tall as its
/// rows. The [controller] reads and moves it.
///
/// The output of `git diff --color`, side by side, scrolled with the keys
/// once focused:
///
/// ```dart
/// DiffView(
///   Diff.parse(stripAnsi(output)),
///   layout: DiffLayout.sideBySide,
///   autofocus: true,
/// )
/// ```
///
/// Below a [SelectionArea] its lines are selected with the mouse and
/// copied as the lines read: the code of each line as it is in the file (a
/// tab a tab) with its numbers and sign left out; the file's name and a
/// count of lines left out as shown. Side by side, the old and the new side
/// are two panes: a drag that starts in one stays in it, and copies the
/// lines of that side only, the rows with no line on that side left out.
///
/// ```dart
/// SelectionArea(child: DiffView(Diff.parse(stripAnsi(output))))
/// ```
///
/// [DiffView.document] shows a [DiffDocument] read from a large patch or
/// found between two large files, which keeps no object for a line.
///
/// The keys `]` and `[` move to the next and the previous hunk, `}` and `{`
/// to the next and the previous file, as [DiffController.nextHunk] and its
/// kin do.
///
/// See also:
///
///  * [Diff.between], the diff of two texts the app holds.
///  * [CodeView], code without a diff, in the same syntax colors.
final class DiffView extends StatefulWidget {
  /// Shows [diff] in [layout], unified by default, its code in [language]
  /// or that of each file's path, its tabs [tabWidth] columns apart, 4 by
  /// default, in [theme] or that of the [Theme]; its long lines cut off
  /// unless [wrap] breaks them.
  const DiffView(
    this.diff, {
    super.key,
    this.layout = DiffLayout.unified,
    this.language,
    this.tabWidth = 4,
    this.wrap = TextWrap.none,
    this.theme,
    this.controller,
    this.mode = RichScrollMode.viewport,
    this.pool,
    this.focusNode,
    this.autofocus = false,
    this.clipboardPolicy = ClipboardPolicy.standard,
  }) : assert(tabWidth > 0, 'tabWidth < 1'),
       document = null;

  /// Shows [document], a diff read by index ([DiffDocument.parse],
  /// [DiffDocument.between]) that holds no line of its own, otherwise as
  /// [DiffView.new] does. A diff of a large patch or of two large files
  /// costs its index and the rows in view.
  const DiffView.document(
    DiffDocument this.document, {
    super.key,
    this.layout = DiffLayout.unified,
    this.language,
    this.tabWidth = 4,
    this.wrap = TextWrap.none,
    this.theme,
    this.controller,
    this.mode = RichScrollMode.viewport,
    this.pool,
    this.focusNode,
    this.autofocus = false,
    this.clipboardPolicy = ClipboardPolicy.standard,
  }) : assert(tabWidth > 0, 'tabWidth < 1'),
       diff = null;

  /// The files, hunks and lines shown; another diff makes the rows again.
  /// Null for a view of a [document].
  final Diff? diff;

  /// The diff shown as an index; null for a view of a [diff].
  final DiffDocument? document;

  /// Whether the two sides are in one column or side by side. A layout the
  /// [controller] was given ([DiffController.layout]) is the view's until
  /// this one changes.
  final DiffLayout layout;

  /// The language of the code of every file; null for that of each file's
  /// path.
  final Language? language;

  /// Columns between tab stops.
  final int tabWidth;

  /// How a line wider than its column breaks: [TextWrap.none] cuts it off
  /// and scrolls the view along it.
  final TextWrap wrap;

  /// The styles; null for [DiffTheme.from] the [Theme].
  final DiffTheme? theme;

  /// What reads and moves the view: its scroll, its search, its selection,
  /// its layout and its hunks and files. One view at a time has it.
  final DiffController? controller;

  /// How the view takes room: a window of its own room that scrolls
  /// ([RichScrollMode.viewport]), or as tall as its rows, for a scrollable
  /// around it ([RichScrollMode.inline]).
  final RichScrollMode mode;

  /// The pool of painters the rows are drawn with, kept by the caller (to
  /// share it, or to read its [PainterPool.peak]); null makes one.
  final PainterPool? pool;

  /// The focus of the view; one of its own when null.
  final FocusNode? focusNode;

  /// Whether the view takes the focus, to be scrolled by the keys, when it
  /// is built.
  final bool autofocus;

  /// What a copy by Ctrl+C may be on the wire (OSC 52); a selection over
  /// the default's bound is refused, so a view of a large diff says how
  /// much it lets through. Read when the view is built.
  final ClipboardPolicy clipboardPolicy;

  @override
  State<DiffView> createState() => _DiffViewState();
}

/// What reads and moves a [DiffView]: the [RichDocumentController] of the
/// viewport it shows (its scroll, its search, its selection), its [layout],
/// and the way from hunk to hunk and file to file.
///
/// One view at a time has it: given to one built in place of its view, it
/// goes over to that one.
///
/// A diff reviewed hunk by hunk, side by side or not as the user likes:
///
/// ```dart
/// final diffs = DiffController();
/// // in a handler of a key
/// diffs.layout = diffs.layout == DiffLayout.unified
///     ? DiffLayout.sideBySide
///     : DiffLayout.unified;
/// diffs.nextHunk();
/// ```
final class DiffController extends RichDocumentController {
  /// A controller of a view that, with [layout], shows its diff so until
  /// the view's own layout changes.
  DiffController({
    DiffLayout? layout,
    super.stickToEnd,
    super.selectionArea,
    super.regexTimeout,
    super.regexInWorker,
  }) : _given = layout;

  final _hosts = ControllerHost<_DiffViewState>();

  // a layout set while no view had the controller
  DiffLayout? _given;

  _DiffViewState? get _state => _hosts.host;

  /// How the view puts the two sides. Setting it changes the view in
  /// its next build and keeps the row at its top (or the row that has its
  /// line) at the top; a layout set before a view has the controller is the
  /// one the view starts with.
  DiffLayout get layout => _state?._layout ?? _given ?? DiffLayout.unified;
  set layout(DiffLayout value) {
    _given = value;
    _state?._setLayout(value);
  }

  /// Whether the unchanged lines a diff leaves out are known: it was found
  /// between two texts ([Diff.between]), not parsed from a patch
  /// ([Diff.parse]), which holds the lines of its hunks alone.
  bool get canExpandGap => _state?._document.canExpandGap ?? false;

  /// Shows the unchanged lines the row [item] stands for, when it is a row
  /// of lines left out and the diff has them ([canExpandGap]): they become
  /// lines of context, and the row at the top of the view stays at the top.
  /// False for any other row. The diff shown ([DiffView.diff]) is changed
  /// with it: another view of it shows them as well.
  bool expandGap(int item) => _state?._expandGap(item) ?? false;

  /// How many hunks the diff shown has.
  int get hunkCount => _state?._document.hunkCount ?? 0;

  /// How many files the diff shown has rows for.
  int get fileCount => _state?._document.fileCount ?? 0;

  /// Scrolls to the hunk after the one at the top of the view (the row of
  /// the lines left out before it, or its first line, at the top); false
  /// when there is none, or the view does not scroll.
  bool nextHunk() => _state?._step(forward: true, files: false) ?? false;

  /// Scrolls to the start of the hunk the view's top is in, or, at the
  /// start of one, of the one before; false when there is none.
  bool previousHunk() => _state?._step(forward: false, files: false) ?? false;

  /// Scrolls to the file after the one at the top of the view, its name at
  /// the top; false when there is none.
  bool nextFile() => _state?._step(forward: true, files: true) ?? false;

  /// Scrolls to the start of the file the view's top is in, or, at the
  /// start of one, of the one before; false when there is none.
  bool previousFile() => _state?._step(forward: false, files: true) ?? false;

  /// [state] serves the controller, in place of the view that did.
  void _attach(_DiffViewState state) => _hosts.attach(state);

  /// Tells the listeners the layout changed.
  void _changed() => notifyListeners();

  /// [state] lets go of the controller.
  void _detach(_DiffViewState state) => _hosts.detach(state);

  @override
  void dispose() {
    _hosts.dispose();
    super.dispose();
  }
}

final class _DiffViewState extends State<DiffView> {
  /// What the viewport shows.
  final _document = DiffRowDocument();

  /// The diff shown, as an index.
  DiffDocument get _source => widget.document ?? widget.diff!.document;

  DiffController? _ownController;
  DiffController get _controller =>
      widget.controller ?? (_ownController ??= DiffController());

  late DiffLayout _layout;

  // the row the viewport was at the top of when the layout changed, to be
  // at the top again once it has the rows of the new one
  Object? _anchor;

  // the row the last step went to: where a step goes on from while the
  // view could not put it at its top (the end of the diff)
  int? _stepped;

  /// The theme made from [_madeFrom], kept while the app's theme is the same
  /// object, so that a build makes none.
  late DiffTheme _fromTheme;
  ThemeData? _madeFrom;
  ColorMode? _madeColors;

  @override
  void initState() {
    super.initState();
    final controller = _controller;
    _layout = controller._given ?? widget.layout;
    controller
      .._given = null
      .._attach(this);
  }

  @override
  void didUpdateWidget(DiffView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.controller, oldWidget.controller)) {
      (oldWidget.controller ?? _ownController)?._detach(this);
      _controller._attach(this);
    }
    if (widget.layout != oldWidget.layout) {
      _setLayout(widget.layout, rebuild: false);
    }
  }

  @override
  void dispose() {
    _controller._detach(this);
    _ownController?.dispose();
    _document.dispose();
    super.dispose();
  }

  void _setLayout(DiffLayout layout, {bool rebuild = true}) {
    if (layout == _layout) {
      return;
    }
    // the top row, by what it shows rather than where it is
    final top = _controller.visibleItems?.firstItem;
    if (top != null && top < _document.itemCount) {
      _anchor = _document.anchorOf(top);
    }
    _layout = layout;
    _stepped = null;
    if (rebuild && mounted) {
      setState(() {});
      _controller._changed();
    }
  }

  bool _expandGap(int item) {
    final top = _controller.visibleItems?.firstItem;
    final anchor = top != null && top < _document.itemCount && top != item
        ? _document.anchorOf(top)
        : null;
    if (!_document.expandGapAt(item)) {
      return false;
    }
    _anchor = anchor;
    if (mounted) {
      setState(() {});
      _controller._changed();
    }
    return true;
  }

  /// A step to the next or previous hunk or file; see
  /// [DiffController.nextHunk].
  bool _step({required bool forward, required bool files}) {
    final c = _controller;
    final visible = c.visibleItems;
    if (visible == null || widget.mode != RichScrollMode.viewport) {
      return false;
    }
    var at = visible.firstItem;
    // a step the view could not make to its top, at the end of the diff,
    // is where the next goes on from, while it is still in view
    final last = _stepped;
    if (last != null && last > at && last <= visible.lastItem) {
      at = last;
    }
    final target = _document.stepFrom(at, forward: forward, files: files);
    if (target == null) {
      return false;
    }
    _stepped = target;
    c.jumpToItem(target);
    return true;
  }

  DiffTheme _themeOf(BuildContext context) {
    final given = widget.theme;
    if (given != null) {
      return given;
    }
    final app = Theme.of(context);
    final colors = AppBinding.maybeOf(context)?.twkApp.terminal.info.colorMode;
    if (!identical(app, _madeFrom) || colors != _madeColors) {
      _madeFrom = app;
      _madeColors = colors;
      var theme = DiffTheme.from(app);
      if (colors == ColorMode.ansi16 || colors == ColorMode.none) {
        // Alpha-blended RGB backgrounds collapse on 16-color / no-color
        // terminals; use crisp attributes for changed words instead.
        theme = DiffTheme(
          addedWords: const Style(attrs: Attr.bold | Attr.underline),
          removedWords: const Style(attrs: Attr.bold | Attr.underline),
          addedSign: theme.addedSign,
          removedSign: theme.removedSign,
          lineNumbers: theme.lineNumbers,
          collapsed: theme.collapsed,
          file: theme.file,
          divider: theme.divider,
        );
      }
      _fromTheme = theme;
    }
    return _fromTheme;
  }

  @override
  Widget build(BuildContext context) {
    final app = Theme.of(context);
    final theme = _themeOf(context);
    final syntax = SyntaxTheme.of(context);
    final marks = ThemeMarks.of(context);
    final segmenter = segmenterOf(context);
    if (context.findRenderObject() == null) {
      // the terminal's own segmenter is known once the view is mounted: the
      // widths of the separator are made again if it differs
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
    _document.update(
      _source,
      layout: _layout,
      language: widget.language,
      paint: DiffPaint(
        theme: theme,
        syntax: syntax,
        tabWidth: widget.tabWidth,
        wrap: widget.wrap,
        glyphs: app.glyphs,
        marks: marks,
        segmenter: segmenter,
      ),
      madeWith: (
        theme,
        syntax,
        app.glyphs,
        marks,
        widget.tabWidth,
        widget.wrap,
        segmenter.mode,
        segmenter.ambiguousWidth,
      ),
    );
    final anchor = _anchor;
    if (anchor != null) {
      _anchor = null;
      if (_document.indexOfAnchor(anchor) case final row?) {
        _controller.jumpToItem(row);
      }
    }
    final controller = _controller;
    return KeyBindings(
      {
        ']': controller.nextHunk,
        '[': controller.previousHunk,
        '}': controller.nextFile,
        '{': controller.previousFile,
      },
      hints: {
        ']': 'next hunk',
        '[': 'previous hunk',
        if (_document.fileCount > 1) ...{
          '}': 'next file',
          '{': 'previous file',
        },
      },
      child: RichViewport(
        document: _document,
        controller: controller,
        mode: widget.mode,
        pool: widget.pool,
        // the app's background is under the rows, as under any widget
        background: app.background.pen,
        autofocus: widget.autofocus,
        focusNode: widget.focusNode,
        clipboardPolicy: widget.clipboardPolicy,
        semanticsRole: (item) {
          final key = item.key;
          return key is (String, int) && key.$1 == 'file'
              ? SemanticsRole.heading
              : null;
        },
      ),
    );
  }
}
