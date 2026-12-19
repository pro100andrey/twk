/// The focus tree: the [FocusNode]s of the [Focus] and [FocusScope]
/// widgets in an app, the [FocusManager] that keeps the one with the
/// primary focus, and Tab and Shift+Tab moving it.
library;

import 'dart:collection';

import 'package:meta/meta.dart' show internal;
import 'package:twk_core/twk_core.dart' show KeyEvent;

import '../foundation/change_notifier.dart';
import '../framework/framework.dart';

/// What a [FocusNode.onKeyEvent] did with a key.
enum KeyEventResult {
  /// It took the key: the nodes above it do not get it.
  handled,

  /// It left the key to the nodes above it.
  ignored,
}

/// What a [FocusNode] calls with each key that reaches it.
typedef FocusOnKeyEventCallback = KeyEventResult Function(
  FocusNode node,
  KeyEvent event,
);

/// A place in an app's focus tree: the node of a [Focus] widget, which
/// can have the focus and gets the keys.
///
/// It is attached while the widget is in the tree, under the node of the
/// nearest [Focus] or [FocusScope] above it. A [GlobalKey] that moves the
/// widget moves the node, with the focus it has.
///
/// One node of an app has the primary focus ([FocusManager.primaryFocus]).
/// The binding gives each key to the layers right below it that cannot
/// take the focus, then to it, then to each node above it in turn, until
/// an [onKeyEvent] returns [KeyEventResult.handled]: a walk up the focus
/// tree, as long as it is deep ([FocusManager.keyPath]). A node that holds
/// the keys ([holdKeys]) gets them first.
///
/// Its listeners are told at the start of the next build of the app when
/// [hasFocus] or [hasPrimaryFocus] changed ([FocusManager.flush]).
///
/// A node the app keeps to focus a search field from a key anywhere:
///
/// ```dart
/// final search = FocusNode(debugLabel: 'search');
/// final app = KeyBindings(
///   {'/': search.requestFocus},
///   child: Column(
///     children: [
///       TextField(focusNode: search),
///       const Expanded(child: Text('results')),
///     ],
///   ),
/// );
/// ```
///
/// The app disposes a node it made once the widget that has it is gone.
class FocusNode with ChangeNotifier {
  /// A node that takes the focus unless [canRequestFocus] is false, and
  /// that Tab stops at unless [skipTraversal].
  FocusNode({
    this.debugLabel,
    this.onKeyEvent,
    this._canRequestFocus = true,
    this.skipTraversal = false,
    this._descendantsAreFocusable = true,
    this._takesText = false,
  }) {
    assert(
      DisposalTracker.created(this),
      'tracks the object',
    );
  }

  /// Names the node in [toString].
  String? debugLabel;

  /// Called with each key that reaches this node: the primary focus, or a
  /// layer right below it, gets a key first, the nodes above it those it
  /// leaves to them.
  FocusOnKeyEventCallback? onKeyEvent;

  /// Whether Tab and Shift+Tab pass this node by; [requestFocus] still
  /// focuses it.
  bool skipTraversal;

  bool _canRequestFocus;
  bool _descendantsAreFocusable;
  bool _takesText;

  FocusManager? _manager;
  Element? _element;
  FocusNode? _parent;
  final _children = <FocusNode>[];

  ({FocusNode from, FocusNode to})? Function()? _keysSkip;

  /// Tells, each time the [FocusManager.keyPath] is walked, the part of it
  /// the keys that pass this node skip: `from` and the nodes above it up to
  /// `to`, an ancestor of it, which gets them next; null for none. The
  /// dialogs and entries of a navigator's `Overlay` set it, by the rule
  /// told there ("Keys of what it shows"). Told on each walk, it follows
  /// a change of the tree above.
  @internal
  ({FocusNode from, FocusNode to})? Function()? get keysSkip => _keysSkip;

  @internal
  set keysSkip(({FocusNode from, FocusNode to})? Function()? value) {
    if (value == _keysSkip) {
      return;
    }
    _keysSkip = value;
    markKeysChanged();
  }

  // the element of its widget is in the tree: false from its deactivation
  // until it is activated again, or for good
  var _active = false;

  // the scope whose history has this node
  FocusScopeNode? _historyScope;

  var _disposed = false;

  /// Whether this node can have the primary focus: set so, and no node
  /// above it keeps its [descendantsAreFocusable] from it; the nodes below
  /// it can anyway. Set to false while it has it, as a disabled button
  /// is, the focus passes on at the next [FocusManager.flush]: to the node
  /// after it in its scope that Tab stops at, else the one before it,
  /// else the scope itself.
  bool get canRequestFocus {
    if (!_canRequestFocus) {
      return false;
    }
    for (var n = _parent; n != null; n = n._parent) {
      if (!n._descendantsAreFocusable) {
        return false;
      }
    }
    return true;
  }

  /// Whether this node takes the keys that are characters as text, in its
  /// [onKeyEvent], as a text field does, so that the layers of
  /// `KeyBindings` above it never hear them while the focus is in it or
  /// below it. The keys listed as in force (`FocusManager.activeKeys`),
  /// and so those a `KeyHintsBar` and `showKeyHelp` offer, leave out the
  /// bindings of those layers on a character, `q`, `shift+q` or `?`; those
  /// with Ctrl or Alt stay. False by default; a field that does not
  /// take text, as a read-only one, says false.
  bool get takesText => _takesText;

  set takesText(bool value) {
    if (value == _takesText) {
      return;
    }
    _takesText = value;
    _manager?._mayChangeKeysBelow(_parent);
  }

  set canRequestFocus(bool value) {
    if (value == _canRequestFocus) {
      return;
    }
    _canRequestFocus = value;
    if (!value && hasPrimaryFocus) {
      _manager!._scheduleFlush();
    }
    _manager?._mayChangeKeysBelow(_parent);
  }

  /// Whether the nodes below this one can have the primary focus: false
  /// keeps it from all of them ([canRequestFocus]), as from the tabs a tab
  /// view hides, this node itself keeping it. Tab and Shift+Tab pass them
  /// by, and a key with no node focused does not start below this node
  /// ([FocusManager.keyPath]). Set to false while one of them has the
  /// focus, as for a window minimised, the focus passes on at the next
  /// [FocusManager.flush], as from a node that can no longer take it
  /// ([canRequestFocus]): to the stop of the scope after this node's
  /// subtree, else the one before it (this node among them).
  bool get descendantsAreFocusable => _descendantsAreFocusable;

  set descendantsAreFocusable(bool value) {
    if (value == _descendantsAreFocusable) {
      return;
    }
    _descendantsAreFocusable = value;
    if (!value && hasFocus && !hasPrimaryFocus) {
      _manager!._scheduleFlush();
    }
    _manager?._mayChangeKeysBelow(_parent);
  }

  /// The element of the widget this node is attached by, while it is.
  BuildContext? get context => _element;

  /// Whether the element of its widget is in the tree: false from its
  /// deactivation until it is activated again, or for good. A node on the
  /// [FocusManager.keyPath] may be not, until the build that removed it is
  /// done and the focus has left it; nothing is looked up from its
  /// [context] then.
  @internal
  bool get inTree => _active;

  /// The focus of the app this node is attached to, while it is.
  FocusManager? get manager => _manager;

  /// The node above this one, while it is attached under one.
  FocusNode? get parent => _parent;

  /// The nodes attached under this one.
  List<FocusNode> get children => UnmodifiableListView(_children);

  /// The nearest scope above this node.
  FocusScopeNode? get enclosingScope {
    for (var n = _parent; n != null; n = n._parent) {
      if (n is FocusScopeNode) {
        return n;
      }
    }
    return null;
  }

  /// This node if it is a scope, else the nearest scope above it: the one
  /// Tab moves the focus within.
  FocusScopeNode? get nearestScope => enclosingScope;

  /// Whether this node has the primary focus.
  bool get hasPrimaryFocus => identical(_manager?._primary, this);

  /// Whether this node or a node below it has the primary focus.
  bool get hasFocus {
    for (var n = _manager?._primary; n != null; n = n._parent) {
      if (identical(n, this)) {
        return true;
      }
    }
    return false;
  }

  /// Gives this node the primary focus, when it is attached to an app's
  /// focus tree and [canRequestFocus]. Each scope above it remembers the
  /// way to it ([FocusScopeNode.focusedChild]). Asserts that the node is
  /// not disposed: a request on a disposed node would do nothing, so the
  /// widget that keeps it past its dispose is the bug.
  void requestFocus() {
    assert(
      !_disposed,
      '$this: requestFocus after dispose(); a disposed node takes no focus, '
      'drop the reference when the owner disposes it',
    );
    final manager = _manager;
    if (manager != null && _active && canRequestFocus) {
      manager._setPrimary(this);
    }
  }

  /// Takes the primary focus from this node and the nodes below it: when
  /// one of them has it, the nearest scope above this node that
  /// [canRequestFocus] gets it, itself, as Flutter's
  /// `UnfocusDisposition.scope` does. The root scope keeps it. A node that
  /// can no longer take the focus passes it on to a neighbour instead
  /// ([canRequestFocus]).
  void unfocus() {
    final manager = _manager;
    if (manager == null || !hasFocus) {
      return;
    }
    for (
      var scope = enclosingScope;
      scope != null;
      scope = scope.enclosingScope
    ) {
      if (scope.canRequestFocus && scope._active) {
        manager._setPrimary(scope);
        return;
      }
    }
  }

  /// Moves the primary focus to the node after this one in the nearest
  /// scope, the first after the last; returns whether the scope has one.
  ///
  /// The nodes are those that [canRequestFocus] and do not [skipTraversal],
  /// in the order of the tree: depth first, the children of a widget in
  /// order, as a `Column` or a `Row` shows them. A scope inside is one of
  /// them, whose own nodes Tab does not reach from outside: moving to it
  /// focuses the node it focused last, or its first.
  bool nextFocus() => _manager?._traverse(this, forward: true) ?? false;

  /// Moves the primary focus to the node before this one in the nearest
  /// scope, the last before the first; see [nextFocus].
  bool previousFocus() => _manager?._traverse(this, forward: false) ?? false;

  /// Whether the keys go to this node first ([holdKeys]).
  bool get holdsKeys => _attached && identical(_manager!._holder, this);

  /// Has the keys go to this node first, then to the nodes above it, past
  /// the primary focus and the nodes between ([FocusManager.keyPath]), as a
  /// `KeyBindings` holding the first keys of a sequence has the next come
  /// to it. It lasts until [releaseKeys], another node holds them, the
  /// primary focus moves, or this node leaves the tree; a node not in an
  /// app's tree holds nothing.
  void holdKeys() {
    final manager = _manager;
    if (manager != null && _active && !holdsKeys) {
      manager
        .._holder = this
        .._scheduleFlush();
    }
  }

  /// Ends [holdKeys], if this node holds the keys.
  void releaseKeys() {
    if (holdsKeys) {
      _manager!._release();
    }
  }

  /// Tells [FocusManager.keysChanged] that the keys this node handles
  /// changed, as a layer of `KeyBindings` or `Shortcuts` does when it is
  /// built with other keys; it is told at the next flush, while this node
  /// is on the [FocusManager.keyPath].
  void markKeysChanged() {
    final manager = _manager;
    if (manager != null && manager._toldKeys.contains(this)) {
      manager
        .._keysMarked = true
        .._scheduleFlush();
    }
  }

  /// Detaches the node from the focus tree, if it is attached, and drops
  /// its listeners.
  @override
  void dispose() {
    _detach();
    _disposed = true;
    super.dispose();
  }

  @override
  String toString() =>
      '${this is FocusScopeNode ? 'FocusScopeNode' : 'FocusNode'}'
      '${debugLabel == null ? '' : '($debugLabel)'}';

  void _notify() => notifyListeners();

  bool get _attached => _manager != null;

  /// Attaches this node, by [element], under [parent], or moves it there;
  /// with no parent it is attached only as the root scope of its manager.
  void _attach(Element element, FocusNode? parent) {
    _element = element;
    _active = true;
    if (identical(parent, _parent)) {
      return;
    }
    assert(parent == null || !_isAbove(parent), '$this is above $parent');
    final hadFocus = hasFocus;
    _parent?._children.remove(this);
    _parent = parent;
    if (parent != null) {
      parent._children.add(this);
      _setManager(parent._manager);
    } else if (!_isRoot) {
      _setManager(null);
    }
    final manager = _manager;
    if (hadFocus && manager != null) {
      // the scopes above it remember the way to the focus anew
      manager._setPrimary(manager._primary!);
    }
    manager?._mayChangeKeysBelow(parent);
  }

  bool get _isRoot => identical(_manager?.rootScope, this);

  /// Whether the nodes below this one can have the focus: neither this
  /// node nor one above it keeps it from them.
  bool get _descendantsCanRequestFocus {
    for (FocusNode? n = this; n != null; n = n._parent) {
      if (!n._descendantsAreFocusable) {
        return false;
      }
    }
    return true;
  }

  bool _isAbove(FocusNode node) {
    for (FocusNode? n = node; n != null; n = n._parent) {
      if (identical(n, this)) {
        return true;
      }
    }
    return false;
  }

  void _setManager(FocusManager? manager) {
    if (identical(manager, _manager)) {
      return;
    }
    _manager = manager;
    for (final child in _children) {
      child._setManager(manager);
    }
  }

  /// The element of its widget left the tree: unless a [GlobalKey] puts it
  /// back elsewhere in the build, the focus moves off it once the build
  /// is done ([FocusManager.flush]).
  void _deactivate() {
    _active = false;
    releaseKeys();
    if (hasFocus) {
      _manager!._scheduleFlush();
    }
    _manager?._mayChangeKeysBelow(_parent);
  }

  /// The element of its widget is back in the tree, moved by a
  /// [GlobalKey].
  void _activate() {
    _active = true;
    _manager?._mayChangeKeysBelow(_parent);
  }

  /// The node of the app of [context] that has the primary focus, if any:
  /// what a layer that opens remembers, to give the focus back to it.
  @internal
  static FocusNode? primaryAt(BuildContext context) =>
      Focus.maybeOf(context, createDependency: false)?.manager?.primaryFocus;

  /// The one way a layer gives the focus back as it closes: to [back], the
  /// node it remembered as it opened, if that is still in the tree and can
  /// take it; else to [fallback]. Whether [back] has it now.
  @internal
  static bool giveBack(FocusNode? back, [FocusNode? fallback]) {
    if (back != null && back._attached && back._active) {
      if (back.canRequestFocus || back is FocusScopeNode) {
        back.requestFocus();
      }
      if (back.hasFocus) {
        return true;
      }
    }
    if (fallback != null && !fallback._disposed) {
      fallback.requestFocus();
    }
    return false;
  }

  /// Whether this node is in a modal scope ([FocusScopeNode.modal]) that
  /// [other] is not in: the focus is in a layer opened above the one
  /// [other] is in, or above its place.
  @internal
  bool inModalBeside(FocusNode other) {
    for (FocusNode? n = this; n != null; n = n._parent) {
      if (n is FocusScopeNode && n.modal && !other.isBelow(n)) {
        return true;
      }
    }
    return false;
  }

  /// Whether this node is [ancestor] or below it.
  @internal
  bool isBelow(FocusNode ancestor) {
    for (FocusNode? n = this; n != null; n = n._parent) {
      if (identical(n, ancestor)) {
        return true;
      }
    }
    return false;
  }

  /// Takes this node out of the focus tree, the focus off it first.
  void _detach() {
    releaseKeys();
    final manager = _manager;
    if (manager != null && hasFocus) {
      manager._moveOff(this);
    }
    _parent?._children.remove(this);
    _parent = null;
    _historyScope?._history.remove(this);
    _historyScope = null;
    for (final child in _children) {
      child
        .._parent = null
        .._setManager(null);
    }
    _children.clear();
    if (!_isRoot) {
      _manager = null;
    }
    _element = null;
    _active = false;
  }

  /// Takes the place of [old] in the focus tree: its parent, its children
  /// and the primary focus when it had it.
  void _replace(FocusNode old) {
    final element = old._element;
    final parent = old._parent;
    final children = List.of(old._children);
    final manager = old._manager;
    final hadPrimary = old.hasPrimaryFocus;
    final hadFocusBelow = !hadPrimary && old.hasFocus;
    if (manager != null && manager._toldKeys.contains(old)) {
      manager._scheduleFlush();
    }
    // the focus below it moves with its children, not off them
    for (final child in children) {
      child._parent = null;
    }
    old._children.clear();
    if (hadPrimary) {
      manager!._primary = null;
    }
    old._detach();
    if (element == null) {
      return;
    }
    _attach(element, parent);
    for (final child in children) {
      child._parent = this;
      _children.add(child);
      child._setManager(_manager);
    }
    if (hadPrimary) {
      requestFocus();
      if (!hasPrimaryFocus) {
        _manager?._moveOff(this);
      }
    } else if (hadFocusBelow) {
      // the scopes above it remember the way to the focus anew
      _manager?._setPrimary(_manager!._primary!);
    }
  }
}

/// A [FocusNode] that keeps the nodes below it together: Tab and
/// Shift+Tab move the focus among them only ([nextFocus]), and it
/// remembers the one it focused last ([focusedChild]), which gets the
/// focus back when the scope is focused, or when a scope inside it that
/// had the focus leaves the tree, as a dialog closed
/// ([FocusManager.flush]).
class FocusScopeNode extends FocusNode {
  /// A scope node; the parameters are a [FocusNode]'s.
  FocusScopeNode({
    super.debugLabel,
    super.onKeyEvent,
    super.canRequestFocus,
    super.skipTraversal,
    super.descendantsAreFocusable,
  });

  /// A node outside this scope that Tab and Shift+Tab leave to, instead of
  /// going round the scope: Tab from the scope's last stop focuses the
  /// stop of the scope above [leaveTo] after the nodes below it, Shift+Tab
  /// from its first the last stop below [leaveTo], else the stop before it.
  /// Null (the default) keeps the focus in the scope, as a modal panel
  /// does; set for a panel that is not modal, as Flutter's
  /// `FocusTraversalGroup` lets the focus on where a `FocusScope` keeps it.
  /// When the scope above has no such stop, the focus goes round the scope.
  FocusNode? leaveTo;

  /// Whether this scope is the content of a modal layer (a dialog, a menu):
  /// the layer takes the focus as it opens and keeps it, so a non-modal
  /// layer under it (a popover) does not take the focus leaving for it as
  /// its own focus leaving ([FocusNode.inModalBeside]).
  @internal
  var modal = false;

  /// The node that had the primary focus as the layer this scope is the
  /// content of opened; it gets the focus back when the scope leaves the
  /// tree with the focus in it ([FocusNode.giveBack]), whichever the layer:
  /// a dialog, a menu, a popover.
  @internal
  FocusNode? returnTo;

  // the nodes of this scope (and scopes inside it) that had the focus, the
  // last most recently
  final _history = <FocusNode>[];

  /// The node of this scope, or the scope inside it, that had the primary
  /// focus last and still can: one in the tree, under this scope, that
  /// [canRequestFocus].
  FocusNode? get focusedChild {
    while (_history.isNotEmpty) {
      final last = _history.last;
      if (last._attached &&
          last._active &&
          last.canRequestFocus &&
          identical(last.enclosingScope, this)) {
        return last;
      }
      _history.removeLast();
      last._historyScope = null;
    }
    return null;
  }

  @override
  FocusScopeNode get nearestScope => this;

  /// Focuses [node], one of the nodes below this scope, or, without one, the
  /// node this scope focused last ([focusedChild]), or the scope itself when
  /// there is none.
  @override
  void requestFocus([FocusNode? node]) {
    if (node != null) {
      assert(
        node._attached && !identical(node, this) && node.isBelow(this),
        'Focus was requested for a node that is not below the scope it was '
        'requested from.',
      );
      node.requestFocus();
      return;
    }
    final child = focusedChild;
    if (child != null) {
      child.requestFocus();
    } else {
      super.requestFocus();
    }
  }

  void _remember(FocusNode node) {
    node._historyScope?._history.remove(node);
    _history.add(node);
    node._historyScope = this;
  }
}

/// The focus of an app: the [rootScope] the binding puts above it, the
/// node with the [primaryFocus], and the listeners of the nodes whose
/// focus changed, told at each [flush].
///
/// The binding gives a key to the nodes of [keyPath] in turn, until one
/// handles it: the primary focus and the nodes above it, starting lower,
/// at the deepest node below it (below the root scope when no node has
/// it) that all of its nodes are below and that cannot take the focus,
/// such as a `KeyBindings` a control puts right below its `Focus`, or one
/// around the whole app. A node around a part of it does not get the key
/// until a node in that part is focused. While a node holds the keys
/// ([FocusNode.holdKeys]), they start at it.
final class FocusManager {
  /// The focus of an app, which calls [onFlushScheduled] as the focus
  /// changes; the binding makes one.
  FocusManager({this.onFlushScheduled}) {
    rootScope._manager = this;
    // lives as long as the app, which does not dispose it
    assert(
      DisposalTracker.forget(rootScope),
      'tracks the object',
    );
  }

  /// Called when the focus changed while no [flush] is pending: the frame
  /// loop schedules one.
  final void Function()? onFlushScheduled;

  /// The scope above all the nodes of the app.
  final rootScope = FocusScopeNode(debugLabel: 'root');

  FocusNode? _primary;
  var _flushScheduled = false;

  // the node that holds the keys
  FocusNode? _holder;

  // nodes whose Focus asked for the focus as it was mounted, in that order
  final _autofocus = <FocusNode>[];

  // the nodes from the primary focus up, and the primary focus, as the
  // listeners were last told
  var _toldPath = <FocusNode>{};
  FocusNode? _toldPrimary;

  // the key path as keysChanged was last told, how many of its first nodes
  // the walk down from the focus gave then, the focus with them (the root
  // scope before the first flush), none while a node held the keys, and
  // whether a node on it marked its keys changed since
  late var _toldKeys = <FocusNode>[rootScope];
  var _keysWalked = 1;
  var _keysMarked = false;
  final _keysChanged = _Notifier();

  /// The node that gets the keys first; none until a node is focused.
  FocusNode? get primaryFocus => _primary;

  /// Told at a [flush] when the keys the nodes of [keyPath] handle may have
  /// changed since the last time: other nodes are on the path, as when a
  /// node holds the keys or lets them go ([FocusNode.holdKeys]), or a node
  /// on it marked its keys changed ([FocusNode.markKeysChanged]), as a
  /// layer of `KeyBindings` or `Shortcuts` built with other keys or hints,
  /// below `Actions` built with other actions, or holding one more key of
  /// a sequence, does. What shows the keys listens to it, as a
  /// `KeyHintsBar` does; a key event costs nothing more for it.
  Listenable get keysChanged => _keysChanged;

  /// Whether the focus changed since the last [flush].
  bool get needsFlush => _flushScheduled;

  /// Whether an `autofocus` built since the last [flush] waits for one: one
  /// a layout built, which the next frame's build would settle. A key
  /// flushes first, so that it comes to that node and not to the one that
  /// had the focus.
  bool get autofocusPending => _autofocus.isNotEmpty;

  /// The nodes a key goes to, in turn, until one handles it: the deepest
  /// node a walk down from the primary focus reaches, going on as long as a
  /// node has one node attached below it that cannot take the focus, is
  /// not a scope and lets the nodes below it take it
  /// ([FocusNode.descendantsAreFocusable]), then the nodes above it, the
  /// primary focus among them. So the layers right below a node get its
  /// keys from the moment it has the focus; so do those of a scope that
  /// has it itself, as after [FocusNode.unfocus] or once the node that had
  /// it left the tree, and those around the whole app while no node has it
  /// (the root scope stands for it then). A node that can take the focus
  /// gets no key it was not given. While a node holds the keys
  /// ([FocusNode.holdKeys]), it is the first. A node on it can make the
  /// keys skip the nodes between two above it ([FocusNode.keysSkip]), the
  /// nearest such node's skip taken.
  Iterable<FocusNode> get keyPath => _KeyPath(this);

  /// The first node of the [keyPath], without the walk's allocation.
  @internal
  FocusNode get keyPathFirst => _keyPathStart();

  KeyWalk? _spare;

  /// Starts a walk of the [keyPath] that allocates nothing once warm: the
  /// binding's per-key dispatch. The walk starts where [keyPath] would
  /// start now and goes on the way it does, reading the parents as it
  /// steps, so a change of the tree during it shows. [KeyWalk.end] gives
  /// it back; a walk begun while another is out (a handler that sends a
  /// key itself) is a new one.
  @internal
  KeyWalk beginKeyWalk() {
    final walk = _spare ?? KeyWalk._();
    _spare = null;
    return walk
      .._node = _keyPathStart()
      .._skip = null;
  }

  FocusNode _keyPathStart() {
    var node = _holder ?? _primary ?? rootScope;
    if (_holder == null) {
      for (;;) {
        FocusNode? only;
        for (final child in node._children) {
          if (child._active) {
            if (only != null) {
              only = null;
              break;
            }
            only = child;
          }
        }
        if (only == null ||
            only is FocusScopeNode ||
            only._canRequestFocus ||
            !only._descendantsAreFocusable) {
          break;
        }
        node = only;
      }
    }
    return node;
  }

  /// Settles the focus after a build and tells the listeners of the nodes
  /// whose [FocusNode.hasFocus] or [FocusNode.hasPrimaryFocus] changed
  /// since the last call. A node mounted with autofocus gets the focus
  /// when its scope has no [FocusScopeNode.focusedChild], the first such
  /// node of a scope. The binding calls it at the start of each build, and
  /// again after the build while that changed the focus, so a frame shows
  /// the focus where it is.
  ///
  /// A node that can no longer have the focus passes it on: one whose
  /// widget left the tree, that can no longer request it
  /// ([FocusNode.canRequestFocus]), or below one whose descendants no
  /// longer can ([FocusNode.descendantsAreFocusable]). The focus goes to
  /// the node of its scope that Tab stops at right after its place, else
  /// the one right before it, else the scope itself: a keyboard user keeps
  /// the place. When the scope went with it, or the node was a scope, as a
  /// dialog closed, the scope above gets it back as it was before the
  /// focus went in: the node it focused last
  /// ([FocusScopeNode.focusedChild]), else the stop beside the place, else
  /// itself. Flutter gives it to the node the scope focused last in each
  /// case (`UnfocusDisposition.previouslyFocusedChild`), else the scope;
  /// its traversal policy plays no part.
  void flush() {
    if (!_flushScheduled) {
      _recordPlace();
      return;
    }
    _flushScheduled = false;
    if (_autofocus.isNotEmpty) {
      final nodes = List.of(_autofocus);
      _autofocus.clear();
      for (final node in nodes) {
        final scope = node.enclosingScope;
        if (!node._disposed &&
            node._active &&
            scope != null &&
            scope.focusedChild == null) {
          node.requestFocus();
        }
      }
    }
    final primary = _primary;
    if (primary != null && (!primary._active || !primary.canRequestFocus)) {
      _moveOff(primary);
    }
    _recordPlace();
    final path = <FocusNode>{
      for (var n = _primary; n != null; n = n._parent) n,
    };
    final told = _toldPath;
    final changed = <FocusNode>{
      for (final n in told)
        if (!path.contains(n)) n,
      for (final n in path)
        if (!told.contains(n)) n,
      if (!identical(_primary, _toldPrimary)) ...[?_toldPrimary, ?_primary],
    };
    _toldPath = path;
    _toldPrimary = _primary;
    for (final node in changed) {
      if (!node._disposed) {
        node._notify();
      }
    }
    final keys = keyPath.toList();
    _keysWalked = _holder == null ? keys.indexOf(_primary ?? rootScope) + 1 : 0;
    if (_keysMarked || !_same(keys, _toldKeys)) {
      _keysMarked = false;
      _toldKeys = keys;
      _keysChanged._notify();
    }
  }

  static bool _same(List<FocusNode> a, List<FocusNode> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) {
        return false;
      }
    }
    return true;
  }

  /// A node attached under [parent], or that leaves or comes back, may
  /// change the [keyPath] where it walks down from the focus past [parent]:
  /// a flush tells.
  void _mayChangeKeysBelow(FocusNode? parent) {
    for (var i = 0; i < _keysWalked; i++) {
      if (identical(_toldKeys[i], parent)) {
        _scheduleFlush();
        return;
      }
    }
  }

  /// The keys no longer go to [_holder] first.
  void _release() {
    _holder = null;
    _scheduleFlush();
  }

  void _scheduleFlush() {
    if (!_flushScheduled) {
      _flushScheduled = true;
      onFlushScheduled?.call();
    }
  }

  void _setPrimary(FocusNode node) {
    if (_holder != null && !identical(node, _primary)) {
      _release();
    }
    _primary = node;
    var child = node;
    for (
      var scope = node.enclosingScope;
      scope != null;
      scope = scope.enclosingScope
    ) {
      scope._remember(child);
      child = scope;
    }
    _scheduleFlush();
  }

  /// Moves the focus off [node], which has it or a node below it and can
  /// no longer, as [flush] says: in the nearest scope above it still in
  /// the tree, to the stop beside the place of the primary focus, or to
  /// the scope; a scope above one that left, what it focused last first.
  void _moveOff(FocusNode node) {
    final lost = _primary ?? node;
    final place = _placeOf(lost);
    // the scope the place is in; none when the focus was on a scope
    // itself, which went as a closed dialog goes
    final own = lost is FocusScopeNode ? null : lost.enclosingScope;
    _primary = null;
    if (_holder != null) {
      _release();
    }
    _scheduleFlush();
    for (
      var scope = node.enclosingScope;
      scope != null;
      scope = scope.enclosingScope
    ) {
      final element = scope._element;
      if (!scope._active || element == null) {
        // a layer that closes, with the focus in it, gives it back to what
        // it remembered as it opened
        final back = scope.returnTo;
        scope.returnTo = null;
        if (back != null && !back.isBelow(scope) && FocusNode.giveBack(back)) {
          return;
        }
        continue;
      }
      final open = scope._descendantsCanRequestFocus;
      if (open && !identical(scope, own) && scope.focusedChild != null) {
        scope.requestFocus();
        if (_primary != null) {
          return;
        }
      }
      if (open && place != null) {
        final order = _TreeOrder(element);
        if (order.beside(order.stopsOf(scope), place) case final next?) {
          _enter(next, order);
          if (_primary != null) {
            return;
          }
        }
      }
      if (scope.canRequestFocus) {
        _setPrimary(scope);
        return;
      }
    }
  }

  // the elements from that of the primary focus up to the top of the
  // tree, and their slots, as the last flush found them: where a node
  // removed with the focus was
  final _placePath = <Element>[];
  final _placeSlots = <Object?>[];

  void _recordPlace() {
    _placePath.clear();
    _placeSlots.clear();
    final primary = _primary;
    final element = primary?._element;
    if (element == null || !primary!._active) {
      return;
    }
    _placePath.add(element);
    _placeSlots.add(element.slot);
    element.visitAncestorElements((e) {
      _placePath.add(e);
      _placeSlots.add(e.slot);
      return true;
    });
  }

  /// Where [node] is, or was before it left the tree with the focus.
  _Place? _placeOf(FocusNode node) {
    final element = node._element;
    if (element == null) {
      return null;
    }
    if (node._active) {
      return _Place(element);
    }
    if (_placePath.isEmpty || !identical(_placePath.first, element)) {
      return null;
    }
    // the top of the subtree removed with it, whose parent is still there
    var top = element;
    element.visitRetainedAncestors((e) {
      top = e;
      return true;
    });
    for (var i = 0; i + 1 < _placePath.length; i++) {
      if (identical(_placePath[i], top)) {
        final slot = _placeSlots[i];
        return switch (slot) {
          IndexedSlot<Element?>(:final index, :final value) => _Place.gap(
            _placePath[i + 1],
            after: value,
            index: index,
          ),
          _ => _Place.gap(_placePath[i + 1]),
        };
      }
    }
    return null;
  }

  void _queueAutofocus(FocusNode node) {
    _autofocus.add(node);
    _scheduleFlush();
  }

  bool _traverse(FocusNode from, {required bool forward}) {
    final scope = from.nearestScope;
    final root = scope?._element;
    if (scope == null || root == null) {
      return false;
    }
    final order = _TreeOrder(root);
    final stops = order.stopsOf(scope);
    if (stops.isEmpty) {
      return false;
    }
    final i = stops.indexOf(from);
    final out = scope.leaveTo;
    if (out != null && out._attached && out._active && out._element != null) {
      final atEnd = i >= 0
          ? i == (forward ? stops.length - 1 : 0)
          : forward
          ? !stops.any((s) => order.compare(from, s) < 0)
          : !stops.any((s) => order.compare(s, from) < 0);
      if (atEnd) {
        final target = _leaveTarget(out, forward: forward);
        if (target != null) {
          _enter(target, _TreeOrder(target.nearestScope!._element!));
          return true;
        }
      }
    }
    final FocusNode next;
    if (i >= 0) {
      next = stops[(i + (forward ? 1 : -1)) % stops.length];
    } else if (forward) {
      next = stops.firstWhere(
        (s) => order.compare(from, s) < 0,
        orElse: () => stops.first,
      );
    } else {
      next = stops.lastWhere(
        (s) => order.compare(s, from) < 0,
        orElse: () => stops.last,
      );
    }
    _enter(next, order);
    return true;
  }

  /// The stop of [out]'s scope Tab leaves to from a scope that
  /// [FocusScopeNode.leaveTo] [out]: the first after the nodes below
  /// [out], or, backwards, the last below it, else the last before it.
  FocusNode? _leaveTarget(FocusNode out, {required bool forward}) {
    final scope = out.nearestScope;
    final root = scope?._element;
    if (scope == null || root == null) {
      return null;
    }
    final order = _TreeOrder(root);
    final stops = order.stopsOf(scope);
    bool below(FocusNode s) {
      for (var n = s._parent; n != null; n = n._parent) {
        if (identical(n, out)) {
          return true;
        }
      }
      return false;
    }

    if (forward) {
      for (final s in stops) {
        if (order.compare(out, s) < 0 && !below(s)) {
          return s;
        }
      }
      return null;
    }
    final inside = stops.where(below);
    if (inside.isNotEmpty) {
      return inside.last;
    }
    final before = stops.where((s) => order.compare(s, out) < 0);
    return before.isEmpty ? null : before.last;
  }

  /// Focuses [node]; a scope the node it focused last, else its first.
  void _enter(FocusNode node, _TreeOrder order) {
    if (node is FocusScopeNode && node.focusedChild == null) {
      final stops = order.stopsOf(node);
      if (stops.isNotEmpty) {
        _enter(stops.first, order);
        return;
      }
    }
    if (!node._disposed) {
      node.requestFocus();
    }
  }
}

/// Where the primary focus is: [element], or, after the subtree it was
/// in left the tree, a gap among the children of [element] where the top
/// of that subtree was, right after [after] while that is still one of
/// them, else at [index].
final class _Place {
  _Place(this.element) : gap = false, after = null, index = null;

  _Place.gap(this.element, {this.after, this.index}) : gap = true;

  final Element element;
  final bool gap;
  final Element? after;
  final int? index;
}

/// The order of the tree below [root]: an element before the elements
/// below it and after those of the siblings before it.
final class _TreeOrder {
  _TreeOrder(this.root);

  final Element root;

  // the elements from below the root down to each element; null for one
  // not below it
  final _paths = Map<Element, List<Element>?>.identity();

  /// The stop of [stops], in order, right after [place], else the one
  /// right before it.
  FocusNode? beside(List<FocusNode> stops, _Place place) {
    final at = _path(place.element);
    if (at == null) {
      return null;
    }
    FocusNode? before;
    for (final stop in stops) {
      final path = _path(stop._element!);
      if (path == null) {
        continue;
      }
      final side = place.gap ? _sideOfGap(path, at, place) : _compare(path, at);
      if (side > 0) {
        return stop;
      }
      before = stop;
    }
    return before;
  }

  /// Whether the element at [path] is before (negative) or after
  /// (positive) the gap of [place], below the element at [at].
  int _sideOfGap(List<Element> path, List<Element> at, _Place place) {
    var i = 0;
    while (i < path.length && i < at.length && identical(path[i], at[i])) {
      i++;
    }
    if (i == path.length) {
      // the element is the gap's parent or above it
      return -1;
    }
    if (i < at.length) {
      return _siblings(i == 0 ? root : at[i - 1], path[i], at[i]);
    }
    final parent = place.element;
    final child = path[i];
    final after = place.after;
    if (after != null && identical(_parentOf(after), parent)) {
      return identical(child, after) || _siblings(parent, child, after) < 0
          ? -1
          : 1;
    }
    if ((place.index, child.slot) case (
      final index?,
      IndexedSlot<Element?>(index: final j),
    )) {
      return j < index ? -1 : 1;
    }
    return 1;
  }

  static Element? _parentOf(Element element) {
    Element? parent;
    // a retained walk: [element] may be the removed node's previous
    // sibling, removed in the same frame
    element.visitRetainedAncestors((e) {
      parent = e;
      return false;
    });
    return parent;
  }

  /// The nodes of [scope] that Tab stops at, in order: those that can
  /// request focus and do not skip traversal, scopes inside it but not
  /// their nodes, nor the nodes below one whose descendants are not
  /// focusable.
  List<FocusNode> stopsOf(FocusScopeNode scope) {
    final stops = <FocusNode>[];
    // nothing above the scope keeps the focus from its nodes, as the focus
    // is in it or Tab enters it: their own flags tell
    void collect(FocusNode node) {
      if (!node._descendantsAreFocusable) {
        return;
      }
      for (final child in node._children) {
        if (!child._active || child._element == null) {
          continue;
        }
        if (child._canRequestFocus && !child.skipTraversal) {
          stops.add(child);
        }
        if (child is! FocusScopeNode) {
          collect(child);
        }
      }
    }

    collect(scope);
    return stops..sort(compare);
  }

  int compare(FocusNode a, FocusNode b) =>
      _compare(_path(a._element!) ?? const [], _path(b._element!) ?? const []);

  int _compare(List<Element> pa, List<Element> pb) {
    var i = 0;
    while (i < pa.length && i < pb.length && identical(pa[i], pb[i])) {
      i++;
    }
    if (i == pa.length) {
      return i == pb.length ? 0 : -1;
    }
    if (i == pb.length) {
      return 1;
    }
    return _siblings(i == 0 ? root : pa[i - 1], pa[i], pb[i]);
  }

  List<Element>? _path(Element element) {
    if (_paths.containsKey(element)) {
      return _paths[element];
    }
    if (identical(element, root)) {
      return _paths[element] = const <Element>[];
    }
    final path = [element];
    var below = false;
    // retained: a path of an element removed in this frame is still asked
    element.visitRetainedAncestors((e) {
      if (identical(e, root)) {
        below = true;
        return false;
      }
      path.add(e);
      return true;
    });
    return _paths[element] = below ? path.reversed.toList() : null;
  }

  /// The order of [a] and [b], children of [parent].
  static int _siblings(Element parent, Element a, Element b) {
    if (a.slot case IndexedSlot<Element?>(index: final i)) {
      if (b.slot case IndexedSlot<Element?>(index: final j)) {
        return i - j;
      }
    }
    var order = 0;
    parent.visitChildren((child) {
      if (order == 0) {
        if (identical(child, a)) {
          order = -1;
        } else if (identical(child, b)) {
          order = 1;
        }
      }
    });
    return order;
  }
}

/// Puts a [FocusNode] in the focus tree for [child], under the node of the
/// nearest [Focus] or [FocusScope] above it: [focusNode], or one of its
/// own.
///
/// The widgets below find the node with [Focus.of].
///
/// With [autofocus], the node gets the focus once mounted when its scope
/// has none yet. [onKeyEvent], [canRequestFocus], [skipTraversal],
/// [descendantsAreFocusable] and [debugLabel] configure the node, its own
/// with each new widget; a given [focusNode] only those that are not null.
/// Another [focusNode] takes the place of the one before, with the focus.
///
/// A panel that Tab stops at, focused at the start, which takes `r` while
/// it has the focus:
///
/// ```dart
/// Focus(
///   autofocus: true,
///   debugLabel: 'log',
///   onKeyEvent: (node, event) {
///     if (event.char == 'r') {
///       print('reload');
///       return KeyEventResult.handled;
///     }
///     return KeyEventResult.ignored;
///   },
///   child: const Text('log'),
/// )
/// ```
///
/// See also:
///
///  * `KeyBindings`, keys bound by name rather than read one by one.
///  * [FocusScope], a node that keeps Tab among those below it.
///  * `FocusBuilder`, which shows whether the focus is in a part of the
///    app.
final class Focus extends StatefulWidget {
  /// Puts [focusNode], or a node of its own, in the focus tree for
  /// [child].
  const Focus({
    required this.child,
    this.focusNode,
    this.autofocus = false,
    this.onFocusChange,
    this.onKeyEvent,
    this.canRequestFocus,
    this.skipTraversal,
    this.descendantsAreFocusable,
    this.takesText,
    this.debugLabel,
    super.key,
  });

  /// What is below the node in the focus tree.
  final Widget child;

  /// The node of this widget; the widget makes one, and disposes it, when
  /// none is given.
  final FocusNode? focusNode;

  /// Whether the node gets the focus once mounted, when its scope has
  /// none yet; false by default.
  final bool autofocus;

  /// Called with the node's [FocusNode.hasFocus] each time its focus
  /// changes: the node or one below it gains or loses the primary focus.
  /// To rebuild with the focus, a widget below reads [Focus.of] or a
  /// `FocusBuilder` shows it.
  final ValueChanged<bool>? onFocusChange;

  /// See [FocusNode.onKeyEvent].
  final FocusOnKeyEventCallback? onKeyEvent;

  /// See [FocusNode.canRequestFocus].
  final bool? canRequestFocus;

  /// See [FocusNode.skipTraversal].
  final bool? skipTraversal;

  /// See [FocusNode.descendantsAreFocusable].
  final bool? descendantsAreFocusable;

  /// See [FocusNode.takesText].
  final bool? takesText;

  /// See [FocusNode.debugLabel].
  final String? debugLabel;

  /// The node of the nearest [Focus] or [FocusScope] above [context]; the
  /// root scope's in an app, which puts one above it. The context depends
  /// on it: it is rebuilt when the node's [FocusNode.hasFocus] or
  /// [FocusNode.hasPrimaryFocus] changes. A [StateError] if there is none.
  static FocusNode of(BuildContext context) =>
      maybeOf(context) ??
      (throw StateError(
        'no Focus above ${context.widget.runtimeType}: an app puts one '
        'above it',
      ));

  /// The node [of] finds, if there is one; without [createDependency],
  /// [context] does not depend on it.
  static FocusNode? maybeOf(
    BuildContext context, {
    bool createDependency = true,
  }) =>
      (createDependency
              ? context.dependOnInheritedWidgetOfExactType<_FocusMarker>()
              : context.getInheritedWidgetOfExactType<_FocusMarker>())
          ?.node;

  @override
  State<Focus> createState() => _FocusState();
}

/// A [Focus] whose node is a [FocusScopeNode] ([node], or one of its
/// own): Tab and Shift+Tab stay among the nodes below it, and the one it
/// focused last gets the focus back.
///
/// A dialog's fields, which Tab goes round without leaving the dialog:
///
/// ```dart
/// const FocusScope(
///   autofocus: true,
///   child: Column(
///     children: [TextField(autofocus: true), TextField()],
///   ),
/// )
/// ```
final class FocusScope extends StatefulWidget {
  /// Puts [node], or a scope node of its own, in the focus tree for
  /// [child].
  const FocusScope({
    required this.child,
    this.node,
    this.autofocus = false,
    this.onFocusChange,
    this.onKeyEvent,
    this.canRequestFocus,
    this.skipTraversal,
    this.descendantsAreFocusable,
    this.debugLabel,
    super.key,
  });

  /// What is below the scope in the focus tree.
  final Widget child;

  /// See [Focus.focusNode].
  final FocusScopeNode? node;

  /// See [Focus.autofocus].
  final bool autofocus;

  /// See [Focus.onFocusChange].
  final ValueChanged<bool>? onFocusChange;

  /// See [FocusNode.onKeyEvent].
  final FocusOnKeyEventCallback? onKeyEvent;

  /// See [FocusNode.canRequestFocus].
  final bool? canRequestFocus;

  /// See [FocusNode.skipTraversal].
  final bool? skipTraversal;

  /// See [FocusNode.descendantsAreFocusable].
  final bool? descendantsAreFocusable;

  /// See [FocusNode.debugLabel].
  final String? debugLabel;

  /// The scope of the node [Focus.of] finds ([FocusNode.nearestScope]).
  static FocusScopeNode of(BuildContext context) =>
      Focus.of(context).nearestScope ??
      (throw StateError(
        'no FocusScope above ${context.widget.runtimeType}: an app puts '
        'one above it',
      ));

  @override
  State<FocusScope> createState() => _FocusScopeState();
}

/// What [Focus] and [FocusScope] share: the node, attached as the element
/// is mounted, moved and removed, and rebuilt with its focus. A state of a
/// widget of its own that is a node of the focus tree takes it too, as the
/// state of a control does, without a [Focus] between. Hidden from the
/// library's exports.
mixin FocusNodeOwner<W extends StatefulWidget, N extends FocusNode>
    on State<W> {
  late N _node;

  /// The node: the one given, or its own.
  N get node => _node;
  N? _own;
  var _attachedOnce = false;

  /// The node the widget gives, or null for one of its own.
  N? get givenNode => null;

  /// A node of its own: where [givenNode] is null, which is told by
  /// whoever overrides it; a state whose node is always given has none.
  N createNode() => throw StateError('$runtimeType gives no node of its own');

  /// Whether it asks for the focus as it is first mounted.
  bool get nodeAutofocus => false;

  /// Told as the focus of the node or of one below it changes.
  ValueChanged<bool>? get nodeOnFocusChange => null;

  /// What is below the node.
  Widget get nodeChild;

  /// The node's [FocusNode.onKeyEvent], where it is not null.
  FocusOnKeyEventCallback? get nodeOnKeyEvent => null;

  /// The node's [FocusNode.canRequestFocus], where it is not null.
  bool? get nodeCanRequestFocus => null;

  /// The node's [FocusNode.skipTraversal], where it is not null.
  bool? get nodeSkipTraversal => null;

  /// The node's [FocusNode.descendantsAreFocusable], where it is not null.
  bool? get nodeDescendantsAreFocusable => null;

  /// The node's [FocusNode.takesText], where it is not null.
  bool? get nodeTakesText => null;

  /// The node's [FocusNode.debugLabel], where it is not null.
  String? get nodeDebugLabel => null;

  /// Whether what is below is told this node as the nearest one of the
  /// focus tree (`Focus.of`): false for a control whose node only the layer
  /// right below it finds ([nodeParent]), which marks it for what is below.
  bool get nodeMarks => true;

  /// The node this one is the child of, where the widget is told it and
  /// does not look for it above: a layer of a control that is a node of
  /// its own and marks nothing.
  FocusNode? get nodeParent => null;

  @override
  void initState() {
    super.initState();
    _node = givenNode ?? (_own = createNode());
    _configure();
    _node.addListener(_changed);
  }

  void _configure() {
    final node = _node;
    if (identical(node, _own)) {
      node
        ..onKeyEvent = nodeOnKeyEvent
        ..canRequestFocus = nodeCanRequestFocus ?? true
        ..skipTraversal = nodeSkipTraversal ?? false
        ..descendantsAreFocusable = nodeDescendantsAreFocusable ?? true
        ..takesText = nodeTakesText ?? false
        ..debugLabel = nodeDebugLabel;
      return;
    }
    if (nodeOnKeyEvent case final onKeyEvent?) {
      node.onKeyEvent = onKeyEvent;
    }
    if (nodeCanRequestFocus case final canRequestFocus?) {
      node.canRequestFocus = canRequestFocus;
    }
    if (nodeSkipTraversal case final skipTraversal?) {
      node.skipTraversal = skipTraversal;
    }
    if (nodeDescendantsAreFocusable case final descendantsAreFocusable?) {
      node.descendantsAreFocusable = descendantsAreFocusable;
    }
    if (nodeTakesText case final takesText?) {
      node.takesText = takesText;
    }
    if (nodeDebugLabel case final debugLabel?) {
      node.debugLabel = debugLabel;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _node._attach(
      context as Element,
      nodeParent ??
          context.dependOnInheritedWidgetOfExactType<_FocusMarker>()?.node,
    );
    if (!_attachedOnce) {
      _attachedOnce = true;
      if (nodeAutofocus) {
        _node._manager?._queueAutofocus(_node);
      }
    }
  }

  @override
  void didUpdateWidget(W oldWidget) {
    super.didUpdateWidget(oldWidget);
    final given = givenNode;
    final old = _node;
    if (!identical(given ?? _own, old)) {
      final next = given ?? (_own = createNode());
      old.removeListener(_changed);
      next._replace(old);
      _node = next..addListener(_changed);
      if (identical(old, _own)) {
        _own = null;
        old.dispose();
      }
    }
    _configure();
    if (nodeParent case final parent? when !identical(parent, _node._parent)) {
      _node._attach(context as Element, parent);
    }
  }

  @override
  void deactivate() {
    _node._deactivate();
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _node._activate();
  }

  @override
  void dispose() {
    _node
      ..removeListener(_changed)
      .._detach();
    _own?.dispose();
    super.dispose();
  }

  void _changed() {
    nodeOnFocusChange?.call(_node.hasFocus);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) => nodeMarks
      ? _FocusMarker(
          node: _node,
          hasFocus: _node.hasFocus,
          hasPrimaryFocus: _node.hasPrimaryFocus,
          child: nodeChild,
        )
      : nodeChild;
}

final class _FocusState extends State<Focus>
    with FocusNodeOwner<Focus, FocusNode> {
  @override
  bool? get nodeTakesText => widget.takesText;

  @override
  FocusNode? get givenNode => widget.focusNode;

  @override
  FocusNode createNode() => FocusNode();

  @override
  bool get nodeAutofocus => widget.autofocus;

  @override
  ValueChanged<bool>? get nodeOnFocusChange => widget.onFocusChange;

  @override
  Widget get nodeChild => widget.child;

  @override
  FocusOnKeyEventCallback? get nodeOnKeyEvent => widget.onKeyEvent;

  @override
  bool? get nodeCanRequestFocus => widget.canRequestFocus;

  @override
  bool? get nodeSkipTraversal => widget.skipTraversal;

  @override
  bool? get nodeDescendantsAreFocusable => widget.descendantsAreFocusable;

  @override
  String? get nodeDebugLabel => widget.debugLabel;
}

final class _FocusScopeState extends State<FocusScope>
    with FocusNodeOwner<FocusScope, FocusScopeNode> {
  @override
  FocusScopeNode? get givenNode => widget.node;

  @override
  FocusScopeNode createNode() => FocusScopeNode();

  @override
  bool get nodeAutofocus => widget.autofocus;

  @override
  ValueChanged<bool>? get nodeOnFocusChange => widget.onFocusChange;

  @override
  Widget get nodeChild => widget.child;

  @override
  FocusOnKeyEventCallback? get nodeOnKeyEvent => widget.onKeyEvent;

  @override
  bool? get nodeCanRequestFocus => widget.canRequestFocus;

  @override
  bool? get nodeSkipTraversal => widget.skipTraversal;

  @override
  bool? get nodeDescendantsAreFocusable => widget.descendantsAreFocusable;

  @override
  String? get nodeDebugLabel => widget.debugLabel;
}

/// What finds the node of a [Focus] from below, and rebuilds those that
/// depend on it when its focus changes.
final class _FocusMarker extends InheritedWidget {
  const _FocusMarker({
    required this.node,
    required this.hasFocus,
    required this.hasPrimaryFocus,
    required super.child,
  });

  final FocusNode node;
  final bool hasFocus;
  final bool hasPrimaryFocus;

  @override
  bool updateShouldNotify(_FocusMarker oldWidget) =>
      !identical(node, oldWidget.node) ||
      hasFocus != oldWidget.hasFocus ||
      hasPrimaryFocus != oldWidget.hasPrimaryFocus;
}

/// What [FocusManager.keysChanged] is.
final class _Notifier with ChangeNotifier {
  void _notify() => notifyListeners();
}

/// A walk of [FocusManager.keyPath] that is reused, not exported: [node] is
/// where it is, [next] steps on.
final class KeyWalk {
  KeyWalk._([this._node]);

  FocusNode? _node;
  ({FocusNode from, FocusNode to})? _skip;

  /// The node the walk is at; null once past the last.
  FocusNode? get node => _node;

  /// Steps to the next node of the path, and returns it.
  FocusNode? next() {
    final n = _node;
    if (n == null) {
      return null;
    }
    var skip = _skip;
    skip ??= _skip = n._keysSkip?.call();
    final parent = n._parent;
    return _node = skip != null && identical(parent, skip.from)
        ? skip.to
        : parent;
  }

  /// Gives the walk back to [manager] to be reused.
  void end(FocusManager manager) {
    manager._spare = this;
    _node = null;
    _skip = null;
  }
}

final class _KeyPath extends Iterable<FocusNode> {
  _KeyPath(this._manager);

  final FocusManager _manager;

  @override
  Iterator<FocusNode> get iterator => _KeyPathIterator(_manager);
}

final class _KeyPathIterator implements Iterator<FocusNode> {
  _KeyPathIterator(this._manager);

  final FocusManager _manager;
  KeyWalk? _walk;
  FocusNode? _current;

  @override
  FocusNode get current => _current!;

  @override
  bool moveNext() {
    final KeyWalk walk;
    if (_walk case final started?) {
      walk = started;
      _current = walk.next();
    } else {
      // the start is read at the first step, as a generator's body is
      walk = _walk = KeyWalk._(_manager._keyPathStart());
      _current = walk.node;
    }
    return _current != null;
  }
}
