import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart' show ClipboardPolicy, ClipboardWriter;

import '../document/document.dart';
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
  late final PainterPool _pool =
      widget.pool ?? PainterPool(capacity: widget.poolCapacity);

  late final _semantics = ViewportSemanticsPort(
    roleOf: (item) => widget.semanticsRole?.call(item),
  );

  RichDocumentController get _controller =>
      widget.controller ?? (_own ??= RichDocumentController());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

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
      overlays: widget.overlays,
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
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      canRequestFocus: widget.canRequestFocus,
      physics: widget.physics,
      keyHints: widget.keyHints,
      viewportBuilder: (context, v, h) => viewport(v, h),
    );
    // the keys of the selection: Ctrl+A where an area is to select in,
    // Ctrl+C while something is selected (with nothing, the key passes on)
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => KeyBindings(
        {
          if (controller.selectionArea != null) 'ctrl+a': controller.selectAll,
          'ctrl+c': controller.hasSelection ? () => _copy(context) : null,
        },
        hints: {
          if (widget.keyHints && controller.selectionArea != null)
            'ctrl+a': 'select all',
          if (widget.keyHints && controller.hasSelection) 'ctrl+c': 'copy',
        },
        child: Semantics(nodes: _semantics, child: scrollable),
      ),
    );
  }

  // the selection written to the clipboard as it is found: neither its
  // text nor its base64 is ever whole
  void _copy(BuildContext context) {
    final terminal = AppBinding.maybeOf(context)?.twkApp.terminal;
    if (terminal == null) {
      return;
    }
    final writer = ClipboardWriter(
      multiplexer: terminal.info.multiplexer,
      policy: widget.clipboardPolicy,
    );
    if (!_controller.writeSelection(writer)) {
      return;
    }
    final empty = writer.isEmpty;
    final wire = writer.finish();
    if (!empty && wire != null) {
      terminal.write(wire);
    }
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
      _controller = c..attachView(renderObject);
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
