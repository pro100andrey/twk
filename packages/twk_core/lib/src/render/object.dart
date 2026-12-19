part of 'render.dart';

/// The sizes a parent lets a child take in [RenderObject.layout]: a width
/// from [minWidth] to [maxWidth] and a height from [minHeight] to
/// [maxHeight], in cells.
///
/// Constraints go down the tree and sizes come up, as in Flutter: a parent
/// lays each child out within constraints, the child sets its
/// [RenderObject.width] and [RenderObject.height] within them, and the
/// parent places it. A limit of [unbounded] limits nothing (a child of a
/// [RenderViewport] along its axis); [isTight] constraints leave the child
/// one size, which makes it a relayout boundary.
///
/// ```dart
/// const c = BoxConstraints(maxWidth: 40, minHeight: 1, maxHeight: 10);
/// assert(c.constrainWidth(60) == 40 && c.constrainHeight(0) == 1);
/// assert(const BoxConstraints.tight(80, 24).isTight);
/// assert(c.loosen() == const BoxConstraints.loose(40, 10));
/// ```
///
/// See also:
///
///  * [RenderConstrainedBox], which lays its child out within constraints
///    of its own.
final class BoxConstraints {
  /// Constraints from [minWidth] to [maxWidth] wide and from [minHeight] to
  /// [maxHeight] tall, each minimum at most its maximum; a bound left out
  /// limits nothing, as in Flutter.
  const BoxConstraints({
    this.minWidth = 0,
    this.maxWidth = unbounded,
    this.minHeight = 0,
    this.maxHeight = unbounded,
  }) : assert(
         minWidth >= 0 && minHeight >= 0 && maxWidth >= 0 && maxHeight >= 0,
         'a constraint is never negative; a size computed by subtracting '
         'insets or a gap needs a floor of 0 (max(0, width - padding))',
       ),
       assert(
         minWidth <= maxWidth && minHeight <= maxHeight,
         'each minimum at most its maximum',
       );

  /// Exactly [w] wide and [h] tall.
  const BoxConstraints.tight(int w, int h)
    : this(minWidth: w, maxWidth: w, minHeight: h, maxHeight: h);

  /// Exactly [width] wide and [height] tall where given, any size along an
  /// axis left out.
  const BoxConstraints.tightFor({int? width, int? height})
    : minWidth = width ?? 0,
      maxWidth = width ?? unbounded,
      minHeight = height ?? 0,
      maxHeight = height ?? unbounded,
      assert(
        (width ?? 0) >= 0 && (height ?? 0) >= 0,
        'a constraint is never negative; a size computed by subtracting '
        'insets or a gap needs a floor of 0 (max(0, width - padding))',
      );

  /// At most [w] wide and [h] tall, any size down to nothing.
  const BoxConstraints.loose(int w, int h) : this(maxWidth: w, maxHeight: h);

  /// As big as these allow along each axis: [width] and [height] exactly
  /// where given, the biggest the parent allows ([unbounded] as a minimum,
  /// which the parent's constraints bring down to its maximum) where left
  /// out.
  const BoxConstraints.expand({int? width, int? height})
    : minWidth = width ?? unbounded,
      maxWidth = width ?? unbounded,
      minHeight = height ?? unbounded,
      maxHeight = height ?? unbounded,
      assert(
        (width ?? 0) >= 0 && (height ?? 0) >= 0,
        'a constraint is never negative; a size computed by subtracting '
        'insets or a gap needs a floor of 0 (max(0, width - padding))',
      );

  /// An extent no screen reaches: a limit that limits nothing, as Flutter's
  /// infinity does.
  static const int unbounded = 1 << 30;

  /// The fewest columns the child may be wide.
  final int minWidth;

  /// The most columns the child may be wide; [unbounded] for any number.
  final int maxWidth;

  /// The fewest rows the child may be tall.
  final int minHeight;

  /// The most rows the child may be tall; [unbounded] for any number.
  final int maxHeight;

  /// The width nearest to [width] these constraints allow: [width] held
  /// between [minWidth] and [maxWidth].
  int constrainWidth(int width) =>
      width < minWidth ? minWidth : (width > maxWidth ? maxWidth : width);

  /// The height nearest to [height] these constraints allow: [height] held
  /// between [minHeight] and [maxHeight].
  int constrainHeight(int height) => height < minHeight
      ? minHeight
      : (height > maxHeight ? maxHeight : height);

  /// Only one size fits.
  bool get isTight => minWidth >= maxWidth && minHeight >= maxHeight;

  /// Only one width fits.
  bool get hasTightWidth => minWidth >= maxWidth;

  /// Only one height fits.
  bool get hasTightHeight => minHeight >= maxHeight;

  /// The width has a limit: [maxWidth] is less than [unbounded].
  bool get hasBoundedWidth => maxWidth < unbounded;

  /// The height has a limit: [maxHeight] is less than [unbounded].
  bool get hasBoundedHeight => maxHeight < unbounded;

  /// No width fits but [unbounded] ones: [minWidth] is [unbounded].
  bool get hasInfiniteWidth => minWidth >= unbounded;

  /// No height fits but [unbounded] ones: [minHeight] is [unbounded].
  bool get hasInfiniteHeight => minHeight >= unbounded;

  /// The largest size these allow: [maxWidth] by [maxHeight].
  ({int width, int height}) get biggest =>
      (width: constrainWidth(unbounded), height: constrainHeight(unbounded));

  /// The smallest size these allow: [minWidth] by [minHeight].
  ({int width, int height}) get smallest =>
      (width: constrainWidth(0), height: constrainHeight(0));

  /// These with the bounds given in place of the ones they have.
  BoxConstraints copyWith({
    int? minWidth,
    int? maxWidth,
    int? minHeight,
    int? maxHeight,
  }) => BoxConstraints(
    minWidth: minWidth ?? this.minWidth,
    maxWidth: maxWidth ?? this.maxWidth,
    minHeight: minHeight ?? this.minHeight,
    maxHeight: maxHeight ?? this.maxHeight,
  );

  /// These with [insets] taken off: the room left inside them. The
  /// minimums and the maximums shrink by the insets, none below 0, and a
  /// bound that is [unbounded] stays so, a minimum too (an infinite one
  /// minus a finite is infinite, as in Flutter).
  BoxConstraints deflate(EdgeInsets insets) {
    final h = insets.horizontal;
    final v = insets.vertical;
    final minW = hasInfiniteWidth
        ? unbounded
        : (minWidth > h ? minWidth - h : 0);
    final minH = hasInfiniteHeight
        ? unbounded
        : (minHeight > v ? minHeight - v : 0);
    return BoxConstraints(
      minWidth: minW,
      maxWidth: hasBoundedWidth
          ? (maxWidth - h > minW ? maxWidth - h : minW)
          : unbounded,
      minHeight: minH,
      maxHeight: hasBoundedHeight
          ? (maxHeight - v > minH ? maxHeight - v : minH)
          : unbounded,
    );
  }

  /// These with no minimum: any size down to nothing, up to the same
  /// maximum.
  BoxConstraints loosen() => BoxConstraints(
    maxWidth: maxWidth,
    maxHeight: maxHeight,
  );

  /// These held within [constraints]: each bound brought between the
  /// minimum and the maximum of the same axis there.
  BoxConstraints enforce(BoxConstraints constraints) => BoxConstraints(
    minWidth: constraints.constrainWidth(minWidth),
    maxWidth: constraints.constrainWidth(maxWidth),
    minHeight: constraints.constrainHeight(minHeight),
    maxHeight: constraints.constrainHeight(maxHeight),
  );

  /// These with [width] and [height] made the only size that fits along
  /// their axes, held within the bounds these have; an axis left out stays
  /// as it is.
  BoxConstraints tighten({int? width, int? height}) => BoxConstraints(
    minWidth: width == null ? minWidth : constrainWidth(width),
    maxWidth: width == null ? maxWidth : constrainWidth(width),
    minHeight: height == null ? minHeight : constrainHeight(height),
    maxHeight: height == null ? maxHeight : constrainHeight(height),
  );

  /// The widths of these, any height.
  BoxConstraints widthConstraints() =>
      BoxConstraints(minWidth: minWidth, maxWidth: maxWidth);

  /// The heights of these, any width.
  BoxConstraints heightConstraints() =>
      BoxConstraints(minHeight: minHeight, maxHeight: maxHeight);

  @override
  bool operator ==(Object other) =>
      other is BoxConstraints &&
      other.minWidth == minWidth &&
      other.maxWidth == maxWidth &&
      other.minHeight == minHeight &&
      other.maxHeight == maxHeight;
  @override
  int get hashCode => Object.hash(minWidth, maxWidth, minHeight, maxHeight);
}

/// What a frame paints with: the canvas a [RenderObject.paint] draws on,
/// the surface under it and the presenter that turns it into bytes.
///
/// A frame hands one to [PipelineOwner.flushPaint]; a `Screen` has all
/// three:
///
/// ```dart
/// final screen = Screen(80, 24);
/// final ctx = PaintContext(screen.canvas, screen.surface, screen.presenter);
/// ```
final class PaintContext {
  /// What a frame paints with: [canvas] over [surface], which [presenter]
  /// presents.
  PaintContext(this.canvas, this.surface, this.presenter);

  /// What [RenderObject.paint] draws on, its origin at the object being
  /// painted and clipped to its bounds.
  final Canvas canvas;

  /// The cells [canvas] writes to, which keep what was painted between
  /// frames: an object that scrolls shifts its rows here
  /// ([Surface.scrollRect]), and the terminal scrolls them in hardware.
  final Surface surface;

  /// What turns the surface's changes into bytes for the terminal.
  final Presenter presenter;
}

/// What a parent keeps on each child: where the child is, and whatever
/// else its layout needs per child (a fixed height, a flex factor). The
/// parent sets it up when it adopts the child
/// ([RenderObject.setupParentData]) and fills it in its layout.
class ParentData {
  /// The data of a child not laid out yet, at the origin.
  ParentData();

  /// The column of the child's left edge inside the parent, set by the
  /// parent's layout.
  var dx = 0;

  /// The row of the child's top edge inside the parent, set by the
  /// parent's layout.
  var dy = 0;

  /// Adds what the parent's layout keeps here besides the offset (a flex
  /// factor, the edges a child is pinned to) to the description of the
  /// child ([RenderObject.describe]).
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {}
}

/// What a [ContainerRenderObjectMixin] keeps on each child besides its
/// offset: the children before and after it.
mixin ContainerParentDataMixin on ParentData {
  /// The child before this one; null for the first.
  RenderObject? previousSibling;

  /// The child after this one; null for the last.
  RenderObject? nextSibling;
}

/// The children of a render object that has any number of them, in order,
/// linked through their [ContainerParentDataMixin]s: inserting after a
/// sibling, moving and removing take the same time at any position, and
/// walking the list allocates nothing. The object gives each child it
/// adopts a [P] in [setupParentData].
mixin ContainerRenderObjectMixin<P extends ContainerParentDataMixin>
    on RenderObject {
  var _childCount = 0;
  RenderObject? _firstChild;
  RenderObject? _lastChild;

  /// How many children this object has.
  int get childCount => _childCount;

  /// The first child, painted first and hit tested last; null without
  /// children.
  RenderObject? get firstChild => _firstChild;

  /// The last child, painted last (over the others) and hit tested first;
  /// null without children.
  RenderObject? get lastChild => _lastChild;

  /// The child before [child]; null for the first.
  RenderObject? childBefore(RenderObject child) {
    assert(identical(child.parent, this), '$child is not a child of $this');
    return (child.parentData as P).previousSibling;
  }

  /// The child after [child]; null for the last.
  RenderObject? childAfter(RenderObject child) {
    assert(identical(child.parent, this), '$child is not a child of $this');
    return (child.parentData as P).nextSibling;
  }

  /// Adopts [child] and puts it after [after], one of the children, or
  /// first when [after] is null.
  void insert(RenderObject child, {RenderObject? after}) {
    assert(!identical(child, this), 'a render object is not its own child');
    assert(child.parent == null, '$child already has a parent');
    assert(
      after == null || identical(after.parent, this),
      '$after is not a child of $this',
    );
    adopt(child);
    assert(child.parentData is P, 'setupParentData gives each child a $P');
    _link(child, after);
  }

  /// Adopts [child] and puts it last.
  void add(RenderObject child) => insert(child, after: _lastChild);

  /// Adds [children] in order.
  void addAll(List<RenderObject>? children) {
    if (children != null) {
      for (var i = 0; i < children.length; i++) {
        add(children[i]);
      }
    }
  }

  /// Takes [child] out of the list and drops it.
  void remove(RenderObject child) {
    assert(identical(child.parent, this), '$child is not a child of $this');
    _unlink(child);
    drop(child);
  }

  /// Drops every child.
  void removeAll() {
    var child = _firstChild;
    while (child != null) {
      final at = child.parentData as P;
      final next = at.nextSibling;
      at
        ..previousSibling = null
        ..nextSibling = null;
      drop(child);
      child = next;
    }
    _firstChild = null;
    _lastChild = null;
    _childCount = 0;
  }

  /// Puts [child], one of the children, after [after], another one, or
  /// first when [after] is null.
  void move(RenderObject child, {RenderObject? after}) {
    assert(identical(child.parent, this), '$child is not a child of $this');
    assert(
      after == null || identical(after.parent, this),
      '$after is not a child of $this',
    );
    if (identical(child, after) ||
        identical((child.parentData as P).previousSibling, after)) {
      return;
    }
    _unlink(child);
    _link(child, after);
    _markNeedsLayout();
  }

  void _link(RenderObject child, RenderObject? after) {
    final at = child.parentData as P;
    final next = after == null
        ? _firstChild
        : (after.parentData as P).nextSibling;
    at
      ..previousSibling = after
      ..nextSibling = next;
    if (after == null) {
      _firstChild = child;
    } else {
      (after.parentData as P).nextSibling = child;
    }
    if (next == null) {
      _lastChild = child;
    } else {
      (next.parentData as P).previousSibling = child;
    }
    _childCount++;
  }

  void _unlink(RenderObject child) {
    final at = child.parentData as P;
    final previous = at.previousSibling;
    final next = at.nextSibling;
    if (previous == null) {
      _firstChild = next;
    } else {
      (previous.parentData as P).nextSibling = next;
    }
    if (next == null) {
      _lastChild = previous;
    } else {
      (next.parentData as P).previousSibling = previous;
    }
    at
      ..previousSibling = null
      ..nextSibling = null;
    _childCount--;
  }

  @override
  void visitChildren(void Function(RenderObject child) visit) {
    var child = _firstChild;
    while (child != null) {
      final next = (child.parentData as P).nextSibling;
      visit(child);
      child = next;
    }
  }

  /// Defers to the children.
  @override
  HitTestBehavior get hitTestBehavior => HitTestBehavior.deferToChild;

  /// From the last child back: a later child is painted over an earlier
  /// one.
  @override
  bool hitTestChildren(HitTestResult result, int x, int y) {
    for (var child = _lastChild; child != null;) {
      final at = child.parentData as P;
      if (child.hitTest(result, x - at.dx, y - at.dy)) {
        return true;
      }
      child = at.previousSibling;
    }
    return false;
  }
}

/// The child of a render object that has at most one.
mixin RenderObjectWithChildMixin on RenderObject {
  RenderObject? _child;

  /// The one child of this object; null for none.
  ///
  /// Setting it drops the child there was and adopts the new one, which
  /// lays this object out again.
  RenderObject? get child => _child;

  /// Drops the child there was and adopts [c].
  set child(RenderObject? c) {
    final old = _child;
    if (identical(c, old)) {
      return;
    }
    _child = c;
    if (old != null) {
      drop(old);
    }
    if (c != null) {
      adopt(c);
    }
  }

  @override
  void visitChildren(void Function(RenderObject child) visit) {
    final c = _child;
    if (c != null) {
      visit(c);
    }
  }

  /// Defers to the child.
  @override
  HitTestBehavior get hitTestBehavior => HitTestBehavior.deferToChild;

  @override
  bool hitTestChildren(HitTestResult result, int x, int y) {
    final c = _child;
    if (c == null) {
      return false;
    }
    final at = c.parentData;
    return c.hitTest(result, x - at.dx, y - at.dy);
  }
}

// the kinds of intrinsic size, as RenderObject caches them
const _minWidth = 0;
const _maxWidth = 1;
const _minHeight = 2;
const _maxHeight = 3;

// the bits of RenderObject._flags
const _fNeedsLayout = 1;
const int _fRelayoutBoundary = 1 << 1;
const int _fQueued = 1 << 2;
const int _fMayKeepPaint = 1 << 3;
const int _fPaintedWhenCutOff = 1 << 4;
const int _fRepaintedWhole = 1 << 5;
const int _fCheckedBeforePaint = 1 << 6;
const int _fLaidOut = 1 << 7;
const int _fUPartial = 1 << 8;
// two bits: none, false, true (RenderObject._uAlike)
const _alikeShift = 9;
// two bits: _shownNot, _shownUntilLayout or _shownUntilPaint
const _errorShift = 11;
// a bit a kind of intrinsic size, from _intrinsicsShift
const _intrinsicsShift = 13;
const _intrinsicsKinds = 15;

// the keepers' cap of an object that has not grown it
const _keepersCapStart = 16;

// what a render object seldom has, kept apart from it until it does
// (RenderObject._cold): about 100 bytes on each object that never does
class _RenderCold {
  String? error;
  int keepersCap = _keepersCapStart;
  Uint32List? underlay;
  var uox = 0;
  var uoy = 0;
  var uw = 0;
  var uh = 0;
}

// until when a render object shows the error it threw in its place
const _shownNot = 0;
// until it lays out without throwing
const _shownUntilLayout = 1;
// until it is marked for paint, or laid out again
const _shownUntilPaint = 2;

// what a render object is to repaint of itself (RenderObject._paintMarks):
// the rows it covers in its boundary; all of it, a boundary or the root
const _markedBelow = 1;
const _markedWhole = 2;

/// What a render object was doing when it threw ([PipelineOwner.onError]).
enum RenderPhase {
  /// [RenderObject.performLayout].
  layout,

  /// [RenderObject.paint], or what a parent paints over a child
  /// ([RenderObject.paintsOver], [RenderObject.paintOver]).
  paint,
}

/// What a hit test does with a render object in whose bounds the cell is
/// ([RenderObject.hitTest]).
enum HitTestBehavior {
  /// It is hit only where a child of it is.
  deferToChild,

  /// It is hit anywhere in its bounds: what it covers is not tested.
  opaque,

  /// It is added anywhere in its bounds, but hit only where a child of it
  /// is: what it covers is tested too, unless that child was hit.
  translucent,
}

/// The render objects at a cell, as a hit test finds them
/// ([PipelineOwner.hitTest]), each with the cell in its own coordinates:
/// an object after those hit inside it, so that a path reads from the
/// deepest object up to the root; one that lets what it covers be hit
/// ([HitTestBehavior.translucent]) before what is hit under it.
///
/// Kept and reused between events: [reset] empties it and keeps its
/// storage, which grows only for more objects than it has held so far
/// ([capacity]), so a hit test allocates nothing once warmed up.
final class HitTestResult {
  /// An empty result with room for [capacity] objects, 16 unless given,
  /// before it grows.
  HitTestResult({int capacity = 16})
    : assert(capacity > 0, 'room for 1 object or more'),
      _targets = List.filled(capacity, null),
      _xs = Int32List(capacity),
      _ys = Int32List(capacity);

  List<RenderObject?> _targets;
  Int32List _xs;
  Int32List _ys;
  var _length = 0;

  /// The objects hit.
  int get length => _length;

  /// Whether no object was hit.
  bool get isEmpty => _length == 0;

  /// The objects it holds before it grows.
  int get capacity => _targets.length;

  /// The object hit [i]th, from 0: the deepest first.
  RenderObject operator [](int i) {
    RangeError.checkValidIndex(i, this, 'i', _length);
    return _targets[i]!;
  }

  /// The column of the cell in the coordinates of object [i].
  int xAt(int i) {
    RangeError.checkValidIndex(i, this, 'i', _length);
    return _xs[i];
  }

  /// The row of the cell in the coordinates of object [i].
  int yAt(int i) {
    RangeError.checkValidIndex(i, this, 'i', _length);
    return _ys[i];
  }

  /// Adds [target], hit at [x], [y] of its own, after the objects added
  /// before it.
  void add(RenderObject target, int x, int y) {
    final n = _length;
    if (n == _targets.length) {
      _grow();
    }
    _targets[n] = target;
    _xs[n] = x;
    _ys[n] = y;
    _length = n + 1;
  }

  /// Empties it for the next hit test; it keeps its storage, and lets go
  /// of the objects it held.
  void reset() {
    for (var i = 0; i < _length; i++) {
      _targets[i] = null;
    }
    _length = 0;
  }

  /// Doubles the storage.
  void _grow() {
    final n = 2 * _targets.length;
    _targets = List<RenderObject?>.filled(n, null)
      ..setRange(0, _length, _targets);
    _xs = Int32List(n)..setRange(0, _length, _xs);
    _ys = Int32List(n)..setRange(0, _length, _ys);
  }
}

/// A render object of the tree a [PipelineOwner] lays out and paints.
///
/// A subclass sets its [width] and [height] within the constraints it is
/// given in [performLayout], laying out its children there first
/// ([layout]) and placing each by its [parentData]; and draws itself in
/// [paint], at the canvas origin and clipped to its bounds, its children
/// with [paintChild]. A change to what it shows marks it: [markNeedsLayout]
/// for one that may change its size or its children's, [markNeedsPaint]
/// for one that only changes how it looks. An object with children mixes
/// in [RenderObjectWithChildMixin] or [ContainerRenderObjectMixin], which
/// keep them, visit them and hit test them.
///
/// A label as wide as its text, one row tall:
///
/// ```dart
/// final class RenderLabel extends RenderObject {
///   RenderLabel(this._label, this.pen);
///
///   final int pen;
///   String _label;
///   set label(String l) {
///     _label = l;
///     markNeedsLayout();
///   }
///
///   @override
///   void performLayout(BoxConstraints c) {
///     width = c.constrainWidth(_label.length);
///     height = c.constrainHeight(1);
///   }
///
///   @override
///   void paint(PaintContext ctx) => ctx.canvas.text(0, 0, _label, pen);
/// }
/// ```
///
/// An exception its [performLayout] or [paint] throws stays in it: the
/// object shows the error's message in white on red in its place, clipped
/// to its bounds, and the owner reports it ([PipelineOwner.onError]). After
/// a layout that threw, the object is as big as the message within its
/// constraints, and shows it until it lays out without throwing; after a
/// paint that threw, until it is marked for paint ([markNeedsPaint]) or
/// laid out again, which paints it again.
abstract class RenderObject {
  /// An object with no parent, no owner and no size yet, for a subclass
  /// to construct.
  RenderObject();

  RenderObject? _parent;

  /// The object this one is a child of; set by the parent ([adopt],
  /// [drop]).
  RenderObject? get parent => _parent;
  set parent(RenderObject? p) {
    final was = _parent;
    if (identical(p, was)) {
      return;
    }
    final n = _cutOffPainters;
    final wholes = _wholesBelow;
    if (n != 0 || wholes != 0) {
      for (var o = was; o != null; o = o._parent) {
        o
          .._cutOffPainters -= n
          .._wholesBelow -= wholes;
      }
    }
    _parent = p;
    if (p != null) {
      if (n != 0 || wholes != 0) {
        for (RenderObject? o = p; o != null; o = o._parent) {
          o
            .._cutOffPainters += n
            .._wholesBelow += wholes;
        }
      }
      if (_mayKeepPaint) {
        _listIn(p);
        p._keepsPaint();
      }
    }
  }

  /// The pipeline this object is attached to ([attach]); null while it is
  /// detached, when nothing in it is laid out or painted.
  PipelineOwner? owner;

  // a record of the tree itself, a warning unless [level] says another, to
  // where its owner routes them (PipelineOwner.onObjectLog, else onLog), and
  // to log() where it routes none
  void _warn(
    String message, {
    LogLevel level = LogLevel.warning,
    Object? error,
  }) {
    final record = LogRecord(DateTime.now(), level, message, error: error);
    final withSource = owner?.onObjectLog;
    if (withSource != null) {
      withSource(this, record);
      return;
    }
    final route = owner?.onLog;
    if (route == null) {
      log(message, level: level);
    } else {
      route(record);
    }
  }

  /// What the parent keeps on this object: its offset and whatever else
  /// the parent's layout needs. Set up by the parent when it adopts this
  /// object ([setupParentData]) and filled in by the parent's layout.
  var parentData = ParentData();

  /// How many columns this object takes, set by its [performLayout] within
  /// the constraints it was given.
  ///
  /// In debug mode, a read of it by the parent in the parent's own
  /// [performLayout] asserts when the parent laid this object out without
  /// `parentUsesSize` (see [layout]): the object is then a relayout
  /// boundary, and the parent's layout goes stale when it resizes.
  int get width {
    assert(_debugParentMayReadSize('width'), 'unreachable: asserts itself');
    return _sizeW;
  }

  set width(int v) => _sizeW = v;

  /// How many rows this object takes, set by its [performLayout] within
  /// the constraints it was given. Checked in debug mode like [width].
  int get height {
    assert(_debugParentMayReadSize('height'), 'unreachable: asserts itself');
    return _sizeH;
  }

  set height(int v) => _sizeH = v;

  var _sizeW = 0;
  var _sizeH = 0;

  // debug only: throws when the parent reads this object's size in its own
  // performLayout, after laying it out without parentUsesSize (the
  // sizeNotUsed flag of _debugStates; a tight constraint or sizedByParent
  // also make a boundary, but one whose size can't change within the
  // constraints, so they don't set it). "The parent in its own
  // performLayout" is _debugInLayout, the innermost object in layout, being
  // the parent: so a sibling or another non-parent reading a boundary
  // child's size during the parent's layout is not flagged, nor is a read
  // while a deeper object (a child laid out by the parent) is the innermost.
  bool _debugParentMayReadSize(String which) {
    final p = parent;
    // the object in its own performLayout now is the parent: a static test,
    // as every read of a size during a layout comes here
    if (p == null ||
        !identical(p, _debugInLayout) ||
        !(_debugStates[this]?.sizeNotUsed ?? false)) {
      return true;
    }
    throw AssertionError(
      '${p.runtimeType} read the $which of $this in its performLayout, but '
      'laid it out without parentUsesSize: it is a relayout boundary, so '
      'the parent is not laid out again when its $which changes. Pass '
      'parentUsesSize: true to layout() for a child whose size is read.',
    );
  }

  BoxConstraints? _constraints;

  // the flags of this object, one bit each (_f*) and the small counters
  // (_uAlike, _errorShown, _intrinsicsCached) in bit fields, in one word
  // where each was a field of 8 bytes. Read through the accessors below,
  // which the pipeline's files use as fields.
  int _flags = _fNeedsLayout;

  bool get _needsLayout => (_flags & _fNeedsLayout) != 0;
  set _needsLayout(bool on) => _setFlag(_fNeedsLayout, on);

  @pragma('vm:prefer-inline')
  void _setFlag(int bit, bool on) {
    _flags = on ? _flags | bit : _flags & ~bit;
  }

  // what its layout or paint rarely needs, made on first use: the message
  // of an error, the keepers' cap past 16, the styles kept under it
  _RenderCold? _cold;
  _RenderCold get _coldMade => _cold ??= _RenderCold();

  // debug only, kept apart from the object so that a release build has no
  // field for them on every render object; only reached from asserts. One
  // Expando holds one mutable state per object, made on the first write and
  // edited in place after (an Expando entry per flag, written and removed on
  // every layout and paint, made asserts-on frames 70 % slower). Laying out:
  // this object is in its own performLayout, where a mark on it would be
  // cleared by the layout. Painting: it is in its own paint, and whether it
  // marked itself there (selfMarked); and how many paints in a row did
  // (selfMarkRun). One mark settles something on purpose (a child moved a
  // frame late); a paint that marks every time repaints on every frame.
  // SizeNotUsed: the last layout call was made without parentUsesSize.
  static final _debugStates = Expando<_DebugState>('render object debug state');

  // the object whose performLayout runs now, innermost: null outside a
  // layout, and in a layout callback (where the object is not "in its
  // layout" for a read of a child's size, see _debugParentMayReadSize)
  static RenderObject? _debugInLayout;

  _DebugState get _debugState => _debugStates[this] ??= _DebugState();

  // the reads outside the hot paths, which hold the state in a local
  bool get _debugLayingOut => _debugStates[this]?.layingOut ?? false;
  // lifts and restores the flag around a callback of this object's layout
  // (the hot paths hold the state, and the static, themselves)
  set _debugLayingOut(bool v) {
    _debugState.layingOut = v;
    if (v) {
      _debugInLayout = this;
    } else if (identical(_debugInLayout, this)) {
      _debugInLayout = null;
    }
  }

  bool get _debugPainting => _debugStates[this]?.painting ?? false;

  // laid out last so that its size can't change the parent's layout: a
  // layout mark stops here, and this subtree is laid out on its own
  bool get _relayoutBoundary => (_flags & _fRelayoutBoundary) != 0;
  set _relayoutBoundary(bool on) => _setFlag(_fRelayoutBoundary, on);

  // the owner's paint bookkeeping: queued for the next flushPaint, and the
  // flushPaint generation that last painted this object
  bool get _queued => (_flags & _fQueued) != 0;
  set _queued(bool on) => _setFlag(_fQueued, on);
  var _paintedIn = 0;

  // what is to be repainted of it on the next flushPaint: marked below its
  // boundary, so its rows are (_markedBelow); a boundary or the root, all
  // of it (_markedWhole)
  var _paintMarks = 0;

  // while a flushPaint resolves what its boundaries repaint: the flush
  // that has this boundary in its list (its _paintGen), and its place there
  var _slotIn = 0;
  var _slot = 0;

  // this object or one inside it painted since it was last told to forget
  // what it painted (_forgetPaint): set on an object, it is set on all
  // above it, and the object is in its parent's _keepers
  bool get _mayKeepPaint => (_flags & _fMayKeepPaint) != 0;
  set _mayKeepPaint(bool on) => _setFlag(_fMayKeepPaint, on);

  // the children that may keep paint, for _forgetPaint and _forgetCut to
  // visit in place of all of them: each child that painted since this
  // object last forgot, listed once while it says it is listed here
  // (_listedIn); an entry of a child dropped since, or the second of one
  // moved away and back, is passed over. _listIn drops those when the list
  // grows to _keepersCap, then at twice what it kept.
  List<RenderObject>? _keepers;
  int get _keepersCap => _cold?.keepersCap ?? _keepersCapStart;
  set _keepersCap(int v) {
    if (v != _keepersCapStart || _cold != null) {
      _coldMade.keepersCap = v;
    }
  }

  RenderObject? _listedIn;

  // the objects in this subtree, this one included, painted however they
  // are cut off (paintedWhenCutOff)
  var _cutOffPainters = 0;
  bool get _paintedWhenCutOff => (_flags & _fPaintedWhenCutOff) != 0;
  set _paintedWhenCutOff(bool on) => _setFlag(_fPaintedWhenCutOff, on);

  // the objects in this subtree, this one included, repainted whole with
  // their boundaries (repaintedWhole)
  var _wholesBelow = 0;

  /// Whether this object is painted even where the clip of its parent
  /// leaves none of it, and so are the objects above it: its paint does
  /// more than paint its cells (it shows the terminal's cursor, or hides
  /// it), which has to happen however it is cut off. Its cells are not
  /// painted then: the clip it paints in is empty. Off by default: a child
  /// the clip leaves no cell of is not painted, nor anything inside it
  /// ([paintChild]).
  bool get paintedWhenCutOff => _paintedWhenCutOff;
  set paintedWhenCutOff(bool on) {
    if (on == _paintedWhenCutOff) {
      return;
    }
    _paintedWhenCutOff = on;
    final d = on ? 1 : -1;
    for (RenderObject? o = this; o != null; o = o._parent) {
      o._cutOffPainters += d;
    }
  }

  bool get _repaintedWhole => (_flags & _fRepaintedWhole) != 0;
  set _repaintedWhole(bool on) => _setFlag(_fRepaintedWhole, on);

  /// Whether all of this object is repainted whenever a repaint boundary
  /// it is in repaints any of its rows: what it paints depends on more
  /// than itself and what is inside it (where another object is now), so
  /// a change elsewhere in the boundary may change it without marking it.
  /// Off by default: a boundary repaints only the rows of the objects
  /// marked for paint in it ([markNeedsPaint]).
  bool get repaintedWhole => _repaintedWhole;
  set repaintedWhole(bool on) {
    if (on == _repaintedWhole) {
      return;
    }
    _repaintedWhole = on;
    final d = on ? 1 : -1;
    for (RenderObject? o = this; o != null; o = o._parent) {
      o._wholesBelow += d;
    }
  }

  /// Which of its rows this object, [repaintedWhole], has repainted with a
  /// repaint boundary it is in that repaints any rows: [rows] holds 0 and
  /// its height when asked, and is left holding the first of them, in its
  /// own coordinates, and the row after the last; none when the first is
  /// not before the other. All of them unless it says otherwise: one that
  /// paints by where other objects are may answer the rows it showed in
  /// last joined with those it shows in now, and none when they are the
  /// same. Asked as a flushPaint settles the rows its boundaries repaint,
  /// after layout and before anything is painted, once for each boundary
  /// around it that repaints any rows: the same answer every time in one
  /// flush.
  void wholeRows(Int32List rows) {}

  bool get _checkedBeforePaint => (_flags & _fCheckedBeforePaint) != 0;
  set _checkedBeforePaint(bool on) => _setFlag(_fCheckedBeforePaint, on);

  /// Whether [beforePaint] is called while this object is attached. Off by
  /// default.
  bool get checkedBeforePaint => _checkedBeforePaint;
  set checkedBeforePaint(bool on) {
    if (on == _checkedBeforePaint) {
      return;
    }
    _checkedBeforePaint = on;
    final o = owner;
    if (o != null) {
      if (on) {
        o._checkedBeforePaint.add(this);
      } else {
        o._checkedBeforePaint.remove(this);
      }
    }
  }

  /// Called, while this object is [checkedBeforePaint], by each
  /// [PipelineOwner.flushPaint] that has anything to paint: after layout,
  /// before the flush settles the rows its boundaries repaint. What it marks
  /// for paint here ([markNeedsPaint]) that flush paints. One that paints by
  /// where other objects are, which may move in another repaint boundary
  /// without marking it, marks itself here when they moved: in the same
  /// frame. What it throws, it shows, marked for paint.
  void beforePaint() {}

  /// Notes that this object paints: it, and the objects above it, may keep
  /// something of it until they are told to forget it.
  void _keepsPaint() {
    for (RenderObject? o = this; o != null && !o._mayKeepPaint;) {
      o._mayKeepPaint = true;
      final p = o._parent;
      if (p != null) {
        o._listIn(p);
      }
      o = p;
    }
  }

  /// Lists this object, which may keep paint, among the children of [p],
  /// its parent, that do ([_keepers]), unless it is listed there.
  void _listIn(RenderObject p) {
    if (identical(_listedIn, p)) {
      return;
    }
    final list = p._keepers ??= [];
    if (list.length >= p._keepersCap) {
      var live = 0;
      for (var i = 0; i < list.length; i++) {
        final c = list[i];
        if (identical(c._listedIn, p) && identical(c._parent, p)) {
          // the first of its entries; the next ones are dropped
          c._listedIn = null;
          list[live++] = c;
        } else if (identical(c._listedIn, p)) {
          c._listedIn = null;
        }
      }
      list.length = live;
      for (var i = 0; i < live; i++) {
        list[i]._listedIn = p;
      }
      p._keepersCap = live < 8 ? _keepersCapStart : 2 * live;
    }
    _listedIn = p;
    list.add(this);
  }

  // laid out since the relayout highlight last looked
  // (PipelineOwner.debugRelayoutHighlight)
  bool get _laidOut => (_flags & _fLaidOut) != 0;
  set _laidOut(bool on) => _setFlag(_fLaidOut, on);

  // the last answer of each kind of intrinsic size: the argument at
  // [2 * kind], the answer at [2 * kind + 1]; bit `kind` of
  // _intrinsicsCached says the pair holds
  Int64List? _intrinsics;
  int get _intrinsicsCached => (_flags >> _intrinsicsShift) & _intrinsicsKinds;
  set _intrinsicsCached(int kinds) {
    _flags =
        (_flags & ~(_intrinsicsKinds << _intrinsicsShift)) |
        kinds << _intrinsicsShift;
  }

  // the message of what its layout or paint threw last, until it paints
  // without throwing: the same error again is not reported again; and until
  // when it shows it in its place (_shownNot, _shownUntilLayout or
  // _shownUntilPaint)
  String? get _error => _cold?.error;
  set _error(String? message) {
    if (message != null || _cold != null) {
      _coldMade.error = message;
    }
  }

  int get _errorShown => (_flags >> _errorShift) & 3;
  set _errorShown(int v) {
    _flags = (_flags & ~(3 << _errorShift)) | v << _errorShift;
  }

  /// Whether this object is a repaint boundary, repainted on its own over
  /// what it painted before when something inside it is marked
  /// ([markNeedsPaint]); false by default.
  ///
  /// A boundary paints every cell of its bounds with an opaque background:
  /// a translucent one would blend with itself on every repaint, not with
  /// what is under it.
  bool get isRepaintBoundary => false;

  /// Whether the children of this object may paint over each other's
  /// cells (a stack): a place repainted on its own inside one then takes
  /// all of this object across, as a wide glyph of a child under or over
  /// it may lie across its sides. True unless known otherwise: an object
  /// of one child, a flex.
  bool get _childrenMayOverlap => this is! RenderObjectWithChildMixin;

  /// Whether this repaint boundary paints over what is under it, with no
  /// background of its own: a field, a gauge over a dialog, a selected
  /// row, a gradient; false by default.
  ///
  /// A boundary repaints on its own over what it painted before, so one
  /// without a background would keep its old cells' colors. One that
  /// keeps an underlay has the owner keep the styles of the cells under it
  /// as its parent leaves them, each time the parent paints it, and put
  /// back those of the rows it repaints before it repaints them on its
  /// own: it paints over what is there. A cell its parent has not painted
  /// since the boundary moved or was resized is not put back; moved by a
  /// scroll that moves its cells ([Surface.scrollRect], a
  /// [RenderViewport]'s, a [RenderList]'s), what it keeps moves with
  /// them.
  ///
  /// Put back by the owner ([putsUnderlayBack]), it is for a boundary
  /// that paints every cell of the rows it repaints on its own; one that
  /// keeps cells and moves them, a text area, puts it back itself under
  /// the cells it paints ([putUnderlayBack]), and moves rows only where
  /// they have the same underlay ([underlayRowsAlike]). It costs a copy of
  /// its rows' styles each time its parent paints it, and of those it
  /// repaints each time it repaints alone, and a pen over what is under
  /// each cell rather than one that covers it.
  bool get keepsUnderlay => false;

  /// Whether the owner puts back the underlay of the rows this boundary
  /// repaints on its own, before it repaints them ([keepsUnderlay]); true
  /// by default. False for one that keeps cells it does not repaint,
  /// which puts it back itself ([putUnderlayBack]).
  bool get putsUnderlayBack => true;

  /// Puts back the styles of the cells under this boundary
  /// ([keepsUnderlay]) in its rectangle at [x], [y] of [w] × [h] cells
  /// (in its own coordinates, within the clip of [canvas]): what it then
  /// paints there is over what its parent left. A cell its parent has not
  /// painted since it moved is left as it is. For a boundary that puts
  /// it back itself ([putsUnderlayBack] false), before it paints the cells.
  void putUnderlayBack(Canvas canvas, int x, int y, int w, int h) {
    canvas
      ..save()
      ..clipRect(x, y, w, h);
    _restoreUnderlay(canvas);
    canvas.restore();
  }

  /// Whether every row of the underlay of this boundary is the same
  /// ([keepsUnderlay]): rows of it moved up or down on the surface then
  /// show over what is under their new place; false where its parent has
  /// not painted all of it since it moved, or keeps none.
  bool get underlayRowsAlike {
    final u = _underlay;
    if (u == null || _uPartial) {
      return false;
    }
    final known = _uAlike;
    if (known != null) {
      return known;
    }
    final w = _uw;
    for (var y = 1; y < _uh; y++) {
      for (var x = 0; x < w; x++) {
        if (u[y * w + x] != u[x]) {
          return _uAlike = false;
        }
      }
    }
    return _uAlike = true;
  }

  // underlayRowsAlike, worked out once a capture; null until asked
  bool? get _uAlike => switch ((_flags >> _alikeShift) & 3) {
    0 => null,
    1 => false,
    _ => true,
  };
  set _uAlike(bool? v) {
    _flags =
        (_flags & ~(3 << _alikeShift)) |
        (v == null
                ? 0
                : v
                ? 2
                : 1) <<
            _alikeShift;
  }

  // the styles under it, a cell a word over its whole rectangle at
  // (_uox, _uoy); _unknown where its parent has not painted since it moved
  Uint32List? get _underlay => _cold?.underlay;
  set _underlay(Uint32List? v) {
    if (v != null || _cold != null) {
      _coldMade.underlay = v;
    }
  }

  int get _uox => _cold?.uox ?? 0;
  set _uox(int v) {
    if (v != 0 || _cold != null) {
      _coldMade.uox = v;
    }
  }

  int get _uoy => _cold?.uoy ?? 0;
  set _uoy(int v) {
    if (v != 0 || _cold != null) {
      _coldMade.uoy = v;
    }
  }

  int get _uw => _cold?.uw ?? 0;
  set _uw(int v) {
    if (v != 0 || _cold != null) {
      _coldMade.uw = v;
    }
  }

  int get _uh => _cold?.uh ?? 0;
  set _uh(int v) {
    if (v != 0 || _cold != null) {
      _coldMade.uh = v;
    }
  }

  // whether a cell of it is still _unknown: put back cell by cell then,
  // row by row once its parent has painted all of it
  bool get _uPartial => (_flags & _fUPartial) != 0;
  set _uPartial(bool on) => _setFlag(_fUPartial, on);

  static const _unknown = 0xFFFFFFFF;

  void _keepUnderlay(Canvas canvas) {
    final ox = canvas.originX;
    final oy = canvas.originY;
    final w = _sizeW;
    final h = _sizeH;
    if (w <= 0 || h <= 0) {
      return;
    }
    var u = _underlay;
    if (u == null) {
      owner?._underlays.add(this);
    }
    // each time: the surface it is painted on may be another since
    owner?._keepUnderlaysOn(canvas.surface);
    if (u == null || ox != _uox || oy != _uoy || w != _uw || h != _uh) {
      u = _underlay = Uint32List(w * h)..fillRange(0, w * h, _unknown);
      _uPartial = true;
      _uox = ox;
      _uoy = oy;
      _uw = w;
      _uh = h;
    }
    final x0 = canvas.clipLeft;
    final y0 = canvas.clipTop;
    final x1 = canvas.clipRight;
    final y1 = canvas.clipBottom;
    if (x0 >= x1) {
      return;
    }
    final styles = canvas.surface.words;
    final stride = canvas.surface.width;
    for (var y = y0; y < y1; y++) {
      final at = (y - oy) * w + (x0 - ox);
      copyStylesOutW(styles, y * stride + x0, u, at, x1 - x0);
    }
    _uAlike = null;
    if (_uPartial && x0 == ox && y0 == oy && x1 == ox + w && y1 == oy + h) {
      _uPartial = false;
    }
  }

  /// Moves what the boundaries inside [scroller] keep under them as
  /// [scroller] moved the cells of the rectangle [x0]..[x1], [y0]..[y1]
  /// [shift] rows up (down where below 0) with the surface's scrollRect:
  /// the cells under them went with them, kept rather than painted again.
  /// One wider than the rectangle (a field in a row that scrolls
  /// sideways) moves too: [scroller] clips what is inside it to the
  /// rectangle, so its columns out of it keep nothing put back there.
  static void _shiftUnderlays(
    RenderObject scroller,
    int x0,
    int x1,
    int y0,
    int y1,
    int shift,
  ) {
    final list = scroller.owner?._underlays;
    if (list == null || list.isEmpty) {
      return;
    }
    for (var i = 0; i < list.length; i++) {
      final b = list[i];
      if (b._uox + b._uw <= x0 || b._uox >= x1) {
        continue;
      }
      if (b._uoy + b._uh <= y0 || b._uoy >= y1) {
        continue;
      }
      var p = b.parent;
      while (p != null && !identical(p, scroller)) {
        p = p.parent;
      }
      if (p != null) {
        b._uoy -= shift;
      }
    }
  }

  void _restoreUnderlay(Canvas canvas) {
    final u = _underlay;
    if (u == null ||
        canvas.originX != _uox ||
        canvas.originY != _uoy ||
        _sizeW != _uw ||
        _sizeH != _uh) {
      return;
    }
    final x0 = canvas.clipLeft;
    final y0 = canvas.clipTop;
    final x1 = canvas.clipRight;
    final y1 = canvas.clipBottom;
    if (x0 >= x1) {
      return;
    }
    final w = _uw;
    final styles = canvas.surface.words;
    final stride = canvas.surface.width;
    if (!_uPartial) {
      for (var y = y0; y < y1; y++) {
        final at = (y - _uoy) * w + (x0 - _uox);
        copyStylesInW(styles, y * stride + x0, u, at, x1 - x0);
      }
      return;
    }
    for (var y = y0; y < y1; y++) {
      final at = (y - _uoy) * w + (x0 - _uox);
      final to = y * stride + x0;
      for (var i = 0; i < x1 - x0; i++) {
        final st = u[at + i];
        if (st != _unknown) {
          styles.setS(to + i, st);
        }
      }
    }
  }

  /// Whether this object's size depends on its constraints alone; false by
  /// default. Whatever changes inside it, its parent sees the same size,
  /// so the object is a relayout boundary. Read in [layout] once
  /// [constraints] are the new ones, so it may depend on them.
  bool get sizedByParent => false;

  /// Calls [visit] with each child of this object, in paint order; none by
  /// default. An object with children overrides it, which the pipeline
  /// walks the tree by ([attach], [detach], [describe]).
  void visitChildren(void Function(RenderObject child) visit) {}

  /// Gives [child], about to be adopted, the kind of [parentData] this
  /// object's layout keeps on it. A container that keeps more than the
  /// offset replaces data of any other kind.
  void setupParentData(RenderObject child) {}

  /// Makes [child], which has no parent, a child of this object: gives it
  /// [parentData] ([setupParentData]), attaches it to this object's owner,
  /// if any, and lays this object out again. The parent's own list of
  /// children holds it too ([RenderObjectWithChildMixin.child],
  /// [ContainerRenderObjectMixin.insert]).
  void adopt(RenderObject child) {
    setupParentData(child);
    child.parent = this;
    if (owner != null) {
      child.attach(owner!);
    }
    _markNeedsLayout();
  }

  /// Removes [child] from this object (the parent's own list of children
  /// must no longer hold it): it is detached from the pipeline, and this
  /// object is laid out and repainted without it.
  void drop(RenderObject child) {
    child
      ..parent = null
      ..detach();
    _markNeedsLayout();
  }

  /// Joins the pipeline of [o], with everything inside it: the owner lays
  /// out and paints what is marked in it. A relayout boundary marked while
  /// detached is laid out on the next frame, and the intrinsic sizes
  /// worked out before are forgotten, since [o] measures text with its own
  /// segmenter. The parent attaches what it adopts ([adopt]), and the
  /// owner its root ([PipelineOwner.root]).
  void attach(PipelineOwner o) {
    if (_checkedBeforePaint && !identical(owner, o)) {
      owner?._checkedBeforePaint.remove(this);
      o._checkedBeforePaint.add(this);
    }
    owner = o;
    // text is measured with the new owner's segmenter
    _intrinsicsCached = 0;
    // a boundary marked while detached reached no owner: an ancestor laid
    // out with the same constraints wouldn't lay it out
    if (_needsLayout && _relayoutBoundary) {
      o._addLayoutRoot(this);
    }
    // the owner handed down in a static, not in a closure, which makes a
    // closure and a context at each object
    final outer = _attaching;
    _attaching = o;
    try {
      visitChildren(_attachChild);
    } finally {
      _attaching = outer;
    }
  }

  /// The owner [attach] attaches the children it visits to.
  static PipelineOwner? _attaching;

  static void _attachChild(RenderObject c) => c.attach(_attaching!);

  /// Leaves the pipeline: nothing in this subtree is painted until it is
  /// attached again.
  void detach() {
    final o = owner;
    if (_queued) {
      o?._dirty.remove(this);
      _queued = false;
    }
    if (_checkedBeforePaint) {
      o?._checkedBeforePaint.remove(this);
    }
    if (_underlay != null) {
      o?._underlays.remove(this);
      o?._releaseUnderlays();
      _underlay = null;
    }
    owner = null;
    visitChildren(_detachChild);
  }

  static void _detachChild(RenderObject c) => c.detach();

  /// Lays this object out on the next frame, with the ancestors whose
  /// layout uses its size: the mark climbs to the nearest relayout
  /// boundary, and the owner lays that boundary's subtree out. Forgets the
  /// intrinsic sizes worked out so far; when any was asked for, the parent
  /// is marked too, boundary or not, since its layout may have used them.
  void markNeedsLayout() {
    assert(
      !_debugLayingOut,
      '$this marked itself for layout inside its own performLayout: the mark '
      'is lost when the layout ends. Change what the layout reads before it '
      'runs (or in invokeLayoutCallback), not while it runs.',
    );
    _markNeedsLayout();
  }

  // markNeedsLayout without the check of the contract: for what an object
  // does to its own children as it lays them out (a list sorting them), which
  // the layout in progress takes into account
  void _markNeedsLayout() {
    if (_intrinsicsCached != 0) {
      _intrinsicsCached = 0;
      final p = parent;
      if (p != null) {
        _needsLayout = true;
        p._markNeedsLayout();
        return;
      }
    }
    if (_needsLayout) {
      return;
    }
    _needsLayout = true;
    final p = parent;
    if (p != null && !_relayoutBoundary) {
      p.markNeedsLayout();
    } else {
      owner?._addLayoutRoot(this);
    }
  }

  /// Repaints this object on the next frame, with the nearest repaint
  /// boundary at or above it; a boundary above it forgets what it painted
  /// before ([invalidatePaintCache]). Of that boundary only the rows this
  /// object covers then are repainted, all of them across: what its
  /// ancestors paint there, then what is inside them there, in order. A
  /// boundary marked itself repaints all of it.
  void markNeedsPaint() {
    assert(() {
      if (_debugPainting) {
        _debugState.selfMarked = true;
      }
      return true;
    }(), 'notes a mark made in paint');
    if (_errorShown == _shownUntilPaint) {
      // its paint is tried again
      _errorShown = _shownNot;
    }
    var b = this;
    while (!b.isRepaintBoundary && b.parent != null) {
      b = b.parent!;
    }
    final o = owner;
    if (identical(b, this)) {
      _paintMarks |= _markedWhole;
    } else {
      b.invalidatePaintCache();
      if (o != null &&
          (b._paintMarks & _markedWhole) == 0 &&
          (_paintMarks & _markedBelow) == 0) {
        if (o._paintFlushing && b._queued) {
          // the flush under way, or the next one, paints it: the rows this
          // flush repaints are settled, so all of it
          b._paintMarks |= _markedWhole;
        } else {
          _paintMarks |= _markedBelow;
          o._markBelow(this);
        }
      }
    }
    o?._addDirty(b);
  }

  /// Lays this object out within [c]. A parent whose layout reads this
  /// object's size passes [parentUsesSize]. Otherwise, or when [c] is tight
  /// or the object is [sizedByParent], its size can't change the parent's
  /// layout: the object is a *relayout boundary*, where [markNeedsLayout]
  /// inside it stops.
  void layout(BoxConstraints c, {bool parentUsesSize = false}) {
    final same = !_needsLayout && c == _constraints;
    // before the boundary, which an object sized by its parent only within
    // some constraints reads them for
    _constraints = c;
    // decided by every call, even one that has nothing to lay out
    _relayoutBoundary =
        !parentUsesSize || c.isTight || sizedByParent || parent == null;
    assert(() {
      final notUsed =
          _relayoutBoundary &&
          !parentUsesSize &&
          !(c.isTight || sizedByParent || parent == null);
      _debugState.sizeNotUsed = notUsed;
      return true;
    }(), 'records the layout call');
    if (same) {
      return;
    }
    _layOut(c);
    _needsLayout = false;
    // children may have moved, resized or been replaced: what was painted
    // before can't be trusted
    markNeedsPaint();
  }

  /// Lays this relayout boundary out again within the constraints its
  /// parent gave it last.
  void _relayout() {
    final w = _sizeW;
    final h = _sizeH;
    _layOut(_constraints!);
    _needsLayout = false;
    markNeedsPaint();
    // a size the parent doesn't use may still change: the cells this
    // object no longer covers are the parent's to repaint
    if ((_sizeW != w || _sizeH != h) && parent != null) {
      parent!.markNeedsPaint();
    }
  }

  /// Sets [width] and [height] within [c], laying out and placing the
  /// children first; [layout] calls it, when the constraints are new or
  /// the object was marked ([markNeedsLayout]).
  ///
  /// A child is laid out with [layout], `parentUsesSize: true` when the
  /// size it comes out at decides this object's layout, and placed by its
  /// [ParentData.dx] and [ParentData.dy]. An object that is
  /// [sizedByParent] takes its size from [c] alone. What this throws, the
  /// object shows in its place (see [RenderObject]).
  void performLayout(BoxConstraints c);

  /// Runs [callback] in this object's [performLayout], before it lays its
  /// children out: the callback may adopt, replace and drop children of
  /// this object and of those below it (a widget layer builds them there).
  /// The marks that makes stop at this object, which is being laid out, or
  /// at relayout boundaries, which the owner lays out after it in the same
  /// flush ([PipelineOwner.flushLayout]): what changed is laid out before
  /// anything is painted. When an intrinsic size this object
  /// answered before comes out different afterwards, its parent may have
  /// laid it out by the old one: the parent is laid out again on the next
  /// frame, or the object itself when it is the root (whose owner's frame
  /// may size an inline region by it).
  void invokeLayoutCallback(void Function() callback) {
    final asked = _intrinsicsCached;
    // forgotten, so that marks from below stop here
    _intrinsicsCached = 0;
    _needsLayout = true;
    var outer = false;
    RenderObject? outerNow;
    _DebugState? st;
    assert(() {
      st = _debugState;
      outer = st!.layingOut;
      st!.layingOut = false;
      outerNow = _debugInLayout;
      _debugInLayout = null;
      return true;
    }(), 'sets the layout flag');
    callback();
    assert(() {
      _debugInLayout = outerNow;
      st!.layingOut = outer;
      return true;
    }(), 'restores the layout flag');
    if (asked != 0 && _intrinsicsChanged(asked)) {
      final asker = parent ?? this;
      final o = owner;
      if (o != null && o._flushing) {
        o._relayoutNext.add(asker);
      } else {
        asker.markNeedsLayout();
      }
    }
  }

  /// Whether an intrinsic size of the kinds in [kinds] (a bit per kind),
  /// worked out again at the extent it was last asked at, differs from the
  /// answer given then.
  bool _intrinsicsChanged(int kinds) {
    final cache = _intrinsics!;
    var changed = false;
    for (var kind = _minWidth; kind <= _maxHeight; kind++) {
      if ((kinds & 1 << kind) != 0) {
        final answer = cache[2 * kind + 1];
        changed |= _intrinsic(kind, cache[2 * kind]) != answer;
      }
    }
    return changed;
  }

  /// Runs [performLayout] within [c]; what it throws, this object shows.
  void _layOut(BoxConstraints c) {
    _laidOut = true;
    var outer = false;
    RenderObject? outerNow;
    _DebugState? st;
    assert(() {
      st = _debugState;
      outer = st!.layingOut;
      st!.layingOut = true;
      outerNow = _debugInLayout;
      _debugInLayout = this;
      return true;
    }(), 'sets the layout flag');
    try {
      performLayout(c);
      assert(() {
        st!.layingOut = outer;
        _debugInLayout = outerNow;
        return true;
      }(), 'restores the layout flag');
      // inside the try: a layout bug found here is this object's error box
      // on the relayout path too, not an exception out of flushLayout
      assert(
        _sizeW >= c.minWidth &&
            _sizeW <= c.maxWidth &&
            _sizeH >= c.minHeight &&
            _sizeH <= c.maxHeight,
        '$this laid out at ${_sizeW}x$_sizeH, outside its constraints $c: '
        'performLayout sets a size within them (c.constrain, '
        'c.constrainWidth, c.constrainHeight).',
      );
      assert(
        owner?.debugCheckIntrinsics != true || _intrinsicsAreSane(),
        'unreachable: the check asserts itself',
      );
    } on Object catch (error, stack) {
      assert(() {
        st!.layingOut = outer;
        _debugInLayout = outerNow;
        return true;
      }(), 'restores the layout flag');
      _layoutFailed(c, error, stack);
      return;
    }
    if (_errorShown != _shownNot) {
      _errorShown = _shownNot;
    }
  }

  /// The check of [PipelineOwner.debugCheckIntrinsics]: asserts what the
  /// contract of [computeMinIntrinsicWidth] promises, at the extents the
  /// object is laid out at and at [BoxConstraints.unbounded].
  bool _intrinsicsAreSane() {
    const unbounded = BoxConstraints.unbounded;
    final failures = <String>[];
    void check(
      String axis,
      int Function(int) min,
      int Function(int) max,
      int extent,
    ) {
      final lo = min(extent);
      final hi = max(extent);
      if (lo < 0) {
        failures.add('computeMin${axis}Intrinsic($extent) is negative: $lo');
      }
      if (hi < 0) {
        failures.add('computeMax${axis}Intrinsic($extent) is negative: $hi');
      }
      if (lo > hi) {
        failures.add(
          'computeMin${axis}Intrinsic($extent) = $lo is above '
          'computeMax${axis}Intrinsic($extent) = $hi',
        );
      }
    }

    final o = owner!.._checkingIntrinsics = true;
    try {
      for (final extent in {unbounded, _sizeH}) {
        check(
          'Width',
          computeMinIntrinsicWidth,
          computeMaxIntrinsicWidth,
          extent,
        );
      }
      for (final extent in {unbounded, _sizeW}) {
        check(
          'Height',
          computeMinIntrinsicHeight,
          computeMaxIntrinsicHeight,
          extent,
        );
      }
    } finally {
      o._checkingIntrinsics = false;
    }
    assert(
      failures.isEmpty,
      '$this has intrinsic sizes that break the contract '
      '(PipelineOwner.debugCheckIntrinsics):\n * ${failures.join('\n * ')}',
    );
    return true;
  }

  /// [performLayout] threw [error]: this object shows its message, as big
  /// as the message is within [c].
  void _layoutFailed(BoxConstraints c, Object error, StackTrace stack) {
    final message = '$error';
    _errorShown = _shownUntilLayout;
    width = c.constrainWidth(_messageWidth(this, message));
    height = c.constrainHeight(_messageLines(this, message, _sizeW).length);
    _failed(message, RenderPhase.layout, error, stack);
  }

  /// [paint], [paintsOver] or [paintOver] threw [error]: this object shows
  /// its message, and the owner paints what was being painted again, since
  /// [paint] may have left the canvas saved, moved or clipped.
  void _paintFailed(Object error, StackTrace stack) {
    _errorShown = _shownUntilPaint;
    owner?._paintThrew = true;
    _failed('$error', RenderPhase.paint, error, stack);
  }

  /// Reports [error], whose message is [message], unless it was reported
  /// last and this object has not painted without an error since. Without
  /// [PipelineOwner.onError], it is thrown when the owner's flush ends, or
  /// now outside one.
  void _failed(
    String message,
    RenderPhase phase,
    Object error,
    StackTrace stack,
  ) {
    final reported = message == _error;
    _error = message;
    final o = owner;
    if (o != null) {
      final report = o.onError;
      if (report != null) {
        if (!reported) {
          report(this, phase, error, stack);
        }
        return;
      }
      if (o._flushing) {
        o._thrown ??= (error, stack);
        return;
      }
    }
    Error.throwWithStackTrace(error, stack);
  }

  /// The narrowest this object can be at [height] without cutting its
  /// content off (for text, the widest piece no line break can split).
  /// What a parent asks before laying the object out; answered once per
  /// argument until [markNeedsLayout] (see [computeMinIntrinsicWidth]).
  int getMinIntrinsicWidth(int height) => _intrinsic(_minWidth, height);

  /// The width beyond which this object has no use for more at [height]
  /// (for text, its widest line unbroken).
  int getMaxIntrinsicWidth(int height) => _intrinsic(_maxWidth, height);

  /// The fewest rows this object can have at [width] without cutting its
  /// content off.
  int getMinIntrinsicHeight(int width) => _intrinsic(_minHeight, width);

  /// The height beyond which this object has no use for more at [width].
  int getMaxIntrinsicHeight(int width) => _intrinsic(_maxHeight, width);

  /// What [getMinIntrinsicWidth] answers, worked out without laying
  /// anything out. A container asks its children through their `get`
  /// methods, so their answers are cached too; text is measured with the
  /// owner's [PipelineOwner.segmenter], as the canvas draws it. An object
  /// asks for nothing (0) unless it overrides these.
  int computeMinIntrinsicWidth(int height) => 0;

  /// What [getMaxIntrinsicWidth] answers; see [computeMinIntrinsicWidth].
  int computeMaxIntrinsicWidth(int height) => 0;

  /// What [getMinIntrinsicHeight] answers; see [computeMinIntrinsicWidth].
  int computeMinIntrinsicHeight(int width) => 0;

  /// What [getMaxIntrinsicHeight] answers; see [computeMinIntrinsicWidth].
  int computeMaxIntrinsicHeight(int width) => 0;

  int _computeIntrinsic(int kind, int extent) => switch (kind) {
    _minWidth => computeMinIntrinsicWidth(extent),
    _maxWidth => computeMaxIntrinsicWidth(extent),
    _minHeight => computeMinIntrinsicHeight(extent),
    _ => computeMaxIntrinsicHeight(extent),
  };

  /// The intrinsic size of [kind] at [extent] on the other axis; the
  /// cached answer when the last question of that kind had the same
  /// [extent].
  int _intrinsic(int kind, int extent) {
    assert(extent >= 0, 'an intrinsic size is asked at an extent of 0 or more');
    var checking = false;
    assert(() {
      checking = owner?._checkingIntrinsics ?? false;
      return true;
    }(), 'reads the check of intrinsics');
    if (checking) {
      // the check leaves no trace: a cached answer changes what a mark
      // does (markNeedsLayout)
      return _computeIntrinsic(kind, extent);
    }
    final cache = _intrinsics ??= Int64List(8);
    final bit = 1 << kind;
    final at = 2 * kind;
    if ((_intrinsicsCached & bit) != 0 && cache[at] == extent) {
      return cache[at + 1];
    }
    final answer = _computeIntrinsic(kind, extent);
    cache[at] = extent;
    cache[at + 1] = answer;
    _intrinsicsCached |= bit;
    return answer;
  }

  /// Paints this object at the canvas origin, the canvas clipped to its
  /// bounds, and its children with [paintChild]. What this throws, the
  /// object shows in its place (see [RenderObject]).
  void paint(PaintContext ctx);

  /// Forgets what this object kept of what it painted before, to paint
  /// from that: its cells were, or will be, painted over by an ancestor,
  /// or an object inside it was marked for paint ([markNeedsPaint]).
  /// Nothing by default.
  void invalidatePaintCache() {}

  /// Paints [child] at its offset, cut off at its bounds. A child the clip
  /// leaves no cell of is not painted, nor anything inside it, unless
  /// something inside it is [paintedWhenCutOff]; one not painted keeps
  /// what it kept of its paint, since its cells are as it left them.
  void paintChild(PaintContext ctx, RenderObject child) {
    assert(
      child._constraints != null,
      '$child is painted by $this before it was laid out: lay every child '
      'out in performLayout, or it is painted 0x0.',
    );
    final at = child.parentData;
    final canvas = ctx.canvas
      ..save()
      ..translate(at.dx, at.dy)
      ..clipRect(0, 0, child.width, child.height);
    // an empty clip is (0, 0, 0, 0)
    final x0 = canvas.clipLeft;
    final x1 = canvas.clipRight;
    if (x0 < x1 || child._cutOffPainters != 0) {
      // painted from its parent, over what the parent painted in its
      // cells: it can't rely on what it painted before
      if (child.keepsUnderlay && child.isRepaintBoundary) {
        child._keepUnderlay(canvas);
      }
      child
        ..invalidatePaintCache()
        .._paint(ctx);
    }
    canvas.restore();
  }

  /// Paints this object, or the error it shows in its place; what [paint]
  /// throws, it shows when the owner paints it again in the same flush.
  void _paint(PaintContext ctx) {
    if (!_mayKeepPaint) {
      _keepsPaint();
    }
    if (_errorShown != _shownNot) {
      _paintError(ctx);
      return;
    }
    var depth = 0;
    assert(() {
      depth = ctx.canvas.debugSaveDepth;
      return true;
    }(), 'the depth of the canvas saves');
    _DebugState? st;
    assert(() {
      st = _debugState;
      st!.painting = true;
      return true;
    }(), 'sets the paint flag');
    try {
      paint(ctx);
      assert(_debugPaintEnd(ctx, depth, st!), 'paint left saves or marks');
    } on Object catch (error, stack) {
      assert(() {
        st!
          ..painting = false
          ..selfMarked = false;
        return true;
      }(), 'clears the paint flag');
      assert(_unwindSaves(ctx, depth), 'unwinding the saves of a paint');
      _paintFailed(error, stack);
      return;
    }
    if (_error != null) {
      _error = null;
    }
  }

  // debug only, in assert: ends the paint flag; fails with a hint when
  // this object marked itself in each of its last paints, or left saves
  bool _debugPaintEnd(PaintContext ctx, int depth, _DebugState st) {
    final marked = st.selfMarked;
    st
      ..painting = false
      ..selfMarked = false
      ..selfMarkRun = marked ? st.selfMarkRun + 1 : 0;
    if (st.selfMarkRun >= 3) {
      st.selfMarkRun = 0;
      _unwindSaves(ctx, depth);
      throw AssertionError(
        '$this marked itself for paint inside its own paint in three paints '
        'in a row: it repaints on every frame. Mark it when what it shows '
        'changes, not while it paints (one mark that settles a late move '
        'is fine).',
      );
    }
    return _saveBalanced(ctx, depth, 'paint');
  }

  // debug only, in assert: what a paint that threw left saved is
  // restored, so the rest of the frame is not shifted by it
  bool _unwindSaves(PaintContext ctx, int depth) {
    final canvas = ctx.canvas;
    while (canvas.debugSaveDepth > depth) {
      canvas.restore();
    }
    return true;
  }

  // debug only, in assert: [what] left the canvas deeper in saves than it
  // found it (a save() with no restore() shifts and clips everything
  // painted after it); brings the depth back, so only this object shows
  // the error, then fails with a hint.
  bool _saveBalanced(PaintContext ctx, int depth, String what) {
    final left = ctx.canvas.debugSaveDepth - depth;
    _unwindSaves(ctx, depth);
    if (left != 0) {
      throw AssertionError(
        '$this: $what() left $left Canvas.save() unmatched by restore(): '
        'everything painted after it, siblings included, would be shifted '
        'and clipped. Pair every save() with a restore(), in a finally if '
        'the code between can throw.',
      );
    }
    return true;
  }

  /// Paints the error this object shows over all of it.
  void _paintError(PaintContext ctx) => _paintMessage(
    ctx,
    _messageLines(this, _error!, width),
    width,
    height,
  );

  /// Whether this object paints anything over [child] in the cells [x],
  /// [y], [w] × [h] of its own. Not by default: only children that overlap
  /// paint over each other ([RenderStack]).
  bool paintsOver(RenderObject child, int x, int y, int w, int h) => false;

  /// Paints again what this object paints over [child] in the cells [x],
  /// [y], [w] × [h] of its own ([paintsOver]), which a repaint boundary
  /// inside [child] has just repainted on its own, over whatever covered
  /// it there. The canvas is clipped to those cells, its origin at this
  /// object.
  void paintOver(
    PaintContext ctx,
    RenderObject child,
    int x,
    int y,
    int w,
    int h,
  ) {}

  /// [paintsOver], false while this object shows an error; what it
  /// throws, this object shows ([_overFailed]).
  bool _paintsOver(RenderObject child, int x, int y, int w, int h) {
    if (_errorShown != _shownNot) {
      return false;
    }
    try {
      return paintsOver(child, x, y, w, h);
    } on Object catch (error, stack) {
      _overFailed(error, stack);
      return false;
    }
  }

  /// [paintOver], nothing while this object shows an error; what it
  /// throws, this object shows ([_overFailed]).
  void _paintOverChild(
    PaintContext ctx,
    RenderObject child,
    int x,
    int y,
    int w,
    int h,
  ) {
    if (_errorShown != _shownNot) {
      return;
    }
    var depth = 0;
    assert(() {
      depth = ctx.canvas.debugSaveDepth;
      return true;
    }(), 'the depth of the canvas saves');
    try {
      paintOver(ctx, child, x, y, w, h);
      assert(
        _saveBalanced(ctx, depth, 'paintOver'),
        'paintOver left saves',
      );
    } on Object catch (error, stack) {
      assert(_unwindSaves(ctx, depth), 'unwinding the saves of a paintOver');
      _overFailed(error, stack);
    }
  }

  /// [paintsOver] or [paintOver] threw [error] while a repaint boundary
  /// inside this object repainted on its own: this object shows its
  /// message, painted with its own boundary later in the owner's pass.
  void _overFailed(Object error, StackTrace stack) {
    _paintFailed(error, stack);
    var b = this;
    while (!b.isRepaintBoundary && b.parent != null) {
      b = b.parent!;
    }
    final o = owner;
    if (o != null && !b._queued) {
      b
        .._queued = true
        .._paintMarks |= _markedWhole;
      o._painting.add(b);
    }
  }

  /// What a hit test does with this object ([hitTest]): any object is
  /// [HitTestBehavior.opaque] unless it says otherwise, as one that paints
  /// all of its cells is; one with children ([RenderObjectWithChildMixin],
  /// [ContainerRenderObjectMixin]) defers to them unless it paints its own
  /// cells too.
  HitTestBehavior get hitTestBehavior => HitTestBehavior.opaque;

  /// Adds what is at [x], [y] of this object, a cell in its own
  /// coordinates, to [result]: nothing when the cell is outside its bounds
  /// (a child that sticks out of its parent is cut off there, as paint
  /// cuts it); otherwise the children hit there ([hitTestChildren]), then
  /// this object when it is hit there itself ([hitTestSelf]), a child is,
  /// or it is [HitTestBehavior.translucent]. Returns whether it is hit:
  /// then what it covers is not tested. An object that shows an error
  /// ([debugError]) is hit anywhere in its bounds, and its children not
  /// tested. Uses the last layout; allocates nothing.
  bool hitTest(HitTestResult result, int x, int y) {
    if (x < 0 || y < 0 || x >= width || y >= height) {
      return false;
    }
    if (_errorShown != _shownNot) {
      result.add(this, x, y);
      return true;
    }
    final hit = hitTestChildren(result, x, y) || hitTestSelf(x, y);
    if (hit || hitTestBehavior == HitTestBehavior.translucent) {
      result.add(this, x, y);
    }
    return hit;
  }

  /// Whether this object is hit at [x], [y] of its own, a cell in its
  /// bounds, where no child is: when it is [HitTestBehavior.opaque]. One
  /// that paints only some of its cells may answer for each.
  bool hitTestSelf(int x, int y) => hitTestBehavior == HitTestBehavior.opaque;

  /// Hit tests the children at [x], [y] of this object, each in its own
  /// coordinates, the one painted last (on top) first, until one is hit;
  /// returns whether one was. Nothing by default.
  bool hitTestChildren(HitTestResult result, int x, int y) => false;

  /// The constraints of the last layout; null before the first.
  BoxConstraints? get constraints => _constraints;

  /// Whether this object is to be laid out on the next frame.
  bool get debugNeedsLayout => _needsLayout;

  /// Whether this object, a repaint boundary or the root, is to be
  /// repainted on the next frame ([markNeedsPaint] inside it).
  bool get debugNeedsPaint => _queued;

  /// Whether this object holds the record of what it seldom has (an error
  /// message, a keepers' cap past 16, the styles under it); one that never
  /// needed them has none.
  bool get debugHasColdRecord => _cold != null;

  /// The message of the error this object shows in its place, which its
  /// layout or paint threw; null when it shows itself.
  String? get debugError => _errorShown == _shownNot ? null : _error;

  /// Adds what describes this object, besides its type, size and flags, to
  /// [properties], those not worth showing (a default) left out; an
  /// override calls this first. Only [describe] calls it: a frame never
  /// does.
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {}

  /// This object and those below it as a tree of descriptions, built when
  /// called: its type; the properties [debugFillProperties] adds, those its
  /// parent keeps on it ([ParentData.debugFillProperties]), its offset in
  /// the parent and the constraints of its last layout (`tight`, or what
  /// [describeConstraints] says); the error it shows in its place, if
  /// any ([debugError]); its size once laid out; and as flags whether it is
  /// a repaint boundary, a relayout boundary, to be laid out, to be
  /// repainted or showing an error.
  DiagnosticsNode describe() {
    final properties = DiagnosticPropertiesBuilder();
    debugFillProperties(properties);
    final at = parentData..debugFillProperties(properties);
    if (at.dx != 0 || at.dy != 0) {
      properties.addMessage('offset', '${at.dx},${at.dy}');
    }
    final c = _constraints;
    if (c != null) {
      properties.addMessage(
        'constraints',
        c.isTight ? 'tight' : describeConstraints(c),
      );
      if (_relayoutBoundary) {
        properties.flag(DiagnosticsFlag.relayoutBoundary);
      }
    }
    if (isRepaintBoundary) {
      properties.flag(DiagnosticsFlag.repaintBoundary);
    }
    if (_needsLayout) {
      properties.flag(DiagnosticsFlag.needsLayout);
    }
    if (_queued) {
      properties.flag(DiagnosticsFlag.needsPaint);
    }
    final error = debugError;
    if (error != null) {
      properties
        ..add('error', error)
        ..flag(DiagnosticsFlag.error);
    }
    final children = <DiagnosticsNode>[];
    visitChildren((child) => children.add(child.describe()));
    return properties.toNode(
      '$runtimeType',
      size: c == null ? null : (width, height),
      children: children,
    );
  }

  /// The column and row of this object's top left cell on the screen: its
  /// offset and its ancestors' added up, as the last layout placed them.
  (int, int) get globalOffset {
    var x = 0;
    var y = 0;
    for (RenderObject? o = this; o != null; o = o.parent) {
      x += o.parentData.dx;
      y += o.parentData.dy;
    }
    return (x, y);
  }

  /// How many ancestors this object has: 0 for the root. The owner lays
  /// out and paints what is marked outermost first, by depth.
  int get depth {
    var d = 0;
    for (var o = parent; o != null; o = o.parent) {
      d++;
    }
    return d;
  }
}

// --------------------------------------------------------------- objects --

bool _opaqueBackground(PaintContext ctx, int pen) {
  final p = ctx.canvas.styles.penOf(pen);
  return p.bg != null && p.bgAlpha == 255;
}

const _translucentBoundary =
    'a repaint boundary needs a pen with an opaque background';

// what text is measured with while detached: what a canvas made without a
// segmenter draws with
final _detachedSegmenter = TextSegmenter();
final _widthScan = ClusterScan();

/// Columns [s] takes when the canvas of [o]'s owner draws it
/// ([Canvas.shape]): a tab is one blank, other controls take none, and in
/// grapheme mode a mark without a base is dropped. Allocates nothing.
int _textWidth(RenderObject o, String s) {
  final seg = o.owner?.segmenter ?? _detachedSegmenter;
  final scan = _widthScan;
  final graphemes = seg.mode == TextMode.graphemes;
  var w = 0;
  for (var i = 0; i < s.length;) {
    final start = i;
    seg.scan(s, i, scan);
    i = scan.end;
    if (scan.width == 0) {
      if (scan.first == 0x09) {
        w++;
      }
    } else if (graphemes && isLeadingMark(scan.first)) {
      // re-segment what follows the dropped mark
      i = start + (scan.first > 0xFFFF ? 2 : 1);
    } else {
      w += scan.width;
    }
  }
  return w;
}

/// [extent] less [cells], at least 0; [BoxConstraints.unbounded] stays
/// unbounded, as a limit that limits nothing does less a padding.
int _less(int extent, int cells) => extent >= BoxConstraints.unbounded
    ? extent
    : (extent - cells < 0 ? 0 : extent - cells);

/// Whether a child after [child], in the list of a
/// [ContainerRenderObjectMixin], reaches the cells [x], [y], [w] × [h] of
/// their parent.
bool _laterReaches(RenderObject child, int x, int y, int w, int h) {
  for (
    var c = (child.parentData as ContainerParentDataMixin).nextSibling;
    c != null;
  ) {
    if (_reaches(c, x, y, w, h)) {
      return true;
    }
    c = (c.parentData as ContainerParentDataMixin).nextSibling;
  }
  return false;
}

/// Has [parent] paint the children after [child] that reach the cells
/// [x], [y], [w] × [h], in order; whatever they keep of what they painted
/// is forgotten.
void _paintLater(
  RenderObject parent,
  PaintContext ctx,
  RenderObject child,
  int x,
  int y,
  int w,
  int h,
) {
  for (
    var c = (child.parentData as ContainerParentDataMixin).nextSibling;
    c != null;
  ) {
    if (_reaches(c, x, y, w, h)) {
      parent.paintChild(ctx, c);
      _forgetPaint(c);
    }
    c = (c.parentData as ContainerParentDataMixin).nextSibling;
  }
}

/// Whether [c] reaches the cells [x], [y], [w] × [h] of its parent.
bool _reaches(RenderObject c, int x, int y, int w, int h) {
  final at = c.parentData;
  return at.dx < x + w &&
      x < at.dx + c.width &&
      at.dy < y + h &&
      y < at.dy + c.height;
}

/// Has [o] and everything inside it forget what they painted before
/// ([RenderObject.invalidatePaintCache]). What did not paint since it last
/// forgot has nothing to forget, nor has anything inside it: the walk
/// stops there.
void _forgetPaint(RenderObject o) {
  if (o._mayKeepPaint) {
    o
      .._mayKeepPaint = false
      ..invalidatePaintCache();
    final list = o._keepers;
    if (list != null) {
      // the children listed since it last forgot, not all of them: the
      // others have nothing to forget
      for (var i = 0; i < list.length; i++) {
        final c = list[i];
        if (identical(c._listedIn, o)) {
          c._listedIn = null;
          if (identical(c._parent, o)) {
            _forgetPaint(c);
          }
        }
      }
      list.clear();
      o._keepersCap = _keepersCapStart;
    }
  }
}

// what _forgetCut walks: the place of the boundary it is under, and the
// column and row of the boundary the object whose children it visits is at
var _cutTop = 0;
var _cutBottom = 0;
var _cutLeft = 0;
var _cutRight = 0;
var _cutAt = 0;
var _cutAtX = 0;

/// Has the objects inside [b], a boundary that has just repainted rows
/// [top] to [bottom] of its own, between columns [left] and [right] (all
/// of them by default), forget what they painted where that place cuts
/// through them ([RenderObject.invalidatePaintCache]): what they kept of a
/// paint that covered all of them holds only that place now. What the
/// place holds whole, or misses, keeps it.
void _forgetCut(
  RenderObject b,
  int top,
  int bottom, {
  int left = 0,
  int right = 1 << 30,
}) {
  _cutTop = top;
  _cutBottom = bottom;
  _cutLeft = left;
  _cutRight = right;
  _cutAt = 0;
  _cutAtX = 0;
  _forgetCutKeepers(b);
}

/// Has [_forgetCutChild] visit the children of [o] that may keep paint.
void _forgetCutKeepers(RenderObject o) {
  final list = o._keepers;
  if (list == null) {
    return;
  }
  for (var i = 0; i < list.length; i++) {
    final c = list[i];
    if (identical(c._listedIn, o) && identical(c._parent, o)) {
      _forgetCutChild(c);
    }
  }
}

void _forgetCutChild(RenderObject c) {
  if (!c._mayKeepPaint) {
    return;
  }
  final y = _cutAt + c.parentData.dy;
  final end = y + c.height;
  final x = _cutAtX + c.parentData.dx;
  final xEnd = x + c.width;
  if (end <= _cutTop ||
      y >= _cutBottom ||
      xEnd <= _cutLeft ||
      x >= _cutRight ||
      (y >= _cutTop &&
          end <= _cutBottom &&
          x >= _cutLeft &&
          xEnd <= _cutRight)) {
    return;
  }
  c.invalidatePaintCache();
  final at = _cutAt;
  final atX = _cutAtX;
  _cutAt = y;
  _cutAtX = x;
  _forgetCutKeepers(c);
  _cutAt = at;
  _cutAtX = atX;
}

/// The debug-only state of a render object, see `RenderObject._debugStates`.
class _DebugState {
  var layingOut = false;
  var painting = false;
  var selfMarked = false;
  var selfMarkRun = 0;
  var sizeNotUsed = false;
}
