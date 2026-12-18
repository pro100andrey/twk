/// Text selected with the mouse: a [SelectionArea] lets the [Text]s below
/// it, and the [SelectableSurface]s, be selected across,
/// by characters, words and lines, and copies what is selected to the
/// clipboard (OSC 52).
library;

import 'dart:math' show max;

import 'package:twk_core/twk_core.dart'
    show
        Axis,
        BoxConstraints,
        ClipboardPolicy,
        HitTestBehavior,
        PaintContext,
        RenderObject,
        RenderObjectWithChildMixin,
        RenderParagraph,
        SelectableSurface,
        SelectionAnchor,
        SelectionGranularity,
        SurfaceHitBuffer,
        SurfaceSelection,
        selectionBlankAt;

import '../binding/app_binding.dart';
import '../editing/editing_keys.dart'
    show copyStreamToClipboard, copyToClipboard;
import '../editing/text_editing.dart' show TextBoundaries;
import '../focus/focus.dart' show KeyBindings, KeyCombo;
import '../foundation/change_notifier.dart';
import '../foundation/controller_host.dart';
import '../framework/framework.dart';
import '../layout/one_child.dart';
import '../scroll/scrollable.dart' show ScrollPosition, Scrollable;
import '../style/style.dart';
import '../text/widgets.dart' show Text;
import 'gesture_detector.dart';
import 'mouse.dart';
import 'multi_click.dart';
import 'selectable_surface.dart' show SelectableComposite;
import 'selection_row.dart';

export 'selection_row.dart';

/// Lets the [Text]s below it be selected with the left button, as in a
/// terminal, and copies what is selected to the clipboard.
///
/// Dragging from one cell to another selects the characters between them,
/// those of both cells too, across the Texts in the order of the tree (each
/// one's text in order, whatever rows it wraps to); a double click selects
/// the word under the mouse (or the run of blanks), a triple click the
/// line, between the line breaks of its Text, and a drag after either goes
/// on by words or by lines. The first press of a click clears the
/// selection, and so does [clearKey]; a click is the next of a double or
/// triple one when it comes in the same cell within [multiClickInterval] of
/// the release before it. A render object of an app's own that is a
/// [SelectableSurface] (a painted log, a code view) is selected in as a
/// Text is, in its place in the order of the tree, its children after it, and
/// where the mouse is over a child and its own cell both, it is the
/// child's. A [SelectableComposite] (a surface with widgets inside it that it
/// selects for itself) is walked no further than itself: the `Text`s in it
/// are not selected.
///
/// A drag past the top or bottom of the vertical [Scrollable] the mouse
/// selects in scrolls it on, every 50 ms while it stays there, by the rows
/// it is past (3 at most), the selection going on to what comes under the
/// mouse; past those of a [SelectableSurface] that scrolls itself
/// ([SelectableSurface.scrollSelectionBy]), that one first, or by the
/// positions of a [SelectableComposite]. Past the left or
/// right edge, the horizontal one scrolls sideways so, by the columns
/// (the same call), and past a corner both do. The
/// Scrollable is the nearest one of that axis around the Text or
/// surface nearest the mouse, inside the area or around it. Where the
/// view starts at the screen's first row or column or ends at its last,
/// the mouse going no further, that one counts as past it, as the edge of
/// a terminal's window does. What scrolls under the mouse while it stays
/// (the wheel turned with the button held) is selected on to as well, as
/// a terminal's selection goes on.
///
/// What is selected is drawn in [style] merged onto the style of the text,
/// by default the [ThemeData.selection] of the [Theme] above. It is copied
/// to the system clipboard (OSC 52, encoded as the text comes, wrapped for tmux
/// or GNU screen when the app runs inside one) on the release that selected
/// it with [copyOnRelease], and by [copyKey]; [onCopy] is told what was
/// copied (not told of a selection too large for the wire,
/// [clipboardPolicy]'s limit: it copies nothing). The Texts are joined by line
/// breaks, with a blank line where
/// rows lie between one and the next, however many, as between a document's
/// paragraphs; with [trimTrailingBlanks], the blanks that end a line are
/// left out, as a terminal leaves them out, and [copyTransform] makes of
/// that what is copied. While something is
/// selected, [copyKey] and [clearKey] are among the keys a `KeyHintsBar`
/// shows (`copy`, `clear`). A [controller] tells whether something is
/// selected, what and where, and selects and clears from outside.
///
/// It gets every press over it, anywhere in its bounds, as a [Listener]
/// does, and the drags no `GestureDetector` inside it takes: one that
/// drags, inside, keeps its own. A press in a `TextField` or a `TextArea`
/// is the field's: it clears the selection here and selects nothing,
/// double and triple ones too, the field selecting in its own text. A
/// drag that leaves it goes on selecting to the Text nearest the mouse.
/// While mounted, it has the terminal report presses and drags, which
/// keeps the terminal's own selection from working over the app; in the
/// inline mode the mouse stays the terminal's, and nothing is selected
/// here. The pointer is an I-beam over it ([PointerShape.text]), where a
/// region inside gives it no other shape: a `Scrollbar` inside gives it
/// the arrow.
///
/// A transcript whose lines are selected across and copied on the
/// release, Alt+C copying again:
///
/// ```dart
/// SelectionArea(
///   copyKey: 'alt+c',
///   child: ListView(
///     children: const [
///       Text('> make'),
///       Text('build ok'),
///       Text('3 tests passed'),
///     ],
///   ),
/// )
/// ```
///
/// See also:
///
///  * [SelectionAreaController], what is selected, read from outside.
///  * [SelectableSurface], a render object of an app's own selected in.
///  * [ExcludeSelection], a subtree left out of what is selected.
final class SelectionArea extends StatefulWidget {
  /// Lets the Texts and Selectables below [child] be selected.
  const SelectionArea({
    required this.child,
    this.style,
    this.copyOnRelease = true,
    this.copyKey,
    this.clearKey = 'escape',
    this.trimTrailingBlanks = true,
    this.onCopy,
    this.onCopyRefused,
    this.copyTransform,
    this.clipboardPolicy = ClipboardPolicy.standard,
    this.controller,
    this.multiClickInterval = const Duration(milliseconds: 300),
    super.key,
  });

  /// Merged onto the style of the text selected; the theme's selection by
  /// default.
  final Style? style;

  /// Copies what a press selected when it is released.
  final bool copyOnRelease;

  /// A key that copies what is selected, named as [KeyCombo.parse] reads
  /// it (`'alt+c'`), bound around [child] as [KeyBindings] binds keys:
  /// with nothing selected it passes on. Null for none. `'ctrl+shift+c'`
  /// fires only with the kitty keyboard protocol: other terminals send it
  /// as Ctrl+C.
  final String? copyKey;

  /// A key that clears the selection, named as [copyKey] is: Escape by
  /// default. With nothing selected it passes on (a dialog's Escape still
  /// closes it). Null for none.
  final String? clearKey;

  /// Whether what is copied leaves out the blanks that end each line: those
  /// before a line break, and at the end of what is selected those only
  /// blanks follow up to the end of its line. True by default, as
  /// terminals copy (xterm, VTE, kitty, Alacritty, WezTerm, tmux's copy
  /// mode): the blanks a line ends in are padding more often than text, and
  /// copied they trail every line pasted.
  final bool trimTrailingBlanks;

  /// Told the text copied.
  final void Function(String text)? onCopy;

  /// What a copy may be on the wire (OSC 52): [ClipboardPolicy.standard],
  /// 74000 bytes, by default. A selection over it is refused whole.
  final ClipboardPolicy clipboardPolicy;

  /// Told the text that was not copied, because it is over
  /// [clipboardPolicy]'s limit on the wire (nothing was put on the
  /// clipboard), so the app can say so. The text is made for it only then.
  final void Function(String text)? onCopyRefused;

  /// Turns what is selected, joined and trimmed as [trimTrailingBlanks]
  /// says, into what is copied, on a release, by [copyKey] and as
  /// [SelectionAreaController.text] gives it: a prompt's marker left out,
  /// the blanks that end what is selected dropped too. What it makes empty
  /// is not copied. Null copies what is selected as it is.
  final String Function(String text)? copyTransform;

  /// Tells whether something is selected and what, and clears it, from
  /// outside the area: when what it shows changes, or by a key bound
  /// elsewhere. One area at a time.
  final SelectionAreaController? controller;

  /// How long after a release a press in the same cell is the next click
  /// of a double or triple click. It, and the scroll of a drag past the
  /// edge, are timers of the app: the area needs one above it (`runApp`, or
  /// a `Cli`), see [AppBinding.startTimer].
  final Duration multiClickInterval;

  /// What holds the Texts selected in.
  final Widget child;

  @override
  State<SelectionArea> createState() => _SelectionAreaState();
}

/// What a [SelectionArea] it is given to has selected, read and cleared
/// from outside the area: a view that shows other text clears it, and so
/// may a key bound wherever the focus is.
///
/// Its listeners are called when something comes to be selected and when
/// nothing is any more ([hasSelection]), not as a drag changes what is.
/// Given to no area, or to one no longer mounted, nothing is selected.
/// Given to an area built in place of its area (a key changed), it reads
/// what the new one selects.
///
/// A key bound around the app that clears what is selected, wherever the
/// focus is:
///
/// ```dart
/// final selection = SelectionAreaController();
/// final app = KeyBindings(
///   {'ctrl+l': selection.clear},
///   child: SelectionArea(
///     controller: selection,
///     child: const Text('select me'),
///   ),
/// );
/// ```
final class SelectionAreaController with ChangeNotifier {
  /// A controller no widget has yet.
  SelectionAreaController() {
    assert(
      DisposalTracker.created(this),
      'tracks the object',
    );
  }

  final _hosts = ControllerHost<_SelectionAreaState>();

  /// Whether anything is selected.
  bool get hasSelection => _hosts.host?._hasAttached ?? false;

  /// What is selected as the area copies it ([SelectionArea.copyTransform]
  /// included); empty while nothing is.
  String get text => _hosts.host?._text ?? '';

  /// Where the selection starts: the paragraph of a [Text] or the
  /// [SelectableSurface], and the offset in the text it copies (UTF-16 code
  /// units, [SelectableSurface.offsetOfAnchor]); null while nothing is
  /// selected.
  /// The first of what is selected in the order of the tree.
  SelectionPoint? get start => _hosts.host?._start;

  /// Where the selection ends, as [start] says it: the last of what is
  /// selected in the order of the tree, the offset after its last
  /// character.
  SelectionPoint? get end => _hosts.host?._end;

  /// Selects from [start] to [end], the Texts and Selectables between
  /// them whole, as a drag from one to the other does; whichever comes
  /// first in the order of the tree is the start. Offsets past the text
  /// are its end. Replaces what was selected; nothing is copied. Whether
  /// anything is selected: not where an object is none of the area's, or
  /// not laid out yet (the frame that shows it comes first), or the two
  /// are one place.
  ///
  /// What an app that changes its content keeps the selection across it
  /// with: read [start] and [end] before, and select between the same
  /// places of the objects it has after, once they are drawn.
  bool select(SelectionPoint start, SelectionPoint end) =>
      _hosts.host?._selectBetween(start, end) ?? false;

  /// Selects all the text of the area.
  void selectAll() => _hosts.host?._selectAll();

  /// Clears the selection, a drag under way selecting nothing more.
  void clear() => _hosts.host?._clear();

  /// [area] serves the controller, in place of the area that did, if any:
  /// where one of them has something selected and the other not, the
  /// listeners are told after the build.
  void _attach(_SelectionAreaState area) {
    final old = _hosts.attach(area);
    if ((old?._selObjs.isNotEmpty ?? false) != area._selObjs.isNotEmpty) {
      _hosts.afterBuild(_changed);
    }
  }

  /// [area] lets go of the controller: where no area takes it over and
  /// something was selected, the listeners are told after the build.
  void _detach(_SelectionAreaState area) =>
      _hosts.detach(area, area._selObjs.isNotEmpty ? _changed : null);

  void _changed() => notifyListeners();

  @override
  void dispose() {
    _hosts.dispose();
    super.dispose();
  }
}

/// Shows [child], which the [SelectionArea] above it leaves out: its
/// [Text]s and [SelectableSurface]s are neither selected nor copied, as if they
/// were not there.
///
/// What is not part of the text (line numbers, a gutter, a heading over a
/// section) goes in it, and the mouse still goes through it: a drag that
/// starts or passes over it selects the Texts nearest the mouse outside it,
/// by rows first. A [SelectionArea] inside selects in its own text, apart:
/// a drag in it is its own, as a drag in a `GestureDetector` is, and the
/// area above has nothing selected by the press.
///
/// As Flutter's `SelectionContainer.disabled`.
///
/// A listing whose line numbers are not copied with its lines:
///
/// ```dart
/// SelectionArea(
///   child: Row(
///     children: const [
///       ExcludeSelection(child: Text('1\n2')),
///       Text(' first\n second'),
///     ],
///   ),
/// )
/// ```
final class ExcludeSelection extends SingleChildRenderObjectWidget {
  /// Leaves [child] out of what the [SelectionArea] above selects.
  const ExcludeSelection({super.key, super.child});

  @override
  SingleChildRenderObjectElement createElement() => OneChildElement(this);

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderExcludeSelection();
}

/// Whether [object] is what an [ExcludeSelection] puts in the render tree:
/// a surface that finds its own selectables in a subtree (a viewport with
/// widgets in it) leaves such a subtree out, as the [SelectionArea] does.
bool isSelectionExcluded(RenderObject object) =>
    object is _RenderExcludeSelection;

/// What [ExcludeSelection] puts in the render tree: its child, as big as
/// the child is; the area does not look in it.
final class _RenderExcludeSelection extends RenderObject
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

/// A place in what a [SelectionArea] selects in: `object`, the
/// `RenderParagraph` of a [Text], or a [SelectableSurface], and `offset`
/// in the text it copies, in UTF-16 code units
/// ([SelectableSurface.anchorAtOffset] and
/// [SelectableSurface.offsetOfAnchor] map it to the surface's places).
typedef SelectionPoint = ({RenderObject object, int offset});

/// What is selected in below the area (the paragraph of a [Text], a
/// [SelectableSurface]), and the cell of the area its top
/// left is at.
///
/// A class whose objects are kept and set again by the next walk of the
/// area, not made for each: what a drag's move finds is valid until the
/// walk of the next frame.
final class _Placed {
  late RenderObject object;
  var x = 0;
  var y = 0;
}

/// Where a selection starts or ends: a surface, which one it is in the
/// order of the tree, and the range of it a click there selects (a
/// character, a word, a line).
///
/// A class with fields set in place: the one a drag finds at each move is
/// the area's own, filled again, not made for each.
final class _Edge {
  late RenderObject object;
  var index = 0;
  final hit = SurfaceHitBuffer();

  // the places of the range, made only for the edge a press keeps (the
  // anchor): a drag's move finds ints in [hit], and has the surface make
  // the one place the selection takes from it
  SelectionAnchor? startAnchor;
  SelectionAnchor? endAnchor;
}

/// A scrollable view: its position, and the render object it shows its
/// content in.
typedef _Scroller = ({ScrollPosition position, RenderObject viewport});

/// The nearest vertical and the nearest horizontal scrollable view around
/// what is selected in, if any.
typedef _Scrollers = ({_Scroller? vertical, _Scroller? horizontal});

/// How often a drag past the edge of a view scrolls it, on the app's clock.
const _edgeInterval = Duration(milliseconds: 50);

const _scrolledRows = 1;
const _scrolledColumns = 2;

final class _SelectionAreaState extends State<SelectionArea> {
  // the paragraphs of the Texts that registered with this area
  final _mine = Expando<bool>();

  // what is selected of each surface, in the order of the tree, and the
  // style it is drawn in
  // (two lists in step, not a map: a drag's every move rewrites them in
  // place, and the next selection is made in the scratch pair beside them)
  var _selObjs = <RenderObject>[];
  var _selVals = <SurfaceSelection>[];
  final _nextObjs = <RenderObject>[];
  final _nextVals = <SurfaceSelection>[];
  var _nextN = 0;
  Style? _style;

  // the clicks of a double or triple click so far, counted by the same
  // [MultiClick] a link's click is, so the two never disagree
  late var _multi = MultiClick(interval: widget.multiClickInterval);
  var _clicks = 0;

  // where the press under way started its selection, by characters (1),
  // words (2) or lines (3); and whether it selected anything
  // (the one object [_anchorEdge] while a press has one, else null)
  _Edge? _anchor;
  final _anchorEdge = _Edge();
  final _focusEdge = _Edge();
  var _unit = 1;
  var _selectedByPress = false;

  // the surfaces told a drag that selects in them started, to be told it
  // ended
  // (a list the few of them are searched in, and cleared with its room kept:
  // a set made its tables again at each clear; _draggingSpare is what
  // _stopDrag reads while _dragging takes what that changes)
  final _dragging = <RenderObject>{};

  // the cell of the screen the mouse is at in the press under way (the area
  // may move under it, scrolled); the frame callback scrolling a view on
  // while the mouse is past its edge; the positions of the views around the
  // object selected in last, which tell a drag that they moved (the wheel
  // over a mouse that stays), and whether a look at what is under the mouse
  // is waiting for the end of the frame; the view around the object last
  // asked for
  // (_atSet tells where the mouse is: no record is made for each move)
  var _atSet = false;
  var _atX = 0;
  var _atY = 0;
  // the mouse in the area's cells, found by [_locateMouse]
  var _mouseX = 0;
  var _mouseY = 0;
  int? _edge;
  AppBinding? _frames;
  var _watched = <ScrollPosition>[];
  var _looking = false;
  (RenderObject, _Scrollers)? _scroller;

  /// What is selected as it is copied: the Texts joined by line breaks, a
  /// blank line where rows lie between them, trimmed, and transformed
  /// ([SelectionArea.copyTransform]).
  String get _text {
    final out = StringBuffer();
    _writeText(out);
    final text = out.toString();
    final transform = widget.copyTransform;
    return transform == null || text.isEmpty ? text : transform(text);
  }

  /// What is selected, joined and trimmed, written to [out] as it is
  /// found, before [SelectionArea.copyTransform].
  void _writeText(StringSink out) {
    // the row under all that is copied so far, a Text beside a taller one
    // not ending it; null before the first
    int? bottom;
    RenderObject? before;
    for (var i = 0; i < _selObjs.length; i++) {
      final p = _selObjs[i];
      final selection = _selVals[i];
      if (p.owner == null) {
        continue;
      }
      final top = _offsetY(p);
      if (bottom != null) {
        final row = _rowOf(p);
        final rowBefore = before == null ? null : _rowOf(before);
        // cells of a row are tab-separated, the rows of one table under
        // one another (a rule between them is no blank line) line-separated
        out.write(
          row == null || rowBefore == null
              ? (top > bottom ? '\n\n' : '\n')
              : identical(row, rowBefore)
              ? '\t'
              : '\n',
        );
      }
      before = p;
      _targetOf(p).write(
        selection,
        out,
        trimTrailingBlanks: widget.trimTrailingBlanks,
      );
      bottom = max(bottom ?? top, top + p.height);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.controller?._attach(this);
  }

  @override
  void didUpdateWidget(SelectionArea oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.multiClickInterval != oldWidget.multiClickInterval) {
      _multi = MultiClick(interval: widget.multiClickInterval);
    }
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller?._detach(this);
      widget.controller?._attach(this);
    }
  }

  @override
  void dispose() {
    widget.controller?._detach(this);
    _stopDrag();
    for (final o in _selObjs) {
      _targetOf(o).apply(null, const Style());
    }
    super.dispose();
  }

  // what _placed found last, and the frame it was found after: the layout
  // changes in frames alone, so the events between two take it again. The
  // list is made again in place, and the walk keeps its place in fields,
  // with its callbacks made once: a frame's walk makes no closure
  final _placedFound = <_Placed>[];
  var _placedN = 0;
  var _placedIn = -1;
  var _walkX = 0;
  var _walkY = 0;
  late final void Function(RenderObject) _walkChild = _walkChildOf;
  late final void Function(SelectableSurface, int, int) _walkNestedFn =
      _walkNested;

  /// The paragraphs of this area's Texts and the [SelectableSurface]s
  /// below it, in the order of the tree, each where it is in the area: as
  /// found last where no frame began since, a drag's moves and its timers
  /// not walking the area each. The list is the area's own, filled again by
  /// the next walk: not kept past the call.
  List<_Placed> _placed() {
    final frame = AppBinding.maybeOf(context)?.framesBegun;
    if (frame != null && frame == _placedIn) {
      return _placedFound;
    }
    _placedN = 0;
    final root = context.findRenderObject();
    if (root != null) {
      _walkX = 0;
      _walkY = 0;
      _walk(root);
    }
    _placedIn = frame ?? -1;
    return _placedFound;
  }

  // the object at the place of _walkX, _walkY, and what is below it
  void _walk(RenderObject o) {
    if (o is _RenderExcludeSelection) {
      return;
    }
    final x = _walkX;
    final y = _walkY;
    if (o is RenderParagraph) {
      if ((_mine[o] ?? false) &&
          o.width > 0 &&
          o.height > 0 &&
          o.hasSelectableContent) {
        _addPlaced(o, x, y);
      }
      return;
    }
    final target = _targetOrNull(o);
    if (target != null && o.width > 0 && o.height > 0 && target.hasContent) {
      _addPlaced(o, x, y);
    }
    if (o is SelectableSurface) {
      o.visitNestedSelectables(_walkNestedFn);
    }
    // a composite selects for itself: what is in it takes no part
    if (o is! SelectableComposite) {
      o.visitChildren(_walkChild);
    }
    _walkX = x;
    _walkY = y;
  }

  int _placedIndexOf(List<_Placed> placed, RenderObject o) {
    for (var i = 0; i < _placedN; i++) {
      if (identical(placed[i].object, o)) {
        return i;
      }
    }
    return -1;
  }

  void _addPlaced(RenderObject o, int x, int y) {
    if (_placedN == _placedFound.length) {
      _placedFound.add(_Placed());
    }
    _placedFound[_placedN++]
      ..object = o
      ..x = x
      ..y = y;
  }

  void _walkChildOf(RenderObject c) {
    final x = _walkX;
    final y = _walkY;
    _walkX = x + c.parentData.dx;
    _walkY = y + c.parentData.dy;
    _walk(c);
    _walkX = x;
    _walkY = y;
  }

  void _walkNested(SelectableSurface nested, int dx, int dy) {
    if (nested.width > 0 && nested.height > 0 && nested.hasSelectableContent) {
      _addPlaced(nested, _walkX + dx, _walkY + dy);
    }
  }

  /// The edge a click at [x], [y] of the area makes by [_unit]: in the
  /// paragraph there (the last of those that overlap there, as the one
  /// painted over the others: a child of a surface over it), or else in
  /// the nearest one, by rows first.
  /// Fills [into] and returns it, or returns null where nothing is there.
  _Edge? _edgeAt(
    List<_Placed> placed,
    int x,
    int y,
    _Edge into, {
    bool keep = false,
  }) {
    var best = -1;
    var bestRows = 0;
    var bestColumns = 0;
    for (var i = 0; i < _placedN; i++) {
      final object = placed[i].object;
      final rows = _outside(y, placed[i].y, object.height);
      final columns = _outside(x, placed[i].x, object.width);
      if (best < 0 ||
          rows < bestRows ||
          (rows == bestRows && columns < bestColumns) ||
          // one inside another, or one over another: the one the mouse is
          // over is the later of them, a surface's child over it
          (rows == 0 && columns == 0 && bestRows == 0 && bestColumns == 0)) {
        best = i;
        bestRows = rows;
        bestColumns = columns;
      }
    }
    if (best < 0) {
      return null;
    }
    final object = placed[best].object;
    final left = placed[best].x;
    final top = placed[best].y;
    final anchor = _anchor;
    final surface = _targetOf(object).surface;
    final hit = into.hit;
    if (!_targetOf(object).hit(
      x - left,
      y - top,
      hit,
      switch (_unit) {
        2 => SelectionGranularity.word,
        3 => SelectionGranularity.line,
        _ => SelectionGranularity.grapheme,
      },
      anchor != null && identical(anchor.object, object)
          ? anchor.hit.paneId
          : null,
    )) {
      return null;
    }
    into
      ..object = object
      ..index = best;
    if (keep) {
      into
        ..startAnchor = surface.anchorOf(hit, hit.from)
        ..endAnchor = hit.to == hit.from
            ? into.startAnchor
            : surface.anchorOf(hit, hit.to);
    } else {
      into
        ..startAnchor = null
        ..endAnchor = null;
    }
    return into;
  }

  void _down(PointerEvent event) {
    if (event.button != 0) {
      return;
    }
    final tracker = MouseTracker.of(context);
    if (tracker != null && _taken[tracker] == tracker.presses) {
      // a text field's press: it selects in the field, nothing here
      _multi.cancel();
      _clicks = 0;
      _anchor = null;
      _selectedByPress = false;
      _selectNone();
      return;
    }
    _clicks = _multi.press(event, AppBinding.of(context).twkApp.clock);
    _unit = _clicks;
    _selectedByPress = false;
    _stopDrag();
    // a release the terminal lost ends the drag's timers too
    tracker?.whenReleased(_stopDrag);
    _setAt(event.screenX, event.screenY);
    _scroller = null;
    final placed = _placed();
    // the press is found with no lock: the last drag's pane lock (its
    // anchor's) is not the new press's
    _anchor = null;
    final anchor = _anchor = _edgeAt(
      placed,
      event.x,
      event.y,
      _anchorEdge,
      keep: true,
    );
    if (_clicks == 1 || anchor == null) {
      _selectNone();
    } else {
      _selectTo(placed, anchor);
    }
  }

  void _drag(DragUpdateDetails details) {
    if (_anchor == null) {
      return;
    }
    _setAt(details.event.screenX, details.event.screenY);
    _track();
  }

  void _setAt(int x, int y) {
    _atSet = true;
    _atX = x;
    _atY = y;
  }

  /// Tells [o], a surface selected in, that a drag selects in it, once.
  void _noteDragging(RenderObject o) {
    if (_atSet && _anchor != null && _dragging.add(o)) {
      _targetOf(o).dragChanged(active: true);
    }
  }

  /// Selects on to what is under the mouse, scrolling on the view it is
  /// past the edge of while it stays there: a step now, and one each
  /// [_edgeInterval] of the app's clock, at the frame it is due in. What
  /// scrolls under the mouse while it stays (the wheel) is selected on to,
  /// as a terminal's selection goes on, when the view tells it moved
  /// ([_watch]), once the frame that laid it out is over.
  void _track() {
    final focus = _follow();
    if (focus == null) {
      return;
    }
    _watch(focus.object);
    if (_edge == null && _scrollPast(focus)) {
      _scheduleEdge();
    }
  }

  void _scheduleEdge() {
    final binding = _frames = AppBinding.of(context);
    _edge = binding.scheduleFrameCallback(
      _edgeStep,
      at: Duration(
        microseconds:
            binding.twkApp.clock.elapsedMicroseconds +
            _edgeInterval.inMicroseconds,
      ),
    );
  }

  void _edgeStep(Duration _) {
    _edge = null;
    if (!mounted) {
      return;
    }
    // what the last step scrolled under the mouse is laid out by now
    final focus = _follow();
    if (focus != null && _scrollPast(focus)) {
      _scheduleEdge();
    }
  }

  /// Has [_moved] called when a view around [o] scrolls.
  void _watch(RenderObject o) {
    final (:vertical, :horizontal) = _scrollersOf(o);
    final v = vertical?.position;
    final h = horizontal?.position;
    // unchanged: the positions watched are these, in this order, with no
    // list built to compare on a drag's every move
    final n = (v == null ? 0 : 1) + (h == null ? 0 : 1);
    if (n == _watched.length &&
        (n == 0 ||
            (identical(_watched[0], v ?? h) &&
                (n == 1 || identical(_watched[1], h))))) {
      return;
    }
    final positions = [?v, ?h];
    _unwatch();
    _frames = AppBinding.of(context);
    _watched = positions;
    for (final p in positions) {
      p.addListener(_moved);
    }
  }

  void _unwatch() {
    for (final p in _watched) {
      p.removeListener(_moved);
    }
    _watched = [];
  }

  // a view moved: look again at what is under the mouse when the frame
  // that lays out what came under it is over
  void _moved() {
    if (_looking || _anchor == null || !_atSet) {
      return;
    }
    _looking = true;
    _frames?.addPostFrameCallback((_) {
      _looking = false;
      if (mounted && _atSet && _anchor != null) {
        // the frame laid the area out again after it was last walked
        _placedIn = -1;
        _track();
      }
    });
  }

  void _up(PointerEvent event) {
    if (event.button != 0) {
      return;
    }
    _stopDrag();
    if (_selectedByPress || _clicks > 1) {
      // what came under the mouse since it moved last (the view scrolled
      // under it)
      _follow();
    }
    _atSet = false;
    _scroller = null;
    _stopDrag();
    _multi.release(AppBinding.of(context).twkApp.clock);
    if (widget.copyOnRelease && _selectedByPress) {
      _copy();
    }
  }

  /// Selects from the anchor to what is under the mouse now; what that is
  /// in, and where.
  _Placed? _follow() {
    if (_anchor == null || !_locateMouse()) {
      return null;
    }
    final placed = _placed();
    final focus = _edgeAt(placed, _mouseX, _mouseY, _focusEdge);
    if (focus == null) {
      return null;
    }
    _selectTo(placed, focus);
    return placed[focus.index];
  }

  /// Finds the cell of the area the mouse is at, as the area was laid out
  /// last, in [_mouseX] and [_mouseY]; whether there is one.
  bool _locateMouse() {
    final root = context.findRenderObject();
    if (!_atSet || root == null) {
      return false;
    }
    _mouseX = _atX - _offsetX(root);
    _mouseY = _atY - _offsetY(root);
    return true;
  }

  void _stopEdge() {
    final id = _edge;
    if (id != null) {
      _edge = null;
      _frames?.cancelFrameCallback(id);
    }
  }

  /// Stops what a drag runs: the scrolling past an edge, the watch on the
  /// views that scroll under the mouse.
  void _stopDrag() {
    _stopEdge();
    _unwatch();
    if (_dragging.isNotEmpty) {
      final over = _dragging.toList();
      _dragging.clear();
      for (final o in over) {
        _targetOf(o).dragChanged(active: false);
      }
    }
  }

  /// Scrolls on the views the mouse is past the edge of, if it is, for
  /// [focus], what it selects in: up or down [focus] itself when it is a
  /// surface that scrolls, else the vertical [Scrollable]
  /// around it, and sideways [focus] when it scrolls so, else the
  /// horizontal one.
  /// Whether anything scrolled.
  bool _scrollPast(_Placed focus) {
    final root = context.findRenderObject();
    if (!_locateMouse() || root == null) {
      return false;
    }
    final atX = _mouseX;
    final atY = _mouseY;
    final areaLeft = _offsetX(root);
    final areaTop = _offsetY(root);
    var screen = root;
    for (var p = root.parent; p != null; p = p.parent) {
      screen = p;
    }
    final o = focus.object;
    final scrolled = _targetOf(o).scroll(
      _pastEdge(atY, focus.y, o.height, areaTop, screen.height),
      _pastEdge(atX, focus.x, o.width, areaLeft, screen.width),
    );
    var rows = scrolled & _scrolledRows != 0;
    var columns = scrolled & _scrolledColumns != 0;
    final (:vertical, :horizontal) = _scrollersOf(o);
    if (!rows && vertical != null) {
      final (:position, :viewport) = vertical;
      final top = _offsetY(viewport) - areaTop;
      rows = _scrollOn(
        position,
        _pastEdge(atY, top, viewport.height, areaTop, screen.height),
      );
    }
    if (!columns && horizontal != null) {
      final (:position, :viewport) = horizontal;
      final left = _offsetX(viewport) - areaLeft;
      columns = _scrollOn(
        position,
        _pastEdge(atX, left, viewport.width, areaLeft, screen.width),
      );
    }
    return rows || columns;
  }

  /// The nearest vertical and horizontal [Scrollable]s around [o], one of
  /// the objects selected in: inside the area or around it. The positions
  /// a [SelectableComposite] reports come first, asked each time: one not
  /// attached when the drag began, or replaced since, is seen.
  _Scrollers _scrollersOf(RenderObject o) {
    final kept = _scroller;
    final around = kept != null && identical(kept.$1, o)
        ? kept.$2
        : _findScrollersOf(o);
    if (o is! SelectableComposite) {
      return around;
    }
    _Scroller? vertical;
    _Scroller? horizontal;
    o.visitSelectionScrollPositions((position) {
      final scroller = (position: position, viewport: o);
      if (position.axis == Axis.vertical) {
        vertical ??= scroller;
      } else {
        horizontal ??= scroller;
      }
    });
    return (
      vertical: vertical ?? around.vertical,
      horizontal: horizontal ?? around.horizontal,
    );
  }

  // the Scrollables around [o], found by walking the tree: kept in
  // [_scroller] for the drag, as the walk costs each frame it is asked
  _Scrollers _findScrollersOf(RenderObject o) {
    Element? found;
    void visit(Element e) {
      if (found != null) {
        return;
      }
      if (e is RenderObjectElement && identical(e.renderObject, o)) {
        found = e;
        return;
      }
      e.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
    _Scroller? vertical;
    _Scroller? horizontal;
    // the position of the nearest Scrollable above `at`, and that one
    for (
      var at = found;
      at != null && (vertical == null || horizontal == null);
    ) {
      final position = Scrollable.maybeOf(at);
      Element? scrollable;
      at.visitAncestorElements((a) {
        if (a.widget is! Scrollable) {
          return true;
        }
        scrollable = a;
        return false;
      });
      final viewport = scrollable?.findRenderObject();
      if (position == null || viewport == null) {
        break;
      }
      final scroller = (position: position, viewport: viewport);
      if (position.axis == Axis.vertical) {
        vertical ??= scroller;
      } else {
        horizontal ??= scroller;
      }
      if (vertical != null && horizontal != null) {
        break;
      }
      at = scrollable;
    }
    final scrollers = (vertical: vertical, horizontal: horizontal);
    _scroller = (o, scrollers);
    return scrollers;
  }

  /// Selects from the anchor to [focus], whichever comes first in the
  /// order of the tree, both included.
  void _selectTo(List<_Placed> placed, _Edge focus) {
    final anchor = _anchor!;
    var a = -1;
    for (var i = 0; i < _placedN; i++) {
      if (identical(placed[i].object, anchor.object)) {
        a = i;
        break;
      }
    }
    if (a < 0) {
      _selectNone();
      return;
    }
    final ah = anchor.hit;
    final fh = focus.hit;
    final aFirst =
        a < focus.index ||
        (a == focus.index && ah.compareAt(ah.from, fh, fh.from) <= 0);
    final from = aFirst ? a : focus.index;
    final surface = _targetOf(placed[focus.index].object).surface;
    final start = aFirst ? anchor.startAnchor! : surface.anchorOf(fh, fh.from);
    final fromPane = aFirst ? ah.paneId : fh.paneId;
    final aLast =
        a > focus.index ||
        (a == focus.index && ah.compareAt(ah.to, fh, fh.to) >= 0);
    final to = aLast ? a : focus.index;
    final end = aLast ? anchor.endAnchor! : surface.anchorOf(fh, fh.to);
    final toPane = aLast ? ah.paneId : fh.paneId;
    _between(placed, from, start, to, end, fromPane, toPane);
    _select();
    _selectedByPress = _selObjs.isNotEmpty;
  }

  /// Makes what is selected from [start] of the text of the [from]th of
  /// [placed] to [end] of the [to]th, the ones between whole, the next
  /// selection ([_select] takes it).
  void _between(
    List<_Placed> placed,
    int from,
    SelectionAnchor start,
    int to,
    SelectionAnchor end, [
    int? fromPane,
    int? toPane,
  ]) {
    _nextN = 0;
    for (var i = from; i <= to; i++) {
      final p = placed[i].object;
      final target = _targetOf(p);
      final s = i == from ? start : target.first;
      final e = i == to ? end : target.last;
      if (s.compareTo(e) < 0) {
        _addNext(
          p,
          SurfaceSelection(
            s,
            e,
            paneId: i == from
                ? fromPane
                : i == to
                ? toPane
                : null,
          ),
        );
      }
    }
  }

  /// Whether anything selected is still in the tree, as [_start] reads.
  bool get _hasAttached {
    for (var i = 0; i < _selObjs.length; i++) {
      if (_selObjs[i].owner != null) {
        return true;
      }
    }
    return false;
  }

  /// Where the selection starts, null while nothing is selected.
  SelectionPoint? get _start {
    for (var i = 0; i < _selObjs.length; i++) {
      final o = _selObjs[i];
      if (o.owner != null) {
        return (
          object: o,
          offset: _targetOf(o).surface.offsetOfAnchor(_selVals[i].start),
        );
      }
    }
    return null;
  }

  /// Where the selection ends, null while nothing is selected.
  SelectionPoint? get _end {
    SelectionPoint? end;
    for (var i = 0; i < _selObjs.length; i++) {
      final o = _selObjs[i];
      if (o.owner != null) {
        end = (
          object: o,
          offset: _targetOf(o).surface.offsetOfAnchor(_selVals[i].end),
        );
      }
    }
    return end;
  }

  /// Selects from [start] to [end], whichever comes first in the order of
  /// the tree; whether it did.
  bool _selectBetween(SelectionPoint start, SelectionPoint end) {
    _letGoOfDrag();
    final placed = _placed();
    final a = _placedIndexOf(placed, start.object);
    final b = _placedIndexOf(placed, end.object);
    if (a < 0 || b < 0) {
      _selectNone();
      return false;
    }
    SelectionAnchor at(int i, int offset) =>
        _targetOf(placed[i].object).surface.anchorAtOffset(offset);
    final sa = at(a, start.offset);
    final sb = at(b, end.offset);
    final aFirst = a < b || (a == b && sa.compareTo(sb) <= 0);
    if (aFirst) {
      _between(placed, a, sa, b, sb);
    } else {
      _between(placed, b, sb, a, sa);
    }
    _select();
    return _selObjs.isNotEmpty;
  }

  /// Selects all of the text of the area.
  void _selectAll() {
    _letGoOfDrag();
    final placed = _placed();
    if (_placedN == 0) {
      return;
    }
    _between(
      placed,
      0,
      _targetOf(placed.first.object).first,
      _placedN - 1,
      _targetOf(placed[_placedN - 1].object).last,
    );
    _select();
  }

  /// Selects nothing.
  void _selectNone() {
    _nextN = 0;
    _select();
  }

  // (the scratch lists only grow: [_nextN] of them are the next selection,
  // for no list to be made again by a move that selects)
  void _addNext(RenderObject o, SurfaceSelection value) {
    if (_nextN == _nextObjs.length) {
      _nextObjs.add(o);
      _nextVals.add(value);
    } else {
      _nextObjs[_nextN] = o;
      _nextVals[_nextN] = value;
    }
    _nextN++;
  }

  /// Selects what [_between] made ([_nextObjs] with [_nextVals]): the
  /// surfaces whose part changed are told, and only they repaint; the area
  /// itself is built again only when something comes to be selected or
  /// nothing is any more. Of the same surfaces as before, a drag's every
  /// move, the lists are changed in place.
  void _select() {
    final n = _nextN;
    var same = n == _selObjs.length;
    for (var i = 0; same && i < n; i++) {
      same = identical(_nextObjs[i], _selObjs[i]);
    }
    final style = _style ?? const Style();
    if (same) {
      for (var i = 0; i < n; i++) {
        final value = _nextVals[i];
        if (_selVals[i] != value) {
          _selVals[i] = value;
          final o = _nextObjs[i];
          _targetOf(o).apply(value, style);
          _noteDragging(o);
        }
      }
      return;
    }
    final oldObjs = _selObjs;
    final oldVals = _selVals;
    final nextObjs = _selObjs = _nextObjs.sublist(0, n);
    _selVals = _nextVals.sublist(0, n);
    for (var i = 0; i < n; i++) {
      final o = nextObjs[i];
      final at = _indexOf(oldObjs, o);
      if (at < 0 || oldVals[at] != _nextVals[i]) {
        _targetOf(o).apply(_nextVals[i], style);
        _noteDragging(o);
      }
    }
    for (final o in oldObjs) {
      if (_indexOf(nextObjs, o) < 0) {
        _targetOf(o).apply(null, style);
      }
    }
    final had = oldObjs.isNotEmpty;
    if (had != nextObjs.isNotEmpty) {
      setState(() {});
    }
    if (widget.controller case final controller?
        when had != nextObjs.isNotEmpty && controller._hosts.isHost(this)) {
      controller._changed();
    }
  }

  /// Clears the selection, a drag under way selecting nothing more.
  void _clear() {
    _letGoOfDrag();
    _selectNone();
  }

  void _letGoOfDrag() {
    _stopDrag();
    _anchor = null;
    _selectedByPress = false;
  }

  /// Copies what is selected, if anything is, to the system clipboard.
  ///
  /// The selection is written to the clipboard's encoder as it is found
  /// ([copyStreamToClipboard]): the text is made whole only for what needs
  /// it, [SelectionArea.copyTransform] and the callbacks, and then only of
  /// a copy that fits the wire (and of a refused one for
  /// [SelectionArea.onCopyRefused]).
  void _copy() {
    if (AppBinding.maybeOf(context) == null) {
      return;
    }
    final policy = widget.clipboardPolicy;
    final String? text;
    final bool copied;
    if (widget.copyTransform == null) {
      text = null;
      copied = copyStreamToClipboard(context, _writeText, policy: policy);
    } else {
      text = _text;
      copied =
          text.isNotEmpty && copyToClipboard(context, text, policy: policy);
    }
    if (copied) {
      widget.onCopy?.call(text ?? _text);
    } else if (widget.onCopyRefused case final refused?) {
      final all = text ?? _text;
      // nothing selected is not a refusal
      if (all.isNotEmpty) {
        refused(all);
      }
    }
  }

  // the key bindings of the area, made again when its keys change
  String? _keysOf;
  String? _keysOfClear;
  var _keysMade = false;
  late Map<String, VoidCallback?> _bindings;
  late Map<String, VoidCallback?> _unbound;
  late Map<String, String> _hints;

  @override
  Widget build(BuildContext context) {
    final style = widget.style ?? Theme.of(context).selection;
    if (style != _style) {
      _style = style;
      for (var i = 0; i < _selObjs.length; i++) {
        _targetOf(_selObjs[i]).apply(_selVals[i], style);
      }
    }
    final selected = _selObjs.isNotEmpty;
    final copy = widget.copyKey;
    final clear = widget.clearKey == copy ? null : widget.clearKey;
    // the keys and hints are the same selected or not, the callbacks null
    // while nothing is: a key bound to null is not taken nor listed, and
    // the layer takes the new callbacks without parsing the keys again
    if (!_keysMade || copy != _keysOf || clear != _keysOfClear) {
      _keysMade = true;
      _keysOf = copy;
      _keysOfClear = clear;
      _bindings = {?copy: _copy, ?clear: _clear};
      _unbound = {?copy: null, ?clear: null};
      _hints = {?copy: 'copy', ?clear: 'clear'};
    }
    return KeyBindings(
      selected ? _bindings : _unbound,
      hints: _hints,
      child: MouseRegion(
        cursor: PointerShape.text,
        child: Listener(
          onPointerDown: _down,
          onPointerUp: _up,
          behavior: HitTestBehavior.translucent,
          child: GestureDetector(
            onPanUpdate: _drag,
            behavior: HitTestBehavior.translucent,
            child: MultiClickScope(
              interval: widget.multiClickInterval,
              child: _SelectionScope(this, child: widget.child),
            ),
          ),
        ),
      ),
    );
  }
}

/// The columns or rows [at] is outside [start, start + extent): 0 inside.
int _outside(int at, int start, int extent) => at < start
    ? start - at
    : (at >= start + extent ? at - (start + extent) + 1 : 0);

/// The rows (or columns) [at] is past the view whose rows are [start] to
/// [start] + [extent], in the area's rows: less than 0 above it (left of
/// it), more than 0 below (right), 3 at most. [areaStart] is the row of the
/// screen the area's first is, [screenExtent] the screen's rows: where the
/// view starts at the screen's first row, that row counts as past it, and
/// where it ends at its last, that one.
int _pastEdge(int at, int start, int extent, int areaStart, int screenExtent) {
  final first = areaStart + start <= 0 ? start + 1 : start;
  final last = areaStart + start + extent >= screenExtent
      ? start + extent - 2
      : start + extent - 1;
  final d = at < first ? at - first : (at > last ? at - last : 0);
  return d < -3 ? -3 : (d > 3 ? 3 : d);
}

/// Where [list] has [o], else -1.
int _indexOf(List<RenderObject> list, RenderObject o) {
  for (var i = 0; i < list.length; i++) {
    if (identical(list[i], o)) {
      return i;
    }
  }
  return -1;
}

/// Scrolls [position] on by [by]; whether it moved.
bool _scrollOn(ScrollPosition position, int by) {
  if (by == 0) {
    return false;
  }
  final from = position.pixels;
  position.jumpTo(from + by);
  return position.pixels != from;
}

/// The nearest [SelectionRow] above [o], if any.
RenderObject? _rowOf(RenderObject o) {
  for (var p = o.parent; p != null; p = p.parent) {
    if (p is SelectionRow) {
      return p;
    }
  }
  return null;
}

/// The column [o] is at from the left of the screen, as last laid out.
int _offsetX(RenderObject o) {
  var x = 0;
  for (RenderObject? p = o; p != null; p = p.parent) {
    x += p.parentData.dx;
  }
  return x;
}

/// The row [o] is at from the top of the screen, as last laid out.
int _offsetY(RenderObject o) {
  var y = 0;
  for (RenderObject? p = o; p != null; p = p.parent) {
    y += p.parentData.dy;
  }
  return y;
}

/// The target of [o], null for a render object that is no
/// [SelectableSurface].
_Target? _targetOrNull(RenderObject o) {
  final kept = _targets[o];
  if (kept != null) {
    return kept;
  }
  return o is SelectableSurface ? _targets[o] = _Target(o) : null;
}

final _targets = Expando<_Target>('SelectionArea.target');

_Target _targetOf(RenderObject o) => _targetOrNull(o)!;

/// What a [SelectionArea] selects in as one: a [SelectableSurface], with
/// the area's rules for words given to it.
final class _Target {
  const _Target(this.surface);

  final SelectableSurface surface;

  bool get hasContent => surface.hasSelectableContent;

  SelectionAnchor get first => surface.firstSelectionAnchor!;

  SelectionAnchor get last => surface.lastSelectionAnchor!;

  bool hit(
    int x,
    int y,
    SurfaceHitBuffer into,
    SelectionGranularity granularity,
    int? paneLock,
  ) => surface.hitTestSelection(
    x,
    y,
    into,
    granularity: granularity,
    paneLock: paneLock,
    words: _wordAt,
  );

  void apply(SurfaceSelection? selection, Style style) =>
      surface.applySelection(selection, style.pen);

  void write(
    SurfaceSelection selection,
    StringSink out, {
    required bool trimTrailingBlanks,
  }) => surface.writeSelectedText(
    selection,
    out,
    trimTrailingBlanks: trimTrailingBlanks,
  );

  /// What scrolled, [_scrolledRows] and [_scrolledColumns] as bits.
  int scroll(int rows, int columns) {
    if (rows == 0 && columns == 0) {
      return 0;
    }
    final moved = surface.scrollSelectionBy(rows, columns);
    return (moved && rows != 0 ? _scrolledRows : 0) |
        (moved && columns != 0 ? _scrolledColumns : 0);
  }

  void dragChanged({required bool active}) =>
      surface.onSelectionDragChanged(active);
}

/// The word of [text] the cluster [start, end) is in, or the run of blanks
/// it is in.
void _wordAt(String text, SurfaceHitBuffer range) {
  final start = range.from;
  final end = range.to;
  if (!selectionBlankAt(text, start)) {
    range
      ..from = text.wordStartBefore(end)
      ..to = text.wordEndAfter(start);
    return;
  }
  var s = start;
  var e = end;
  while (s > 0 && selectionBlankAt(text, s - 1)) {
    s--;
  }
  while (e < text.length && selectionBlankAt(text, e)) {
    e++;
  }
  range
    ..from = s
    ..to = e;
}

/// What the [Text]s below a [SelectionArea] find it by.
final class _SelectionScope extends InheritedWidget {
  const _SelectionScope(this.area, {required super.child});

  final _SelectionAreaState area;

  @override
  bool updateShouldNotify(_SelectionScope oldWidget) =>
      !identical(area, oldWidget.area);
}

// How a text field keeps its presses from the SelectionArea above it;
// hidden from the library's exports.

// the press of each app's mouse a field took, by its number
// (MouseTracker.presses)
final _taken = Expando<int>();

/// Takes the press under way of [tracker]'s app from the [SelectionArea]s
/// it was hit in: they clear their selection and select nothing by it.
/// Called by the press's [Listener] below them, which gets it first.
void takePressFromSelectionArea(MouseTracker tracker) =>
    _taken[tracker] = tracker.presses;

// How a Text takes part in the SelectionArea above it; hidden from the
// library's exports.

/// Whether [context] is below a [SelectionArea]: there, what is no text,
/// such as a scrollbar, gives the pointer the arrow over the area's
/// I-beam.
bool inSelectionArea(BuildContext context) =>
    context.getInheritedWidgetOfExactType<_SelectionScope>() != null;

/// Makes [paragraph], the one of the [Text] at [context], selectable in the
/// [SelectionArea] above [context], if there is one.
void addToSelectionArea(BuildContext context, RenderParagraph paragraph) {
  final scope = context.getInheritedWidgetOfExactType<_SelectionScope>();
  if (scope != null) {
    scope.area._mine[paragraph] = true;
  }
}
