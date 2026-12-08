import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart' show ClipboardPolicy, TextStyleOverlay;

import '../document/document.dart';
import 'document_search.dart' show SearchProblem;
import 'overlays.dart';
import 'painter_pool.dart';
import 'render_rich_viewport.dart';
import 'rich_document_controller.dart';
import 'semantics_port.dart';

// Examples can assume:
// import 'package:twk_core/twk_core.dart';

/// Shows a [RichDocument]: only the items in view are built, and the text
/// of each is painted straight from a pool of painters, with no widget for
/// a row. A `WidgetDocItem` is mounted as a child.
///
/// In [RichScrollMode.viewport] it is a window of the room it is given,
/// scrolled along both axes by a `Scrollable2D` of its own: Up, Down, Left,
/// Right, PageUp, PageDown, Home and End, the wheel, and the key hints of
/// them that a `KeyHintsBar` shows, are the scrollable's; a `Scrollbar` per
/// axis above it shows them. In [RichScrollMode.inline] it is as tall as the
/// whole document, for a scrollable around it.
///
/// The [controller] reads and moves it; one is made when none is given.
///
/// `/` opens a row to type a search in (the viewport's own: its matches are
/// drawn over the text and counted in the row, and `Enter` leaves the row
/// with the search kept), `n` and `N` move to the next and the previous
/// match, `Ctrl+R` in the row switches between a plain search (smartcase)
/// and a regular expression, and `Esc` clears the search. They go through
/// `KeyBindings`, so a `KeyHintsBar` shows them.
///
/// ```dart
/// final document = ListDocument([
///   for (var i = 0; i < 1000; i++)
///     TextDocItem(
///       key: i,
///       panes: [
///         DocPane(
///           id: 0,
///           content: SpanDocContent([('line $i', const Pen())]),
///           rawText: 'line $i',
///         ),
///       ],
///     ),
/// ]);
/// final view = RichViewport(document: document);
/// ```
final class RichViewport extends StatefulWidget {
  /// A view of [document].
  const RichViewport({
    required this.document,
    this.controller,
    this.mode = RichScrollMode.viewport,
    this.cacheExtent = 4,
    this.poolCapacity = 64,
    this.pool,
    this.background = const Pen(
      fg: Color.defaultColor,
      bg: Color.defaultColor,
    ),
    this.overlays,
    this.focusNode,
    this.autofocus = false,
    this.canRequestFocus,
    this.physics,
    this.keyHints = true,
    this.clipboardPolicy = ClipboardPolicy.standard,
    this.semanticsRole,
    super.key,
  });

  /// What it shows.
  final RichDocument document;

  /// Reads and moves it; null makes one the view keeps.
  final RichDocumentController? controller;

  /// How it takes room.
  final RichScrollMode mode;

  /// The rows past each edge of the window whose items are built and
  /// measured.
  final int cacheExtent;

  /// How many painters its pool keeps past those of the frame, which it
  /// takes whatever it is. Read when the view is first built.
  final int poolCapacity;

  /// The pool of painters to draw with, kept by the caller (to share it, or
  /// to read its [PainterPool.peak]); null makes one of [poolCapacity].
  final PainterPool? pool;

  /// What is under the rows: opaque, as a repaint boundary needs.
  final Pen background;

  /// What lays the search and the selection over the text.
  final PaneOverlaySource? overlays;

  /// See [Scrollable.focusNode].
  final FocusNode? focusNode;

  /// See [Scrollable.autofocus].
  final bool autofocus;

  /// See [Scrollable.canRequestFocus].
  final bool? canRequestFocus;

  /// See [Scrollable.physics].
  final ScrollPhysics? physics;

  /// See [Scrollable.keyHints].
  final bool keyHints;

  /// What a copy by Ctrl+C may be on the wire (OSC 52).
  final ClipboardPolicy clipboardPolicy;

  /// The role a screen reader reads an item with: `SemanticsRole.heading`
  /// for the items that are headings; null, or a null answer, reads it as
  /// a list item.
  final SemanticsRole? Function(DocItem item)? semanticsRole;

  @override
  State<RichViewport> createState() => _RichViewportState();
}

final class _RichViewportState extends State<RichViewport> {
  RichDocumentController? _own;
  FocusNode? _ownFocus;
  TextEditingController? _input;
  var _rowOpen = false;
  var _regex = false;
  late PaneOverlaySource _merged;
  PaneOverlaySource? _mergedA;
  PaneOverlaySource? _mergedB;
  late final _inputFocus = FocusNode(debugLabel: 'search row');
  late final PainterPool _pool =
      widget.pool ?? PainterPool(capacity: widget.poolCapacity);

  late final _semantics = ViewportSemanticsPort(
    roleOf: (item) => widget.semanticsRole?.call(item),
  );

  RichDocumentController get _controller =>
      widget.controller ?? (_own ??= RichDocumentController());

  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());

  @override
  void dispose() {
    _own?.dispose();
    _ownFocus?.dispose();
    _input?.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  PaneOverlaySource _overlaySource(RichDocumentController c) {
    final search = c.searchOverlays;
    final given = widget.overlays;
    if (given == null) {
      return search;
    }
    if (!identical(_mergedA, search) || !identical(_mergedB, given)) {
      _mergedA = search;
      _mergedB = given;
      _merged = _MergedOverlays(search, given);
    }
    return _merged;
  }

  // ---------------------------------------------------- the search row --

  void _openRow() {
    final c = _controller;
    _input ??= TextEditingController();
    _input!.text = c.searchQuery.pattern;
    setState(() => _rowOpen = true);
    // the field is built by the next frame: it takes the focus after it
    AppBinding.maybeOf(context)?.addPostFrameCallback((_) {
      if (mounted && _rowOpen) {
        _inputFocus.requestFocus();
      }
    });
  }

  void _closeRow({bool keep = true}) {
    if (!keep) {
      _controller.searchQuery = DocSearchQuery.empty;
    }
    setState(() => _rowOpen = false);
    _focus.requestFocus();
  }

  void _typed(String text) {
    _controller
      ..searchQuery = DocSearchQuery(
        text,
        mode: _regex ? SearchMode.regex : SearchMode.smartcase,
      )
      ..revealCurrentMatch();
  }

  void _toggleRegex() {
    setState(() => _regex = !_regex);
    _typed(_input?.text ?? '');
  }

  String _status(RichDocumentController c) {
    if (c.searchQuery.isEmpty) {
      return '';
    }
    final problem = c.searchProblem;
    if (problem != null) {
      return switch (problem) {
        SearchProblem.invalidPattern => ' invalid pattern',
        SearchProblem.unsafePattern => ' pattern not allowed here',
        SearchProblem.tooSlow => ' too slow',
      };
    }
    final n = c.matchCount;
    final more = c.isSearchScanning ? '+' : '';
    if (n == 0) {
      return c.isSearchScanning ? ' ...' : ' no match';
    }
    final at = c.currentMatchIndex;
    return ' ${at == null ? '' : '${at + 1}/'}$n$more';
  }

  Widget _row(RichDocumentController c) => ListenableBuilder(
    listenable: c,
    builder: (context, _) => Row(
      children: [
        Text(_regex ? 're/' : '/'),
        Expanded(
          child: TextField(
            controller: _input,
            focusNode: _inputFocus,
            keyHints: false,
            onChanged: _typed,
            onSubmitted: (_) => _closeRow(),
          ),
        ),
        Text(_status(c)),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    Widget viewport(ScrollPosition? v, ScrollPosition? h) => _ViewportWidget(
      document: widget.document,
      controller: controller,
      pool: _pool,
      mode: widget.mode,
      cacheExtent: widget.cacheExtent,
      background: widget.background,
      overlays: _overlaySource(controller),
      semantics: _semantics,
      vertical: v,
      horizontal: h,
    );
    if (widget.mode == RichScrollMode.inline) {
      return Semantics(nodes: _semantics, child: viewport(null, null));
    }
    final scrollable = Scrollable2D(
      verticalController: controller.verticalScroll,
      horizontalController: controller.horizontalScroll,
      focusNode: _focus,
      autofocus: widget.autofocus,
      canRequestFocus: widget.canRequestFocus,
      physics: widget.physics,
      keyHints: widget.keyHints,
      viewportBuilder: (context, v, h) => viewport(v, h),
    );
    // the keys of the selection: Ctrl+A where an area is to select in,
    // Ctrl+C while something is selected (with nothing, the key passes on);
    // and those of the search
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final searching = !controller.searchQuery.isEmpty;
        return KeyBindings(
          {
            if (controller.selectionArea != null)
              'ctrl+a': controller.selectAll,
            'ctrl+c': controller.hasSelection ? _copyCall : null,
            '/': _rowOpen ? null : _openRow,
            if (searching && !_rowOpen) ...{
              'n': controller.nextMatch,
              'N': controller.previousMatch,
            },
            if (_rowOpen) 'ctrl+r': _toggleRegex,
            'escape': _rowOpen
                ? () => _closeRow(keep: false)
                : (searching
                      ? () => controller.searchQuery = DocSearchQuery.empty
                      : null),
          },
          hints: {
            if (widget.keyHints && controller.selectionArea != null)
              'ctrl+a': 'select all',
            // listed whether there is a selection or not, the key then bound
            // to no callback and so not listed by the layer: the hints keep
            // their keys as the selection comes and goes, and the layer
            // takes the callbacks into the bindings it has, with no parse
            if (widget.keyHints) 'ctrl+c': 'copy',
            if (widget.keyHints) ...{
              if (!_rowOpen) '/': 'search',
              if (searching && !_rowOpen) ...{
                'n': 'next match',
                'N': 'previous match',
              },
              if (_rowOpen) 'ctrl+r': 'regex',
              if (_rowOpen || searching) 'escape': 'clear search',
            },
          },
          // the row takes the last row of the area, not laid over the
          // viewport's: the viewport (and so a pointer listener around it,
          // which tells where a release was in it) ends above the row, and
          // the row is a row less to look at
          child: Column(
            children: [
              Expanded(
                child: Semantics(nodes: _semantics, child: scrollable),
              ),
              if (_rowOpen) _row(controller),
            ],
          ),
        );
      },
    );
  }

  // the key's callback, made once: a build binds it each time
  late final VoidCallback _copyCall = _copyHere;

  void _copyHere() => _copy(context);

  // the selection written to the clipboard as it is found: neither its
  // text nor its base64 is ever whole
  void _copy(BuildContext context) {
    copyStreamToClipboard(
      context,
      _controller.writeSelection,
      policy: widget.clipboardPolicy,
    );
  }
}

final class _ViewportWidget extends RenderObjectWidget {
  const _ViewportWidget({
    required this.document,
    required this.controller,
    required this.pool,
    required this.mode,
    required this.cacheExtent,
    required this.background,
    required this.overlays,
    required this.semantics,
    required this.vertical,
    required this.horizontal,
  });

  final RichDocument document;
  final RichDocumentController controller;
  final PainterPool pool;
  final RichScrollMode mode;
  final int cacheExtent;
  final Pen background;
  final PaneOverlaySource? overlays;
  final ViewportSemanticsPort semantics;
  final ScrollPosition? vertical;
  final ScrollPosition? horizontal;

  @override
  _ViewportElement createElement() => _ViewportElement(this);

  @override
  RenderRichViewport createRenderObject(BuildContext context) =>
      RenderRichViewport(
          document: document,
          pool: pool,
          mode: mode,
          vertical: vertical,
          horizontal: horizontal,
          cacheExtent: cacheExtent,
          background: background,
          host: context as _ViewportElement,
        )
        ..overlays = overlays
        ..semantics = semantics;

  @override
  void updateRenderObject(BuildContext context, RenderRichViewport r) {
    r
      ..document = document
      ..mode = mode
      ..cacheExtent = cacheExtent
      ..background = background
      ..overlays = overlays
      ..semantics = semantics
      ..setPositions(vertical, horizontal);
  }
}

/// The element of a viewport: it mounts the widgets of the document's
/// `WidgetDocItem`s in view, by the key of their item, and drops those
/// that left it.
final class _ViewportElement extends RenderObjectElement
    implements WidgetItemHost {
  _ViewportElement(_ViewportWidget super.widget);

  final _live = <DocItemKey, Element>{};
  RichDocumentController? _controller;

  @override
  _ViewportWidget get widget => super.widget as _ViewportWidget;

  @override
  RenderRichViewport get renderObject =>
      super.renderObject as RenderRichViewport;

  @override
  void mount(Element? parent, Object? newSlot) {
    super.mount(parent, newSlot);
    _follow();
  }

  @override
  void update(_ViewportWidget newWidget) {
    super.update(newWidget);
    _follow();
  }

  void _follow() {
    final c = widget.controller;
    if (!identical(c, _controller)) {
      _controller?.detachView(renderObject);
      final binding = AppBinding.maybeOf(this);
      _controller = c
        ..attachView(
          renderObject,
          scheduler: binding?.frameWork,
          clock: binding?.twkApp.clock,
        );
    }
  }

  @override
  void unmount() {
    _controller?.detachView(renderObject);
    _controller = null;
    super.unmount();
  }

  @override
  void mountItem(int index, DocItemKey key, Widget widget) {
    // the viewport selects in it itself, in the order of the document
    _live[key] = updateChild(
      _live[key],
      ExcludeSelection(child: widget),
      index,
    )!;
  }

  @override
  void retainItems(Set<DocItemKey> keep) {
    final gone = [
      for (final key in _live.keys)
        if (!keep.contains(key)) key,
    ];
    for (final key in gone) {
      deactivateChild(_live.remove(key)!);
    }
  }

  @override
  void visitChildren(ElementVisitor visitor) => _live.values.forEach(visitor);

  @override
  void forgetChild(Element child) {
    _live.removeWhere((_, e) => identical(e, child));
    super.forgetChild(child);
  }

  @override
  void insertRenderObjectChild(RenderObject child, Object? slot) {
    renderObject.insertItem(child, slot! as int);
  }

  @override
  void moveRenderObjectChild(
    RenderObject child,
    Object? oldSlot,
    Object? newSlot,
  ) {
    renderObject.moveItem(child, newSlot! as int);
  }

  @override
  void removeRenderObjectChild(RenderObject child, Object? slot) {
    if (identical(child.parent, renderObject)) {
      renderObject.remove(child);
    }
  }
}

/// The overlays of two sources, the first one's under the second's.
final class _MergedOverlays implements PaneOverlaySource {
  _MergedOverlays(this._a, this._b);

  final PaneOverlaySource _a;
  final PaneOverlaySource _b;

  @override
  void addListener(VoidCallback listener) {
    _a.addListener(listener);
    _b.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    _a.removeListener(listener);
    _b.removeListener(listener);
  }

  @override
  List<TextStyleOverlay> overlaysFor(
    int index,
    TextDocItem item,
    DocPane pane,
  ) {
    final a = _a.overlaysFor(index, item, pane);
    final b = _b.overlaysFor(index, item, pane);
    return a.isEmpty ? b : (b.isEmpty ? a : [...a, ...b]);
  }
}
