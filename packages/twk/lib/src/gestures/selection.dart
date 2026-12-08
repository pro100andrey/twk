/// Text selected with the mouse: a [SelectionArea] lets the [Text]s below
/// it, and the [SelectableSurface]s and [Selectable]s, be selected across,
/// by characters, words and lines, and copies what is selected to the
/// clipboard (OSC 52).
library;

import 'dart:math' show max, min;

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
        SurfaceHit,
        SurfaceSelection,
        TextAnchor,
        selectionBlankAt,
        selectionLineAt,
        writeSelectedTextRange;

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
import 'selectable.dart';

export 'selectable.dart' hide selectInSelectable;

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
/// [Selectable] (a painted log, a code view) is selected in as a Text is,
/// in its place in the order of the tree, its children after it, and
/// where the mouse is over a child and its own cell both, it is the
/// child's.
///
/// A drag past the top or bottom of the vertical [Scrollable] the mouse
/// selects in scrolls it on, every 50 ms while it stays there, by the rows
/// it is past (3 at most), the selection going on to what comes under the
/// mouse; past those of a [Selectable] that scrolls itself
/// ([Selectable.scrollSelectionBy]), that one first. Past the left or
/// right edge, the horizontal one scrolls sideways so, by the columns
/// ([Selectable.scrollSelectionAcross]), and past a corner both do. The
/// Scrollable is the nearest one of that axis around the Text or
/// Selectable nearest the mouse, inside the area or around it. Where the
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
///  * [Selectable], a render object of an app's own selected in.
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
  /// [Selectable], and the offset in its text (UTF-16 code units, the
  /// range [Selectable.selection] has); null while nothing is selected.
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
    if ((old?._selected.isNotEmpty ?? false) != area._selected.isNotEmpty) {
      _hosts.afterBuild(_changed);
    }
  }

  /// [area] lets go of the controller: where no area takes it over and
  /// something was selected, the listeners are told after the build.
  void _detach(_SelectionAreaState area) =>
      _hosts.detach(area, area._selected.isNotEmpty ? _changed : null);

  void _changed() => notifyListeners();

  @override
  void dispose() {
    _hosts.dispose();
    super.dispose();
  }
}

/// Shows [child], which the [SelectionArea] above it leaves out: its
/// [Text]s and [Selectable]s are neither selected nor copied, as if they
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
/// `RenderParagraph` of a [Text], a [SelectableSurface] or a [Selectable],
/// and `offset` in its text, in UTF-16 code units (0 in a surface whose
/// places are not offsets into a text, see [TextAnchor]).
typedef SelectionPoint = ({RenderObject object, int offset});

/// What is selected in below the area (the paragraph of a [Text], a
/// [SelectableSurface], a [Selectable]), and the cell of the area its top
/// left is at.
typedef _Placed = ({RenderObject object, int x, int y});

/// Where a selection starts or ends: a surface, which one it is in the
/// order of the tree, and the range of it a click there selects (a
/// character, a word, a line).
typedef _Edge = ({
  RenderObject object,
  int index,
  SelectionAnchor start,
  SelectionAnchor end,
  int? paneId,
});

/// A scrollable view: its position, and the render object it shows its
/// content in.
typedef _Scroller = ({ScrollPosition position, RenderObject viewport});

/// The nearest vertical and the nearest horizontal scrollable view around
/// what is selected in, if any.
typedef _Scrollers = ({_Scroller? vertical, _Scroller? horizontal});

/// How often a drag past the edge of a view scrolls it, on the app's clock.
const _edgeInterval = Duration(milliseconds: 50);

final class _SelectionAreaState extends State<SelectionArea> {
  // the paragraphs of the Texts that registered with this area
  final _mine = Expando<bool>();

  // what is selected of each surface, in the order of the tree, and the
  // style it is drawn in
  var _selected = <RenderObject, SurfaceSelection>{};
  Style? _style;

  // the clicks of a double or triple click so far, counted by the same
  // [MultiClick] a link's click is, so the two never disagree
  late var _multi = MultiClick(interval: widget.multiClickInterval);
  var _clicks = 0;

  // where the press under way started its selection, by characters (1),
  // words (2) or lines (3); and whether it selected anything
  _Edge? _anchor;
  var _unit = 1;
  var _selectedByPress = false;

  // the surfaces told a drag that selects in them started, to be told it
  // ended
  final _dragging = <RenderObject>{};

  // the cell of the screen the mouse is at in the press under way (the area
  // may move under it, scrolled); the frame callback scrolling a view on
  // while the mouse is past its edge; the positions of the views around the
  // object selected in last, which tell a drag that they moved (the wheel
  // over a mouse that stays), and whether a look at what is under the mouse
  // is waiting for the end of the frame; the view around the object last
  // asked for
  (int, int)? _at;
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
    for (final MapEntry(key: p, value: selection) in _selected.entries) {
      if (p.owner == null) {
        continue;
      }
      final (_, top) = _offsetOf(p);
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
    for (final o in _selected.keys) {
      _targetOf(o).apply(null, const Style());
    }
    super.dispose();
  }

  // what _placed found last, and the frame it was found after: the layout
  // changes in frames alone, so the events between two take it again
  List<_Placed>? _placedFound;
  var _placedIn = -1;

  /// The paragraphs of this area's Texts and the surfaces and [Selectable]s
  /// below it, in the order of the tree, each where it is in the area: as
  /// found last where no frame began since, a drag's moves and its timers
  /// not walking the area each.
  List<_Placed> _placed() {
    final frame = AppBinding.maybeOf(context)?.framesBegun;
    final found = _placedFound;
    if (found != null && frame != null && frame == _placedIn) {
      return found;
    }
    final placed = <_Placed>[];
    void visit(RenderObject o, int x, int y) {
      if (o is _RenderExcludeSelection) {
        return;
      }
      if (o is RenderParagraph) {
        if ((_mine[o] ?? false) &&
            o.width > 0 &&
            o.height > 0 &&
            o.hasSelectableContent) {
          placed.add((object: o, x: x, y: y));
        }
        return;
      }
      final target = _targetOrNull(o);
      if (target != null && o.width > 0 && o.height > 0 && target.hasContent) {
        placed.add((object: o, x: x, y: y));
      }
      if (o is SelectableSurface) {
        o.visitNestedSelectables((nested, dx, dy) {
          if (nested.width > 0 &&
              nested.height > 0 &&
              nested.hasSelectableContent) {
            placed.add((object: nested, x: x + dx, y: y + dy));
          }
        });
      }
      o.visitChildren(
        (c) => visit(c, x + c.parentData.dx, y + c.parentData.dy),
      );
    }

    final root = context.findRenderObject();
    if (root != null) {
      visit(root, 0, 0);
    }
    _placedFound = placed;
    _placedIn = frame ?? -1;
    return placed;
  }

  /// The edge a click at [x], [y] of the area makes by [_unit]: in the
  /// paragraph there (the last of those that overlap there, as the one
  /// painted over the others: a child of a [Selectable] over it), or else in
  /// the nearest one, by rows first.
  _Edge? _edgeAt(List<_Placed> placed, int x, int y) {
    var best = -1;
    var bestRows = 0;
    var bestColumns = 0;
    for (var i = 0; i < placed.length; i++) {
      final (:object, x: left, y: top) = placed[i];
      final rows = _outside(y, top, object.height);
      final columns = _outside(x, left, object.width);
      if (best < 0 ||
          rows < bestRows ||
          (rows == bestRows && columns < bestColumns) ||
          // one inside another, or one over another: the one the mouse is
          // over is the later of them, a Selectable's child over it
          (rows == 0 && columns == 0 && bestRows == 0 && bestColumns == 0)) {
        best = i;
        bestRows = rows;
        bestColumns = columns;
      }
    }
    if (best < 0) {
      return null;
    }
    final (:object, x: left, y: top) = placed[best];
    final anchor = _anchor;
    final hit = _targetOf(object).hit(
      x - left,
      y - top,
      switch (_unit) {
        2 => SelectionGranularity.word,
        3 => SelectionGranularity.line,
        _ => SelectionGranularity.grapheme,
      },
      anchor != null && identical(anchor.object, object) ? anchor.paneId : null,
    );
    if (hit == null) {
      return null;
    }
    return (
      object: object,
      index: best,
      start: hit.start,
      end: hit.end,
      paneId: hit.paneId,
    );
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
      _select(const {});
      return;
    }
    _clicks = _multi.press(event, AppBinding.of(context).twkApp.clock);
    _unit = _clicks;
    _selectedByPress = false;
    _stopDrag();
    // a release the terminal lost ends the drag's timers too
    tracker?.whenReleased(_stopDrag);
    _at = (event.screenX, event.screenY);
    _scroller = null;
    final placed = _placed();
    final anchor = _anchor = _edgeAt(placed, event.x, event.y);
    if (_clicks == 1 || anchor == null) {
      _select(const {});
    } else {
      _selectTo(placed, anchor);
    }
  }

  void _drag(DragUpdateDetails details) {
    if (_anchor == null) {
      return;
    }
    _at = (details.event.screenX, details.event.screenY);
    _track();
  }

  /// Tells [o], a surface selected in, that a drag selects in it, once.
  void _noteDragging(RenderObject o) {
    if (_at != null && _anchor != null && _dragging.add(o)) {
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
    final positions = [?vertical?.position, ?horizontal?.position];
    if (positions.length == _watched.length &&
        [
          for (var i = 0; i < positions.length; i++)
            identical(positions[i], _watched[i]),
        ].every((same) => same)) {
      return;
    }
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
    if (_looking || _anchor == null || _at == null) {
      return;
    }
    _looking = true;
    _frames?.addPostFrameCallback((_) {
      _looking = false;
      if (mounted && _at != null && _anchor != null) {
        // the frame laid the area out again after it was last walked
        _placedFound = null;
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
    _at = null;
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
    final at = _mouse();
    if (_anchor == null || at == null) {
      return null;
    }
    final placed = _placed();
    final focus = _edgeAt(placed, at.$1, at.$2);
    if (focus == null) {
      return null;
    }
    _selectTo(placed, focus);
    return placed[focus.index];
  }

  /// The cell of the area the mouse is at, as the area was laid out last.
  (int, int)? _mouse() {
    final at = _at;
    final root = context.findRenderObject();
    if (at == null || root == null) {
      return null;
    }
    final (x, y) = _offsetOf(root);
    return (at.$1 - x, at.$2 - y);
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
  /// surface or a [Selectable] that scrolls, else the vertical [Scrollable]
  /// around it, and sideways [focus] when it scrolls so, else the
  /// horizontal one.
  /// Whether anything scrolled.
  bool _scrollPast(_Placed focus) {
    final at = _mouse();
    final root = context.findRenderObject();
    if (at == null || root == null) {
      return false;
    }
    final (areaLeft, areaTop) = _offsetOf(root);
    var screen = root;
    for (var p = root.parent; p != null; p = p.parent) {
      screen = p;
    }
    int down(int top, int extent) =>
        _pastEdge(at.$2, top, extent, areaTop, screen.height);
    int across(int left, int extent) =>
        _pastEdge(at.$1, left, extent, areaLeft, screen.width);
    final o = focus.object;
    final (rows: scrolledRows, columns: scrolledColumns) = _targetOf(o).scroll(
      down(focus.y, o.height),
      across(focus.x, o.width),
    );
    var rows = scrolledRows;
    var columns = scrolledColumns;
    final (:vertical, :horizontal) = _scrollersOf(o);
    if (!rows && vertical != null) {
      final (:position, :viewport) = vertical;
      final top = _offsetOf(viewport).$2 - areaTop;
      rows = _scrollOn(position, down(top, viewport.height));
    }
    if (!columns && horizontal != null) {
      final (:position, :viewport) = horizontal;
      final left = _offsetOf(viewport).$1 - areaLeft;
      columns = _scrollOn(position, across(left, viewport.width));
    }
    return rows || columns;
  }

  /// The nearest vertical and horizontal [Scrollable]s around [o], one of
  /// the objects selected in: inside the area or around it.
  _Scrollers _scrollersOf(RenderObject o) {
    if (_scroller case (final of, final scrollers) when identical(of, o)) {
      return scrollers;
    }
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
    for (var at = found; at != null;) {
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
    final a = placed.indexWhere((p) => identical(p.object, anchor.object));
    if (a < 0) {
      _select(const {});
      return;
    }
    final aFirst =
        a < focus.index ||
        (a == focus.index && anchor.start.compareTo(focus.start) <= 0);
    final (from, start, fromPane) = aFirst
        ? (a, anchor.start, anchor.paneId)
        : (focus.index, focus.start, focus.paneId);
    final aLast =
        a > focus.index ||
        (a == focus.index && anchor.end.compareTo(focus.end) >= 0);
    final (to, end, toPane) = aLast
        ? (a, anchor.end, anchor.paneId)
        : (focus.index, focus.end, focus.paneId);
    _select(_between(placed, from, start, to, end, fromPane, toPane));
    _selectedByPress = _selected.isNotEmpty;
  }

  /// What is selected from [start] of the text of the [from]th of [placed]
  /// to [end] of the [to]th, the ones between whole.
  Map<RenderObject, SurfaceSelection> _between(
    List<_Placed> placed,
    int from,
    SelectionAnchor start,
    int to,
    SelectionAnchor end, [
    int? fromPane,
    int? toPane,
  ]) {
    final selected = <RenderObject, SurfaceSelection>{};
    for (var i = from; i <= to; i++) {
      final p = placed[i].object;
      final target = _targetOf(p);
      final s = i == from ? start : target.first;
      final e = i == to ? end : target.last;
      if (s.compareTo(e) < 0) {
        selected[p] = SurfaceSelection(
          s,
          e,
          paneId: i == from
              ? fromPane
              : i == to
              ? toPane
              : null,
        );
      }
    }
    return selected;
  }

  /// Whether anything selected is still in the tree, as [_start] reads.
  bool get _hasAttached => _selected.keys.any((o) => o.owner != null);

  /// Where the selection starts, null while nothing is selected.
  SelectionPoint? get _start {
    for (final MapEntry(key: o, value: selection) in _selected.entries) {
      if (o.owner != null) {
        return (object: o, offset: _offsetOfAnchor(selection.start));
      }
    }
    return null;
  }

  /// Where the selection ends, null while nothing is selected.
  SelectionPoint? get _end {
    SelectionPoint? end;
    for (final MapEntry(key: o, value: selection) in _selected.entries) {
      if (o.owner != null) {
        end = (object: o, offset: _offsetOfAnchor(selection.end));
      }
    }
    return end;
  }

  /// Selects from [start] to [end], whichever comes first in the order of
  /// the tree; whether it did.
  bool _selectBetween(SelectionPoint start, SelectionPoint end) {
    _letGoOfDrag();
    final placed = _placed();
    final a = placed.indexWhere((p) => identical(p.object, start.object));
    final b = placed.indexWhere((p) => identical(p.object, end.object));
    if (a < 0 || b < 0) {
      _select(const {});
      return false;
    }
    SelectionAnchor at(int i, int offset) =>
        _anchorAtOffset(_targetOf(placed[i].object), offset);
    final sa = at(a, start.offset);
    final sb = at(b, end.offset);
    final aFirst = a < b || (a == b && sa.compareTo(sb) <= 0);
    final selected = aFirst
        ? _between(placed, a, sa, b, sb)
        : _between(placed, b, sb, a, sa);
    _select(selected);
    return selected.isNotEmpty;
  }

  /// Selects all of the text of the area.
  void _selectAll() {
    _letGoOfDrag();
    final placed = _placed();
    if (placed.isEmpty) {
      return;
    }
    _select(
      _between(
        placed,
        0,
        _targetOf(placed.first.object).first,
        placed.length - 1,
        _targetOf(placed.last.object).last,
      ),
    );
  }

  /// Selects [selected]: the surfaces whose part changed are told, and
  /// only they repaint; the area itself is built again only when something
  /// comes to be selected or nothing is any more.
  void _select(Map<RenderObject, SurfaceSelection> selected) {
    final changed = <RenderObject>{
      for (final MapEntry(:key, :value) in selected.entries)
        if (_selected[key] != value) key,
      for (final p in _selected.keys)
        if (!selected.containsKey(p)) p,
    };
    if (changed.isEmpty) {
      return;
    }
    for (final o in changed) {
      _targetOf(o).apply(selected[o], _style ?? const Style());
      if (selected.containsKey(o)) {
        _noteDragging(o);
      }
    }
    final had = _selected.isNotEmpty;
    _selected = Map.of(selected);
    if (had != selected.isNotEmpty) {
      setState(() {});
    }
    if (widget.controller case final controller?
        when had != selected.isNotEmpty && controller._hosts.isHost(this)) {
      controller._changed();
    }
  }

  /// Clears the selection, a drag under way selecting nothing more.
  void _clear() {
    _letGoOfDrag();
    _select(const {});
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

  @override
  Widget build(BuildContext context) {
    final style = widget.style ?? Theme.of(context).selection;
    if (style != _style) {
      _style = style;
      for (final MapEntry(:key, :value) in _selected.entries) {
        _targetOf(key).apply(value, style);
      }
    }
    final selected = _selected.isNotEmpty;
    final copy = widget.copyKey;
    final clear = widget.clearKey == copy ? null : widget.clearKey;
    return KeyBindings(
      {
        ?copy: selected ? _copy : null,
        ?clear: selected ? _clear : null,
      },
      hints: {
        if (selected && copy != null) copy: 'copy',
        if (selected && clear != null) clear: 'clear',
      },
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

/// Where [o] is from the top left of the screen, as last laid out.
(int, int) _offsetOf(RenderObject o) {
  var x = 0;
  var y = 0;
  for (RenderObject? p = o; p != null; p = p.parent) {
    x += p.parentData.dx;
    y += p.parentData.dy;
  }
  return (x, y);
}

/// What a [SelectionArea] selects in as one: a [SelectableSurface], or a
/// [Selectable] through the adapter that makes one of it.
sealed class _Target {
  const _Target();

  bool get hasContent;

  SelectionAnchor get first;

  SelectionAnchor get last;

  SurfaceHit? hit(
    int x,
    int y,
    SelectionGranularity granularity,
    int? paneLock,
  );

  void apply(SurfaceSelection? selection, Style style);

  void write(
    SurfaceSelection selection,
    StringSink out, {
    required bool trimTrailingBlanks,
  });

  /// Scrolls it by [rows] and [columns] where it scrolls itself; which of
  /// them moved.
  ({bool rows, bool columns}) scroll(int rows, int columns);

  void dragChanged({required bool active});
}

/// The surface [o] is, a [SelectableSurface] first; null for what is
/// neither it nor a [Selectable].
_Target? _targetOrNull(RenderObject o) {
  final kept = _targets[o];
  if (kept != null) {
    return kept;
  }
  return _targets[o] = switch (o) {
    final SelectableSurface s => _SurfaceTarget(s),
    final Selectable s => _SelectableTarget(s),
    _ => null,
  };
}

final _targets = Expando<_Target>('SelectionArea.target');

_Target _targetOf(RenderObject o) => _targetOrNull(o)!;

/// A [SelectableSurface], as it is.
final class _SurfaceTarget extends _Target {
  const _SurfaceTarget(this.surface);

  final SelectableSurface surface;

  @override
  bool get hasContent => surface.hasSelectableContent;

  @override
  SelectionAnchor get first => surface.firstSelectionAnchor!;

  @override
  SelectionAnchor get last => surface.lastSelectionAnchor!;

  @override
  SurfaceHit? hit(
    int x,
    int y,
    SelectionGranularity granularity,
    int? paneLock,
  ) => surface.hitTestSelection(
    x,
    y,
    granularity: granularity,
    paneLock: paneLock,
    words: _wordAt,
  );

  @override
  void apply(SurfaceSelection? selection, Style style) =>
      surface.applySelection(selection, style.pen);

  @override
  void write(
    SurfaceSelection selection,
    StringSink out, {
    required bool trimTrailingBlanks,
  }) => surface.writeSelectedText(
    selection,
    out,
    trimTrailingBlanks: trimTrailingBlanks,
  );

  @override
  ({bool rows, bool columns}) scroll(int rows, int columns) {
    if (rows == 0 && columns == 0) {
      return (rows: false, columns: false);
    }
    final moved = surface.scrollSelectionBy(rows, columns);
    return (rows: moved && rows != 0, columns: moved && columns != 0);
  }

  @override
  void dragChanged({required bool active}) =>
      surface.onSelectionDragChanged(active);
}

/// A [Selectable], the selection of which is a range of its text: until it
/// is a surface, which says its places without its whole text built.
final class _SelectableTarget extends _Target {
  const _SelectableTarget(this.selectable);

  final Selectable selectable;

  @override
  bool get hasContent => selectable.selectableText.isNotEmpty;

  @override
  SelectionAnchor get first => const TextAnchor(0);

  @override
  SelectionAnchor get last => TextAnchor(selectable.selectableText.length);

  @override
  SurfaceHit? hit(
    int x,
    int y,
    SelectionGranularity granularity,
    int? paneLock,
  ) {
    final text = selectable.selectableText;
    var (start, end) = selectable.selectableRangeAt(x, y);
    switch (granularity) {
      case SelectionGranularity.word when start < end:
        (start, end) = _wordAt(text, start, end);
      case SelectionGranularity.line:
        final last = selectable.height - 1;
        final (s, _) = selectable.selectableRangeAt(
          -1,
          y < 0 ? 0 : min(y, last),
        );
        (start, end) = selectionLineAt(text, s);
      case _:
    }
    return (start: TextAnchor(start), end: TextAnchor(end), paneId: null);
  }

  @override
  void apply(SurfaceSelection? selection, Style style) => selectInSelectable(
    selectable,
    selection == null
        ? null
        : (_offsetOfAnchor(selection.start), _offsetOfAnchor(selection.end)),
    style,
  );

  @override
  void write(
    SurfaceSelection selection,
    StringSink out, {
    required bool trimTrailingBlanks,
  }) => writeSelectedTextRange(
    selectable.selectableText,
    _offsetOfAnchor(selection.start),
    _offsetOfAnchor(selection.end),
    out,
    trim: trimTrailingBlanks,
  );

  @override
  ({bool rows, bool columns}) scroll(int rows, int columns) => (
    rows: rows != 0 && selectable.scrollSelectionBy(rows),
    columns: columns != 0 && selectable.scrollSelectionAcross(columns),
  );

  @override
  void dragChanged({required bool active}) {}
}

/// The offset of [anchor] into a text: its own for a [TextAnchor], 0 for a
/// place of a surface that is not one.
int _offsetOfAnchor(SelectionAnchor anchor) =>
    anchor is TextAnchor ? anchor.offset : 0;

/// The place of [target] at [offset] into its text, as far as it goes.
SelectionAnchor _anchorAtOffset(_Target target, int offset) {
  final last = target.last;
  if (last is TextAnchor) {
    return TextAnchor(offset.clamp(0, last.offset));
  }
  return offset <= 0 ? target.first : last;
}

/// The word of [text] the cluster [start, end) is in, or the run of blanks
/// it is in.
(int, int) _wordAt(String text, int start, int end) {
  if (!selectionBlankAt(text, start)) {
    return (text.wordStartBefore(end), text.wordEndAfter(start));
  }
  var s = start;
  var e = end;
  while (s > 0 && selectionBlankAt(text, s - 1)) {
    s--;
  }
  while (e < text.length && selectionBlankAt(text, e)) {
    e++;
  }
  return (s, e);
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
