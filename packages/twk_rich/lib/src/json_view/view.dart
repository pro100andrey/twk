/// [JsonView], JSON and Dart values as a tree that folds, its
/// [JsonController], [jsonPath] that names where a value is, and
/// [jsonLines], the same look as lines of spans.
///
/// @docImport '../highlight/code_view.dart';
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;

import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart'
    show ClipboardPolicy, graphemeBoundaries;

import '../document/document.dart';
import '../highlight/syntax_theme.dart';
import '../viewport/viewport.dart';

part 'json_document.dart';
part 'nodes.dart';

// Examples can assume:
// late Map<String, Object?> config;
// late String response;

/// What a search of a [JsonView] looks in.
enum JsonSearchScope {
  /// The keys of the objects.
  keysOnly,

  /// The values: what follows a key, and the entries of an array.
  valuesOnly,

  /// The keys and the values.
  both,
}

/// What reads and moves a [JsonView]: the [RichDocumentController] of the
/// viewport it shows (its scroll, its search, its selection), the objects
/// and arrays expanded and the value selected, both by path ([jsonPath]),
/// the filter of the keys, and the copies of a path and a value.
///
/// Those less than [expandedDepth] levels below the top are expanded as
/// it first meets a value; then each stays as the keys, a click or this
/// controller left it, by path, while the value changes around it. Without
/// a view, [expandAll] waits for one, and [selectedValue] is null.
///
/// One view at a time has it: given to one built in place of its view, it
/// goes over to that one.
///
/// A view whose controller reveals a value and reads what is selected:
///
/// ```dart
/// final controller = JsonController(expandedDepth: 0)
///   ..reveal(r'$.scripts[0]');
/// final view = JsonView(value: config, controller: controller);
/// // later, as the selection changes
/// print('${controller.selectedPath}: ${controller.selectedValue}');
/// ```
final class JsonController extends RichDocumentController {
  /// Expands what is less than [expandedDepth] levels below the top: the
  /// top object or array alone, by default. A search looks in [searchScope].
  JsonController({
    this.expandedDepth = 1,
    JsonSearchScope searchScope = JsonSearchScope.both,
    super.stickToEnd,
    super.selectionArea,
    super.regexTimeout,
    super.regexInWorker,
  }) : _scope = searchScope;

  /// How many levels from the top are expanded as the view first shows a
  /// value: 0 for none.
  final int expandedDepth;

  final _hosts = ControllerHost<_JsonViewState>();

  // the paths of the objects and arrays expanded
  final _expanded = <String>{};

  // the paths of the strings shown whole
  final _whole = <String>{};

  // what is selected: a path, or the _Close of the one a row closes
  Object? _selected;

  // whether the row selected is to be scrolled to
  var _follow = false;

  var _started = false;
  var _expandAll = false;
  JsonSearchScope _scope;

  // what was expanded before a search expanded the ways to its matches
  Set<String>? _beforeSearch;

  _JsonViewState? get _state => _hosts.host;

  /// What a search of the view looks in. Not for a regular expression,
  /// which matches whole rows.
  JsonSearchScope get searchScope => _scope;
  set searchScope(JsonSearchScope value) {
    if (value != _scope) {
      _scope = value;
      _state?._relay();
      notifyListeners();
    }
  }

  /// The paths of the objects and arrays that are expanded.
  Set<String> get expandedNodes => UnmodifiableSetView(_expanded);

  /// The path of the value selected; null for none.
  ///
  /// The row that closes an object or array selects its path.
  String? get selectedPath => switch (_selected) {
    final String path => path,
    _Close(:final path) => path,
    _ => null,
  };

  /// The value selected, as it was given (not its `toJson()`); null for
  /// none, without a view, and for a value that is null.
  Object? get selectedValue {
    final path = selectedPath;
    return path == null ? null : _state?._find(path)?.raw;
  }

  /// Whether the object or array at [path] is expanded.
  bool isExpanded(String path) => _expanded.contains(path);

  /// Expands every object and array; without a view, the first value one
  /// shows.
  void expandAll() {
    final root = _state?._root;
    if (root == null) {
      _expandAll = true;
      return;
    }
    _expanded.addAll(_containers(root));
    _changed();
  }

  /// Collapses every object and array; the top one is selected where the
  /// value selected was below it.
  void collapseAll() {
    _expandAll = false;
    final root = _state?._root;
    if (root != null && selectedPath != null && selectedPath != root.path) {
      _selected = root.path;
    }
    _expanded.clear();
    _changed();
  }

  /// Folds the object or array at [path] when it is expanded, expands it
  /// when it is not.
  void toggle(String path) {
    final node = _state?._find(path);
    if (node != null) {
      _state?._toggleNode(node);
    } else if (!_expanded.remove(path)) {
      _expanded.add(path);
    }
  }

  /// Selects the value at [path] and expands those above it, so that it
  /// shows; the view scrolls to it.
  void reveal(String path) {
    final root = _state?._rootName ?? path.substring(0, _rootEnd(path));
    _expanded.addAll(_ancestorsOf(path, root));
    _selected = path;
    _follow = true;
    _changed();
  }

  /// The text that filters the keys: the objects' entries whose keys
  /// match ([fuzzyMatch]) show, with what is below them and the objects
  /// above them, expanded, the best match selected; empty for none.
  /// Setting it opens the view's field, empty closes it and puts back what
  /// was expanded.
  String get filter => _state?._query ?? _givenFilter;
  set filter(String value) {
    _givenFilter = value;
    _state?._setFilter(value);
  }

  var _givenFilter = '';

  /// Copies the path of the value selected to the clipboard of the
  /// terminal, as `c` does; whether it was copied.
  bool copyPath() => _state?._copyPath() ?? false;

  /// Copies the value selected as JSON, indented, as `y` does; whether it
  /// was copied.
  bool copyValue() => _state?._copyValue() ?? false;

  /// A search for what [query] says, which expands the objects and arrays
  /// above the values that match, so that `n` and `N` reach them; empty
  /// puts back what was expanded.
  @override
  set searchQuery(DocSearchQuery query) {
    _state?._prepareSearch(query);
    super.searchQuery = query;
  }

  /// Where the root name ends in [path]: at its first `.` or `[`.
  static int _rootEnd(String path) {
    for (var i = 0; i < path.length; i++) {
      final c = path.codeUnitAt(i);
      if (c == 0x2E || c == 0x5B) {
        return i;
      }
    }
    return path.length;
  }

  /// The paths of [root] and the objects and arrays with entries below it,
  /// to [depth] levels below the top when given.
  static List<String> _containers(_Node root, [int? depth]) {
    final keys = <String>[];
    final stack = [root];
    while (stack.isNotEmpty) {
      final node = stack.removeLast();
      if (!node.hasEntries || (depth != null && node.depth >= depth)) {
        continue;
      }
      keys.add(node.path);
      stack.addAll(node.entries);
    }
    return keys;
  }

  /// A view shows [root]: the first value shown is expanded to
  /// [expandedDepth] and selected at its top.
  void _shown(_Node root) {
    if (!_started) {
      _started = true;
      _expanded.addAll(_containers(root, expandedDepth));
      _selected ??= root.path;
    }
    if (_expandAll) {
      _expandAll = false;
      _expanded.addAll(_containers(root));
    }
  }

  /// Selects the row [key], which the view scrolls to.
  void _select(Object key) {
    _selected = key;
    _follow = true;
    notifyListeners();
  }

  /// The view's rows are made again, and the listeners told.
  void _changed() {
    _state?._relay();
    notifyListeners();
  }

  void _tell() => notifyListeners();

  void _toggleWhole(_Node node) {
    if (!_whole.remove(node.path)) {
      _whole.add(node.path);
    }
    _state?._rows.touched(node);
    notifyListeners();
  }

  /// [state] serves the controller, in place of the view that did.
  void _attach(_JsonViewState state) => _hosts.attach(state);

  /// [state] lets go of the controller.
  void _detach(_JsonViewState state) => _hosts.detach(state);

  @override
  void dispose() {
    _hosts.dispose();
    super.dispose();
  }
}

/// A JSON document or a Dart value as a tree: each object and array a row
/// that folds, its entries below it, indented and joined to it by guides,
/// and a row that closes it; each value in the style of its kind in
/// [theme], keys, strings, numbers, `true`, `false` and `null` and
/// brackets apart.
///
/// ```text
/// ▾ {
/// ├── "name": "twk",
/// ├─▸ "dependencies": { 4 keys },
/// ├─▾ "scripts": [
/// │ ├── "quick",
/// │ ├── "handover"
/// │ └── ]
/// └── }
/// ```
///
/// [value] is a [Map], a [List] (a [Set] shows as one), a [String], a
/// [num], a [bool] or null; any other object shows as what its `toJson()`
/// gives, or else as its `toString()` in a string; a value inside itself
/// shows as `<cycle>`. [JsonView.parse] shows JSON text, or the
/// [FormatException] it fails with and the place in it. A collapsed object
/// shows how many keys it has (`{ 4 keys }`), an array how many items
/// (`[ 2 items ]`). [sortKeys] orders an object's keys, which are
/// otherwise in the map's order; a string longer than [maxStringLength]
/// characters is cut with `…` until Enter shows it whole.
///
/// The rows are the items of a [RichViewport] that scrolls (the wheel, the
/// scrollbars, and Shift+Left and Shift+Right along a value too wide for
/// its row): only the rows in view are built, and a tree of any size costs
/// the list of the rows it shows. The guides and the expander are the
/// chrome of a row, kept in place as a long value scrolls under them; the
/// text of a row is what a copy takes of it. With the focus, hinted for a
/// `KeyHintsBar`, a node of the tree is selected:
///
/// * Up and Down, Page Up and Page Down, Home and End move the selection,
///   Left folds the object or array selected, or moves to the one above it,
///   Right expands it, or moves into it; `+` and `-` expand and fold it,
///   and `*` expands it and everything below it;
/// * Enter and Space fold the object or array selected, or show a string
///   cut whole and cut it again;
/// * `c` copies the path of the value selected ([jsonPath], from
///   [rootName]) to the clipboard and calls [onPathCopied] with it; `y`
///   copies the value as JSON, indented (both through [clipboardPolicy]:
///   a copy over what it allows on the wire writes nothing and calls
///   [onCopyRefused]);
/// * `/` searches the rows' text, as in any [RichViewport] (`n` and `N`
///   move between the matches, which expand the objects and arrays above
///   them); [JsonController.searchScope] says whether it looks in the
///   keys, the values or both;
/// * `f` opens a field at the bottom whose text filters the keys, as a
///   `CommandPalette` does ([fuzzyMatch]): the objects' entries whose keys
///   match show, with what is below them, and the objects above them,
///   expanded, the characters found standing out; the best match is
///   selected. Enter goes back to the tree, the filter kept, Escape clears
///   it and puts back what was expanded.
///
/// The mouse: a click on a row selects it, on its guides and expander
/// folds or expands it, on a string that is a web address calls
/// [onUrlTap] (the terminal opens it as a hyperlink where the app does not
/// take it); a drag selects text, and below a [SelectionArea] it is copied
/// as the rows read, one line each, without the guides.
///
/// What is expanded and selected is [controller]'s, by path; one of its
/// own when null, which expands the top value only. It takes all the room
/// it is given, which must be bounded, unless [mode] is
/// [RichScrollMode.inline].
///
/// An API's response, its keys in order:
///
/// ```dart
/// JsonView.parse(response, sortKeys: true, autofocus: true)
/// ```
///
/// See also:
///
///  * [jsonLines], the same look as lines of text, for a program's output.
///  * [CodeView], JSON as text, highlighted.
final class JsonView extends StatefulWidget {
  /// Shows [value] as a tree.
  const JsonView({
    required this.value,
    super.key,
    this.controller,
    this.rootName = r'$',
    this.onPathCopied,
    this.onCopyRefused,
    this.onUrlTap,
    this.clipboardPolicy = ClipboardPolicy.standard,
    this.theme,
    this.sortKeys = false,
    this.maxStringLength = 200,
    this.mode = RichScrollMode.viewport,
    this.pool,
    this.focusNode,
    this.autofocus = false,
  }) : source = null;

  /// Shows the JSON value [source] is the text of, or where it is not one
  /// the [FormatException] [jsonDecode] fails with, and the line and column
  /// where.
  const JsonView.parse(
    String this.source, {
    super.key,
    this.controller,
    this.rootName = r'$',
    this.onPathCopied,
    this.onCopyRefused,
    this.onUrlTap,
    this.clipboardPolicy = ClipboardPolicy.standard,
    this.theme,
    this.sortKeys = false,
    this.maxStringLength = 200,
    this.mode = RichScrollMode.viewport,
    this.pool,
    this.focusNode,
    this.autofocus = false,
  }) : value = null;

  /// The value shown; null for the text of [source].
  final Object? value;

  /// The JSON text shown, given to [JsonView.parse]; null for [value].
  final String? source;

  /// What reads and moves the view: what is expanded and selected, its
  /// scroll and its search; null for one of its own.
  final JsonController? controller;

  /// The first segment of the paths: `$` by default.
  final String rootName;

  /// Called with the path `c` copied.
  final void Function(String path)? onPathCopied;

  /// Called with the text `c` or `y` could not copy because it is over
  /// [clipboardPolicy] on the wire: nothing was put on the clipboard.
  final void Function(String text)? onCopyRefused;

  /// Called with the address of a string that is a web address (`http` or
  /// `https`, no blanks in it) a click on it (the left button pressed and
  /// released on the same cell of its text) hit. The address is a hyperlink
  /// besides, which the terminal opens.
  final void Function(String url)? onUrlTap;

  /// What a copy by `c`, `y` or Ctrl+C may be on the wire (OSC 52).
  final ClipboardPolicy clipboardPolicy;

  /// The styles of the kinds of values; null for the one at its place
  /// ([SyntaxTheme.of]).
  final SyntaxTheme? theme;

  /// Whether the keys of objects show in order rather than the map's.
  final bool sortKeys;

  /// How many characters of a string show until Enter shows it whole; null
  /// for all of them.
  final int? maxStringLength;

  /// How the view takes room: a window of its own room that scrolls
  /// ([RichScrollMode.viewport]), or as tall as its rows, for a scrollable
  /// around it ([RichScrollMode.inline]).
  final RichScrollMode mode;

  /// The pool of painters the rows are drawn with, kept by the caller;
  /// null makes one.
  final PainterPool? pool;

  /// See [Focus.focusNode].
  final FocusNode? focusNode;

  /// See [Focus.autofocus].
  final bool autofocus;

  @override
  State<JsonView> createState() => _JsonViewState();
}

/// What no match of a search was found in.
final class _AnyMatch implements MatchSink {
  var found = false;

  @override
  void add(int itemIndex, int paneId, int utf16Start, int utf16Length) =>
      found = true;
}

final class _JsonViewState extends State<JsonView> {
  /// What the viewport shows.
  final _rows = _JsonRows();

  JsonController? _own;
  FocusNode? _ownNode;
  final _field = TextEditingController();
  final _fieldNode = FocusNode();

  JsonController get _controller =>
      widget.controller ?? (_own ??= JsonController());

  FocusNode get _node => widget.focusNode ?? (_ownNode ??= FocusNode());

  // the value shown, what it was made from, and the error of a parse
  _Node? _root;
  bool? _madeFromSource;
  Object? _madeFrom;
  String? _madeWith;
  bool? _madeSorted;
  FormatException? _error;

  String get _rootName => widget.rootName;

  // the filter: null while there is none; the keys of the rows it keeps,
  // those it matched with the positions of the characters found, and the
  // paths expanded before it
  String? _query;
  Set<Object> _keep = const {};
  Map<Object, List<int>> _matches = const {};
  Set<String>? _before;

  // whether the field is to take the focus once built
  var _focusField = false;

  // the left button's press that may be a click, and the count of its clicks
  (int, int)? _pressed;
  var _multi = MultiClick();
  var _clicks = 1;

  // whether the rows are to be made again by the next build
  var _relayNext = false;

  @override
  void initState() {
    super.initState();
    _make();
    _controller
      .._attach(this)
      ..addListener(_changed);
    _node.addListener(_changed);
    _fieldNode.addListener(_changed);
    if (_controller._givenFilter.isNotEmpty) {
      _setFilter(_controller._givenFilter);
    }
  }

  @override
  void didUpdateWidget(JsonView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.controller, oldWidget.controller)) {
      (oldWidget.controller ?? _own)
        ?..removeListener(_changed)
        .._detach(this);
      _controller
        .._attach(this)
        ..addListener(_changed);
      _madeFromSource = null;
      _madeFrom = null;
      _root = null;
    }
    if (!identical(widget.focusNode, oldWidget.focusNode)) {
      (oldWidget.focusNode ?? _ownNode)?.removeListener(_changed);
      _node.addListener(_changed);
    }
    _make();
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_changed)
      .._detach(this);
    _node.removeListener(_changed);
    _own?.dispose();
    _ownNode?.dispose();
    _field.dispose();
    _fieldNode.dispose();
    _rows.dispose();
    _multi.cancel();
    super.dispose();
  }

  // whether the rows are being brought up to date by a build, whose
  // changes of the document the view is not to be told of
  var _building = false;

  void _changed() {
    if (!_building) {
      setState(() {});
    }
  }

  /// The rows are made again by the next build, or now where they are
  /// there: what is expanded changed, and a selection that was in what is
  /// gone moves to the object above it.
  void _relay() {
    _rows.relayOut();
    _fixSelection();
  }

  /// Makes the tree of the value anew when what it is made from changed.
  void _make() {
    final w = widget;
    final fromSource = w.source != null;
    final from = fromSource ? w.source : w.value;
    if (_root != null || _error != null) {
      if (fromSource == _madeFromSource &&
          (fromSource ? from == _madeFrom : identical(from, _madeFrom)) &&
          w.rootName == _madeWith &&
          w.sortKeys == _madeSorted) {
        return;
      }
    }
    _madeFromSource = fromSource;
    _madeFrom = from;
    _madeWith = w.rootName;
    _madeSorted = w.sortKeys;
    _error = null;
    var value = w.value;
    if (w.source case final source?) {
      try {
        value = jsonDecode(source);
      } on FormatException catch (error) {
        _error = error;
        _root = null;
        return;
      }
    }
    _root = _Node(
      null,
      null,
      value,
      w.rootName,
      last: true,
      sortKeys: w.sortKeys,
    );
    _controller._shown(_root!);
    if (_query != null) {
      _filter(_query!);
    }
  }

  /// The node at [path]; null for none.
  _Node? _find(String path) {
    var node = _root;
    if (node == null) {
      return null;
    }
    if (path == node.path) {
      return node;
    }
    final above = _ancestorsOf(path, node.path);
    if (above.isEmpty) {
      return null;
    }
    for (final step in [...above.skip(1), path]) {
      final next = node!.childAtPath(step);
      if (next == null) {
        return null;
      }
      node = next;
    }
    return node;
  }

  /// The row of the node selected; -1 for none.
  int _selectedIndex() {
    final key = _controller._selected;
    if (key == null) {
      return -1;
    }
    return _rows.indexOfKey(key) ??
        (key is _Close ? _rows.indexOfKey(key.path) : null) ??
        -1;
  }

  /// The node selected, as a row of the tree; null for none.
  _Node? get _selected {
    final i = _selectedIndex();
    return i < 0 ? null : _rows.rows[i];
  }

  /// Makes what is selected a row that is there: the object above a
  /// value that is gone, the object a row closed that has no entries now.
  void _fixSelection() {
    final root = _root;
    final c = _controller;
    final key = c._selected;
    if (root == null || key == null || _rows.indexOfKey(key) != null) {
      return;
    }
    final path = switch (key) {
      final String path => path,
      _Close(:final path) => path,
      _ => root.path,
    };
    if (key is _Close && _rows.indexOfKey(path) != null) {
      c._selected = path;
      return;
    }
    var node = _find(path);
    if (node == null) {
      // a path that names nothing stays selected, as [reveal] left it
      return;
    }
    while (node != null && _rows.indexOfKey(node.key) == null) {
      node = node.parent;
    }
    c._selected = (node ?? root).key;
  }

  /// The children of [node] the filter keeps.
  Iterable<_Node> _childrenOf(_Node node) {
    final children = node.children;
    if ((_query?.isEmpty ?? true) || _below(node)) {
      return children;
    }
    return [
      for (final child in children)
        if (child.closes != null || _keep.contains(child.key)) child,
    ];
  }

  /// Whether [node] is a match of the filter or below one.
  bool _below(_Node node) {
    for (_Node? n = node; n != null; n = n.parent) {
      if (_matches.containsKey(n.key)) {
        return true;
      }
    }
    return false;
  }

  /// Filters the keys by [query]: keeps those that match and those above
  /// them, expanded, and selects the best match.
  void _filter(String query) {
    final root = _root;
    if (root == null) {
      return;
    }
    final c = _controller;
    _before ??= {...c._expanded};
    final keep = <Object>{};
    final expand = <String>{};
    final matches = <Object, List<int>>{};
    _Node? best;
    var bestScore = -1;
    if (query.isNotEmpty) {
      final stack = [root];
      while (stack.isNotEmpty) {
        final node = stack.removeLast();
        if (node.keyText case final key?) {
          if (fuzzyMatch(query, key) case final match?) {
            matches[node.key] = match.positions;
            if (match.score > bestScore) {
              bestScore = match.score;
              best = node;
            }
            for (_Node? n = node; n != null && keep.add(n.key); n = n.parent) {}
            for (
              var n = node.parent;
              n != null && expand.add(n.path);
              n = n.parent
            ) {}
          }
        }
        stack.addAll(node.entries.toList().reversed);
      }
    }
    _keep = keep;
    _matches = matches;
    c._expanded.addAll(expand);
    if (best != null) {
      c
        .._selected = best.key
        .._follow = true;
    }
    _relayNext = true;
  }

  /// Opens the filter's field with [text], or gives it the focus.
  void _setFilter(String text) {
    if (text.isEmpty && _query != null && !_fieldNode.hasFocus) {
      _closeFilter();
      return;
    }
    if (_query == null) {
      if (text.isEmpty) {
        return;
      }
      _query = text;
      _field.text = text;
      _focusField = true;
      _filter(text);
      _relay();
      if (mounted) {
        setState(() {});
      }
    } else {
      _field.text = text;
      _typed(text);
    }
  }

  /// Opens the filter's field, or gives it the focus.
  void _openFilter() {
    if (_query == null) {
      setState(() {
        _query = '';
        _focusField = true;
      });
      _filter('');
      _relay();
    } else {
      _fieldNode.requestFocus();
    }
  }

  /// Takes the filter away and puts back what was expanded, the value
  /// selected showing.
  void _closeFilter() {
    final before = _before;
    final selected = _controller.selectedPath;
    setState(() {
      _query = null;
      _keep = const {};
      _matches = const {};
      _before = null;
    });
    _field.clear();
    final c = _controller;
    if (before != null) {
      c._expanded
        ..clear()
        ..addAll(before);
    }
    if (selected != null) {
      c._expanded.addAll(_ancestorsOf(selected, _rootName));
    }
    c._follow = true;
    _relay();
    c._tell();
    if (_node.canRequestFocus) {
      _node.requestFocus();
    }
  }

  void _typed(String text) {
    setState(() => _query = text);
    _filter(text);
    _relay();
    _controller._tell();
  }

  void _submitted(String text) {
    if (text.isEmpty) {
      _closeFilter();
    } else {
      _node.requestFocus();
    }
  }

  /// Expands the objects and arrays above what [query] matches, so that
  /// the search reaches it, and puts back what was expanded when it is
  /// empty.
  void _prepareSearch(DocSearchQuery query) {
    final c = _controller;
    final root = _root;
    if (query.isEmpty) {
      final before = c._beforeSearch;
      if (before != null) {
        c._beforeSearch = null;
        c._expanded
          ..clear()
          ..addAll(before);
        final selected = c.selectedPath;
        if (selected != null) {
          c._expanded.addAll(_ancestorsOf(selected, _rootName));
        }
        c._follow = true;
        _relay();
      }
      return;
    }
    if (root == null || query.mode == SearchMode.regex) {
      return;
    }
    final matcher = DocSearchMatcher(query);
    final scope = c._scope;
    final ways = <String>{};
    final stack = [root];
    final sink = _AnyMatch();
    final syntax = widget.theme ?? SyntaxTheme.of(context);
    while (stack.isNotEmpty) {
      final node = stack.removeLast();
      sink.found = false;
      if (scope != JsonSearchScope.valuesOnly && node.keyText != null) {
        matcher.scan(jsonEncode(node.keyText), 0, 0, sink);
      }
      if (!sink.found && scope != JsonSearchScope.keysOnly) {
        final text = StringBuffer();
        for (final span in _valueSpans(
          node,
          syntax,
          expanded: true,
          whole: c._whole.contains(node.path),
          maxStringLength: widget.maxStringLength,
        )) {
          text.write(span.text);
        }
        matcher.scan('$text', 0, 0, sink);
      }
      if (sink.found) {
        for (
          var n = node.parent;
          n != null && ways.add(n.path);
          n = n.parent
        ) {}
      }
      stack.addAll(node.entries);
    }
    final before = c._beforeSearch ??= {...c._expanded};
    final now = {...before, ...ways};
    if (now.length != c._expanded.length || !c._expanded.containsAll(now)) {
      c._expanded
        ..clear()
        ..addAll(now);
      _relay();
    }
  }

  /// Enter and Space: fold the object or array selected, or show a string
  /// whole or cut.
  void _activate([_Node? at]) {
    final node = at ?? _selected;
    if (node == null) {
      return;
    }
    final container = node.closes ?? node;
    if (container.hasEntries) {
      if (node.closes != null) {
        _controller._selected = container.key;
      }
      _toggleNode(container);
    } else if (node.cut(widget.maxStringLength)) {
      _controller._toggleWhole(node);
    }
  }

  /// Folds the object or array [container] when it is expanded, expands
  /// it when it is not.
  void _toggleNode(_Node container) {
    final c = _controller;
    if (!container.hasEntries) {
      return;
    }
    if (!c._expanded.remove(container.path)) {
      c._expanded.add(container.path);
    }
    _rows.folded(container);
    _fixSelection();
    c._tell();
  }

  void _expandBelow() {
    final node = _selected;
    if (node == null) {
      return;
    }
    final container = node.closes ?? node;
    _controller._expanded.addAll(JsonController._containers(container));
    _controller._changed();
  }

  void _setExpanded(bool expand) {
    final node = _selected;
    if (node == null) {
      return;
    }
    final container = node.closes ?? node;
    if (container.hasEntries &&
        _controller._expanded.contains(container.path) != expand) {
      if (node.closes != null) {
        _controller._selected = container.key;
      }
      _toggleNode(container);
    }
  }

  // ---------------------------------------------------------- the keys --

  void _selectAt(int i) {
    final n = _rows.itemCount;
    if (n == 0) {
      return;
    }
    _controller._select(_rows.keyAt(i.clamp(0, n - 1)));
  }

  void _move(int delta) {
    final i = _selectedIndex();
    _selectAt(i < 0 ? 0 : i + delta);
  }

  int get _page {
    final h = _controller.verticalPosition?.viewportDimension ?? 1;
    return h > 2 ? h - 1 : 1;
  }

  void _left() {
    final node = _selected;
    if (node == null) {
      return;
    }
    if (node.closes == null &&
        node.hasEntries &&
        _controller._expanded.contains(node.path)) {
      _toggleNode(node);
    } else if (node.parent case final parent?) {
      _controller._select(parent.key);
    }
  }

  void _right() {
    final node = _selected;
    if (node == null || node.closes != null || !node.hasEntries) {
      return;
    }
    if (!_controller._expanded.contains(node.path)) {
      _toggleNode(node);
    } else {
      _move(1);
    }
  }

  /// Scrolls the least that shows the row selected.
  void _followSelection() {
    final c = _controller;
    if (!c._follow) {
      return;
    }
    final v = c.verticalPosition;
    final i = _selectedIndex();
    if (v == null || i < 0 || v.viewportDimension <= 0) {
      if (widget.mode == RichScrollMode.inline) {
        c._follow = false;
      }
      return;
    }
    c._follow = false;
    final top = v.pixels;
    final h = v.viewportDimension;
    if (i < top) {
      v.jumpTo(i);
    } else if (i >= top + h) {
      v.jumpTo(i - h + 1);
    }
  }

  // ----------------------------------------------------------- copying --

  /// Copies [text] to the clipboard of the terminal the app runs in.
  ///
  /// Whether it was copied: false without a terminal, or where [text] is
  /// over [JsonView.clipboardPolicy] on the wire (then
  /// [JsonView.onCopyRefused] is told).
  bool _copy(String text) {
    if (AppBinding.maybeOf(context) == null) {
      return false;
    }
    if (!copyToClipboard(context, text, policy: widget.clipboardPolicy)) {
      widget.onCopyRefused?.call(text);
      return false;
    }
    return true;
  }

  bool _copyPath() {
    final path = _controller.selectedPath;
    if (path == null) {
      return false;
    }
    if (_copy(path)) {
      widget.onPathCopied?.call(path);
      return true;
    }
    return false;
  }

  bool _copyValue() {
    final node = _selected;
    if (node == null) {
      return false;
    }
    return _copy((node.closes ?? node).encoded);
  }

  /// What Enter does to [node], for its hint; null for nothing.
  String? _enterHint(_Node? node) {
    if (node == null) {
      return null;
    }
    final container = node.closes ?? node;
    if (container.hasEntries) {
      return _controller.isExpanded(container.path) ? 'collapse' : 'expand';
    }
    if (node.cut(widget.maxStringLength)) {
      return _controller._whole.contains(node.path) ? 'cut' : 'show whole';
    }
    return null;
  }

  // ------------------------------------------------------- the pointer --

  void _down(PointerEvent event) {
    _pressed = event.button == 0 ? (event.x, event.y) : null;
    if (event.button != 0) {
      return;
    }
    if (_node.canRequestFocus) {
      _node.requestFocus();
    }
    final interval = MultiClickScope.intervalOf(context);
    if (interval != _multi.interval) {
      _multi = MultiClick(interval: interval);
    }
    _clicks = _multi.press(event, AppBinding.of(context).twkApp.clock);
  }

  void _up(PointerEvent event, RenderRichViewport? view, int vx, int vy) {
    final pressed = _pressed;
    _pressed = null;
    if (event.button != 0) {
      return;
    }
    _multi.release(AppBinding.of(context).twkApp.clock);
    // a double or triple click selects a word or a line, as a drag
    // selects: only a click that stays on its cell acts
    if (pressed != (event.x, event.y) || _clicks != 1 || view == null) {
      return;
    }
    final row = _controller.scrollRow + vy;
    if (row < 0 || row >= _rows.itemCount) {
      return;
    }
    final node = _rows.rows[row];
    _controller._select(node.key);
    if (vx < _JsonRows.chromeWidth(node)) {
      if (node.closes == null && node.hasEntries) {
        _toggleNode(node);
      }
      return;
    }
    final onUrl = widget.onUrlTap;
    if (onUrl == null || node.closes != null || node.value is! String) {
      return;
    }
    final url = node.value! as String;
    if (!_isWebAddress(url)) {
      return;
    }
    final hit = view.hitTestSelection(vx, vy);
    if (hit == null) {
      return;
    }
    final at = hit.start as DocPosition;
    final end = hit.end as DocPosition;
    if (end.offset > at.offset && at.offset >= _rows.valueStart(row)) {
      onUrl(url);
    }
  }

  // ------------------------------------------------------------- build --

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final syntax = widget.theme ?? SyntaxTheme.of(context);
    final root = _root;
    if (root == null) {
      return _failed(context, theme);
    }
    final segmenter = segmenterOf(context);
    final marks = ThemeMarks.of(context);
    final c = _controller;
    final typing = _fieldNode.hasFocus;
    final focused = _node.hasFocus;
    final selectedStyle = focused ? theme.selection : theme.selectionIdle;
    _rows.scope = c._scope;
    final relay = _relayNext;
    _relayNext = false;
    _building = true;
    _rows.update(
      root: root,
      expanded: c._expanded,
      whole: c._whole,
      childrenOf: _childrenOf,
      marks: _matches,
      paint: _JsonPaint(
        syntax: syntax,
        glyphs: theme.glyphs,
        marks: marks,
        segmenter: segmenter,
        maxStringLength: widget.maxStringLength,
        guide: theme.border,
        hyperlinks: true,
      ),
      madeWith: (
        syntax,
        theme.glyphs,
        marks,
        widget.maxStringLength,
        segmenter.mode,
        segmenter.ambiguousWidth,
        theme.border,
        c._scope,
      ),
      relay: relay,
    );
    _fixSelection();
    final selected = _selected;
    _rows.select(selected?.key, selectedStyle.pen);
    _building = false;
    final enter = typing ? null : _enterHint(selected);
    final filtering = _query != null;
    if (_focusField) {
      // once the field is in the tree
      _focusField = false;
      scheduleMicrotask(() {
        if (mounted) {
          _fieldNode.requestFocus();
        }
      });
    }
    if (c._follow) {
      AppBinding.maybeOf(context)?.addPostFrameCallback((_) {
        if (mounted) {
          _followSelection();
        }
      });
    }
    return KeyBindings(
      {
        if (!typing) ...{
          'up': () => _move(-1),
          'down': () => _move(1),
          'pageup': () => _move(-_page),
          'pagedown': () => _move(_page),
          'home': () => _selectAt(0),
          'end': () => _selectAt(_rows.itemCount - 1),
          'left': _left,
          'right': _right,
          'shift+left': () => c.scrollBy(columns: -8),
          'shift+right': () => c.scrollBy(columns: 8),
          '+': () => _setExpanded(true),
          '-': () => _setExpanded(false),
          '*': _expandBelow,
          if (enter != null) ...{'enter': _activate, 'space': _activate},
          'c': _copyPath,
          'y': _copyValue,
          'f': _openFilter,
        },
        if (filtering) 'escape': _closeFilter,
      },
      hints: {
        if (!typing) ...{
          'up': 'previous',
          'down': 'next',
          'left': 'fold',
          'right': 'expand',
          '*': 'expand all below',
          if (enter != null) ...{'enter': enter, 'space': enter},
          'c': 'copy path',
          'y': 'copy value',
          'f': 'filter keys',
        },
        if (filtering) 'escape': 'clear filter',
      },
      // the rows keep their place as the field comes and goes
      child: Column(
        children: [
          Expanded(
            child: Focus(
              focusNode: _node,
              autofocus: widget.autofocus,
              child: _JsonPointer(
                onDown: _down,
                onUp: _up,
                child: RichViewport(
                  document: _rows,
                  controller: c,
                  mode: widget.mode,
                  pool: widget.pool,
                  background: theme.background.pen,
                  canRequestFocus: false,
                  clipboardPolicy: widget.clipboardPolicy,
                ),
              ),
            ),
          ),
          if (filtering)
            Row(
              children: [
                SizedBox(width: 2, child: Text('/', style: theme.muted)),
                Expanded(
                  child: TextField(
                    controller: _field,
                    focusNode: _fieldNode,
                    placeholder: 'filter keys',
                    onChanged: _typed,
                    onSubmitted: _submitted,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  /// The error of a parse: its message, then the line it failed in with a
  /// caret under the place, windowed around the caret when too wide to fit.
  Widget _failed(BuildContext context, ThemeData theme) {
    final error = _error;
    final source = widget.source ?? '';
    final offset = error?.offset;
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.hasBoundedWidth && constraints.maxWidth > 0
            ? constraints.maxWidth
            : 80;
        final seg = segmenterOf(context);
        final lines = <Widget>[];
        var message = error?.message ?? 'Not JSON';
        if (offset != null && offset >= 0 && offset <= source.length) {
          final before = source.substring(0, offset);
          final lineNumber = '\n'.allMatches(before).length + 1;
          final start = before.lastIndexOf('\n') + 1;
          var end = source.indexOf('\n', offset);
          if (end < 0) {
            end = source.length;
          }
          if (end > start && source.codeUnitAt(end - 1) == 0x0D) {
            end--;
          }
          final clampedOffset = offset > end ? end : offset;
          final column = clampedOffset - start + 1;
          message = '$message at line $lineNumber, column $column';
          final lineText = source.substring(start, end);
          final rel = clampedOffset - start;
          final caretWidth = seg.width(lineText.substring(0, rel));
          if (caretWidth < maxWidth && lineText.length <= maxWidth * 4) {
            lines
              ..add(Text(lineText, wrap: TextWrap.none))
              ..add(Text('${' ' * caretWidth}^', style: theme.error));
          } else {
            final ellipsis = theme.glyphs.ellipsis;
            final eWidth = seg.width(ellipsis);
            final budget = math.max(1, maxWidth - eWidth * 2);
            final leftBudget = budget ~/ 2;
            var winStart = math.max(0, rel - maxWidth * 4);
            if (winStart > 0 && winStart < lineText.length) {
              final cu = lineText.codeUnitAt(winStart);
              if (cu >= 0xDC00 && cu <= 0xDFFF) {
                winStart--;
              }
            }
            var winEnd = math.min(lineText.length, rel + maxWidth * 4);
            if (winEnd > 0 && winEnd < lineText.length) {
              final cu = lineText.codeUnitAt(winEnd - 1);
              if (cu >= 0xD800 && cu <= 0xDBFF) {
                winEnd++;
              }
            }
            final leftSlice = lineText.substring(winStart, rel);
            var left = rel;
            var leftCols = 0;
            for (final (from, to) in graphemeBoundaries(
              leftSlice,
            ).toList().reversed) {
              final w = seg.width(leftSlice.substring(from, to));
              if (leftCols + w > leftBudget && left < rel) {
                break;
              }
              leftCols += w;
              left = winStart + from;
            }
            final prefix = left > 0 ? ellipsis : '';
            final rightSlice = lineText.substring(rel, winEnd);
            var right = rel;
            var rightCols = 0;
            final rightBudget = math.max(
              1,
              maxWidth - seg.width(prefix) - leftCols - eWidth,
            );
            for (final (from, to) in graphemeBoundaries(rightSlice)) {
              final w = seg.width(rightSlice.substring(from, to));
              if (rightCols + w > rightBudget && right > rel) {
                break;
              }
              rightCols += w;
              right = rel + to;
            }
            final suffix = right < lineText.length ? ellipsis : '';
            final snippet = '$prefix${lineText.substring(left, right)}$suffix';
            final caretX =
                seg.width(prefix) + seg.width(lineText.substring(left, rel));
            lines
              ..add(Text(snippet, wrap: TextWrap.none))
              ..add(Text('${' ' * caretX}^', style: theme.error));
          }
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(message, style: theme.error, wrap: TextWrap.none),
            ...lines,
          ],
        );
      },
    );
  }
}

/// [child] in a [Listener] that tells a press and the release that ends
/// it, with where the release was in the viewport below.
final class _JsonPointer extends StatefulWidget {
  const _JsonPointer({
    required this.onDown,
    required this.onUp,
    required this.child,
  });

  final void Function(PointerEvent event) onDown;
  final void Function(
    PointerEvent event,
    RenderRichViewport? view,
    int x,
    int y,
  )
  onUp;
  final Widget child;

  @override
  State<_JsonPointer> createState() => _JsonPointerState();
}

final class _JsonPointerState extends State<_JsonPointer> {
  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: widget.onDown,
    onPointerUp: _up,
    behavior: HitTestBehavior.translucent,
    child: widget.child,
  );

  void _up(PointerEvent event) {
    final region = context.findRenderObject();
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

    if (region != null) {
      find(region, 0, 0);
    }
    final found = view;
    final vx = event.x - dx;
    final vy = event.y - dy;
    if (found == null ||
        vx < 0 ||
        vy < 0 ||
        vx >= found.width ||
        vy >= found.height) {
      widget.onUp(event, null, vx, vy);
      return;
    }
    widget.onUp(event, found, vx, vy);
  }
}
