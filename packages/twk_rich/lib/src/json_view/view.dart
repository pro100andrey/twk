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
import 'dart:typed_data';

import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart'
    show ClipboardPolicy, graphemeBoundaries;

import '../document/document.dart';
import '../highlight/syntax_theme.dart';
import '../viewport/regex_worker.dart';
import '../viewport/viewport.dart';
import 'expansion.dart';
import 'json_path.dart';
import 'json_query.dart';
import 'tape.dart';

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
  // the timeout and the worker are kept here too: the viewport's search is
  // not asked about them
  // ignore: use_super_parameters
  JsonController({
    this.expandedDepth = 1,
    JsonSearchScope searchScope = JsonSearchScope.both,
    super.stickToEnd,
    super.selectionArea,
    Duration regexTimeout = const Duration(seconds: 2),
    bool? regexInWorker,
  }) : _scope = searchScope,
       _regexTimeout = regexTimeout,
       _regexInWorker = regexInWorker,
       super(regexTimeout: regexTimeout, regexInWorker: regexInWorker);

  final Duration _regexTimeout;
  final bool? _regexInWorker;

  /// How many levels from the top are expanded as the view first shows a
  /// value: 0 for none.
  final int expandedDepth;

  final _hosts = ControllerHost<_JsonViewState>();

  // what the view shows, where there is one: the tape and which of its
  // objects and arrays are expanded
  JsonTape? _doc;
  ExpansionIndex? _exp;

  // the nodes of the strings shown whole
  Set<int> _whole = {};

  // the paths of the objects and arrays expanded and of the strings shown
  // whole while no view shows them
  Set<String> _pendingExpanded = {};
  Set<String> _pendingWhole = {};

  // what is selected: the key of a row (a node, or `~node` for the row
  // that closes it), or a path that names nothing
  Object? _selected;

  // whether the row selected is to be scrolled to
  var _follow = false;

  var _started = false;
  var _expandAll = false;
  JsonSearchScope _scope;

  // what a search or a filter of the view is doing, and what went wrong
  var _querying = false;
  SearchProblem? _queryProblem;
  JsonPathException? _pathError;

  // what was expanded before a search expanded the ways to its matches
  ExpansionSnapshot? _beforeSearch;

  _JsonViewState? get _state => _hosts.host;

  /// What a search of the view looks in. Not for a regular expression,
  /// which matches whole rows.
  JsonSearchScope get searchScope => _scope;
  set searchScope(JsonSearchScope value) {
    if (value != _scope) {
      _scope = value;
      _state?._relay();
      _state?._prepareSearch(searchQuery);
      notifyListeners();
    }
  }

  /// Whether a filter or a search of the view is still going through the
  /// document, a slice a frame: what it keeps or expands comes when it is
  /// done.
  bool get isQuerying => _querying;

  /// Why the filter or the search of the view found nothing it was asked
  /// for: a regular expression of a JSONPath that does not parse, is
  /// refused where it cannot be stopped, or took too long (the worker that
  /// ran it was ended).
  SearchProblem? get queryProblem => _queryProblem;

  /// Why the text of the search or the filter, which starts with `$`, is
  /// not a JSONPath (it is then looked for as text); null where it is one,
  /// or is not meant as one.
  FormatException? get pathError => _pathError;

  /// The paths of the objects and arrays that are expanded: made from the
  /// document each time it is asked for, one path each.
  Set<String> get expandedNodes {
    final doc = _doc;
    final exp = _exp;
    if (doc == null || exp == null) {
      return UnmodifiableSetView(_pendingExpanded);
    }
    return UnmodifiableSetView({
      for (final n in exp.expandedNodes()) doc.pathOf(n),
    });
  }

  /// The path of the value selected; null for none.
  ///
  /// The row that closes an object or array selects its path.
  String? get selectedPath => switch (_selected) {
    final String path => path,
    final int key => _doc?.pathOf(key < 0 ? ~key : key),
    _ => null,
  };

  /// The value selected, as it was given (not its `toJson()`); null for
  /// none, without a view, and for a value that is null.
  Object? get selectedValue {
    final doc = _doc;
    if (doc == null) {
      return null;
    }
    final node = switch (_selected) {
      final int key => key < 0 ? ~key : key,
      final String path => doc.resolve(path),
      _ => -1,
    };
    return node < 0 ? null : doc.valueOf(node);
  }

  /// Whether the object or array at [path] is expanded.
  bool isExpanded(String path) {
    final doc = _doc;
    if (doc == null) {
      return _pendingExpanded.contains(path);
    }
    final n = doc.resolve(path);
    return n >= 0 && _exp!.isExpanded(n);
  }

  /// Expands every object and array; without a view, the first value one
  /// shows.
  void expandAll() {
    final exp = _exp;
    if (exp == null) {
      _expandAll = true;
      return;
    }
    exp.expandAll();
    _changed();
  }

  /// Collapses every object and array; the top one is selected where the
  /// value selected was below it.
  void collapseAll() {
    _expandAll = false;
    final selected = _selected;
    if (_doc != null &&
        selected != null &&
        (selected is String ||
            (selected is int && selected != 0 && selected != ~0))) {
      _selected = 0;
    }
    _pendingExpanded.clear();
    _exp?.collapseAll();
    _changed();
  }

  /// Folds the object or array at [path] when it is expanded, expands it
  /// when it is not.
  void toggle(String path) {
    final doc = _doc;
    if (doc == null) {
      if (!_pendingExpanded.remove(path)) {
        _pendingExpanded.add(path);
      }
      return;
    }
    final node = doc.resolve(path);
    if (node >= 0) {
      _state?._toggleNode(node);
    }
  }

  /// Selects the value at [path] and expands those above it, so that it
  /// shows; the view scrolls to it.
  void reveal(String path) {
    final doc = _doc;
    if (doc == null) {
      _pendingExpanded.addAll(
        _ancestorsOf(path, path.substring(0, _rootEnd(path))),
      );
      _selected = path;
    } else {
      final node = doc.resolve(path);
      if (node < 0) {
        _selected = path;
      } else {
        for (final above in doc.ancestors(node)) {
          _exp!.set(above, true);
        }
        _selected = node;
      }
    }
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
  ///
  /// A text that starts with `$` and is a JSONPath (RFC 9535, with
  /// `=~ /regular expression/` in its filters) searches for the values it
  /// selects. The document is gone through a slice a frame ([isQuerying]),
  /// the keys and values compared on the bytes of the source.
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

  /// The view shows [doc], or none ([doc] null): what was expanded, shown
  /// whole and selected in the document before carries over by path; the
  /// first document shown is expanded to [expandedDepth] and selected at
  /// its top.
  void _adopt(JsonTape? doc) {
    final before = _doc;
    if (identical(before, doc)) {
      return;
    }
    final beforeExp = _exp;
    var expanded = _pendingExpanded;
    var whole = _pendingWhole;
    // what is selected: a path, and whether it is the row that closes it
    var selectedPath = switch (_selected) {
      final String path => path,
      _ => null,
    };
    var closes = false;
    if (before != null && beforeExp != null) {
      expanded = {for (final n in beforeExp.expandedNodes()) before.pathOf(n)};
      whole = {for (final n in _whole) before.pathOf(n)};
      if (_selected case final int key) {
        selectedPath = before.pathOf(key < 0 ? ~key : key);
        closes = key < 0 && before.hasEntries(~key);
      }
    }
    _doc = doc;
    _beforeSearch = null;
    _whole = {};
    if (doc == null) {
      _exp = null;
      _pendingExpanded = expanded;
      _pendingWhole = whole;
      _selected = selectedPath ?? _selected;
      return;
    }
    final exp = _exp = ExpansionIndex(doc);
    final want = <int>{};
    for (final path in expanded) {
      final n = doc.resolve(path);
      if (n >= 0) {
        want.add(n);
      }
    }
    if (want.isNotEmpty) {
      exp.expandWhere(0, want.contains);
    }
    for (final path in whole) {
      final n = doc.resolve(path);
      if (n >= 0) {
        _whole.add(n);
      }
    }
    _pendingExpanded = {};
    _pendingWhole = {};
    if (selectedPath != null) {
      final n = doc.resolve(selectedPath);
      _selected = n < 0 ? selectedPath : (closes ? ~n : n);
    }
    if (!_started) {
      _started = true;
      if (expandedDepth > 0) {
        exp.expandWhere(0, (n) => doc.depth(n) < expandedDepth);
      }
      _selected ??= 0;
    }
    if (_expandAll) {
      _expandAll = false;
      exp.expandAll();
    }
  }

  /// Selects the row [key], which the view scrolls to.
  void _select(int key) {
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

  void _toggleWhole(int node) {
    if (!_whole.remove(node)) {
      _whole.add(node);
    }
    _state?._rows.touched(node);
    notifyListeners();
  }

  /// [state] serves the controller, in place of the view that did.
  void _attach(_JsonViewState state) => _hosts.attach(state);

  /// [state] lets go of the controller.
  void _detach(_JsonViewState state) {
    _hosts.detach(state);
    if (_hosts.host == null) {
      _adopt(null);
    }
  }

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
/// [FormatException] it fails with and the place in it, as the text
/// reads: numbers and escapes as written. The text is not decoded into
/// objects: it is scanned once into a table of 16 bytes a node (a 50 MB file
/// is some 80 MB, opens in a third of a second) and a key or a string is
/// read from the text only when its row is built, so a text of any size
/// costs the rows in view. A collapsed object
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

/// Where a run takes itself to, for the stages that wake it.
final class _RunSlot {
  JsonQueryRun? run;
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

  // the document shown, what it was made from, and the error of a parse
  // with the bytes it failed in
  JsonTape? _doc;
  bool? _madeFromSource;
  Object? _madeFrom;
  String? _madeWith;
  bool? _madeSorted;
  FormatException? _error;
  Uint8List? _errorBytes;

  ExpansionIndex? get _exp => _controller._exp;

  // the filter: null while there is none; what it keeps (null while the
  // text is empty), and what was expanded before it
  String? _query;
  _JsonFilter? _filterData;
  ExpansionSnapshot? _before;

  // the pass of a filter and the one of a search that are running, and where
  // the app's frames and clock are, as the last build knew them
  JsonQueryRun? _filterRun;
  JsonQueryRun? _searchRun;
  AppBinding? _binding;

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
      _doc = null;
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
    _stopRuns();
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
    _reproject();
    _rows.relayOut();
    _fixSelection();
  }

  /// Makes the document of the value anew when what it is made from
  /// changed.
  void _make() {
    final w = widget;
    final fromSource = w.source != null;
    final from = fromSource ? w.source : w.value;
    if (_doc != null || _error != null) {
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
    _errorBytes = null;
    _errorPlace = null;
    JsonTape doc;
    if (w.source case final source?) {
      final bytes = utf8.encode(source);
      try {
        doc = JsonTape.parse(bytes, root: w.rootName);
        if (w.sortKeys) {
          // the keys in order is a value to sort: the text was checked
          doc = JsonTape.fromObject(
            jsonDecode(source),
            sortKeys: true,
            root: w.rootName,
          );
        }
      } on FormatException catch (error) {
        _error = error;
        _errorBytes = bytes;
        _doc = null;
        _stopRuns();
        _filterData = null;
        _controller._adopt(null);
        _rows.unbind();
        return;
      }
    } else {
      doc = JsonTape.fromObject(
        w.value,
        sortKeys: w.sortKeys,
        root: w.rootName,
      );
    }
    _doc = doc;
    _stopRuns();
    _filterData = null;
    _before = null;
    _rows.pathHits = null;
    _controller._adopt(doc);
    _rows.unbind();
    if (_query != null) {
      _filter(_query!);
    }
  }

  /// The row of the node selected; -1 for none.
  int _selectedIndex() {
    final key = _controller._selected;
    if (key is! int) {
      return -1;
    }
    return _rows.indexOfKey(key) ??
        (key < 0 ? _rows.indexOfKey(~key) : null) ??
        -1;
  }

  /// The key of the row selected; null for none.
  int? get _selectedKey {
    final i = _selectedIndex();
    return i < 0 ? null : _rows.keyAt(i) as int;
  }

  /// Makes what is selected a row that is there: the object above a
  /// value that is gone, the object a row closed that has no entries now.
  void _fixSelection() {
    final doc = _doc;
    final c = _controller;
    final key = c._selected;
    if (doc == null || !_rows.bound || key is! int) {
      return;
    }
    if (_rows.indexOfKey(key) != null) {
      return;
    }
    var node = key < 0 ? ~key : key;
    if (key < 0 && _rows.indexOfKey(node) != null) {
      c._selected = node;
      return;
    }
    while (node > 0 && _rows.indexOfKey(node) == null) {
      node = doc.parent(node);
    }
    c._selected = node;
  }

  /// Ends the runs of a filter and of a search: nothing of what they
  /// found is used.
  void _stopRuns() {
    _filterRun?.cancel();
    _filterRun = null;
    _searchRun?.cancel();
    _searchRun = null;
    _controller._querying = false;
  }

  void _updateQuerying() {
    final now =
        (_filterRun?.isRunning ?? false) || (_searchRun?.isRunning ?? false);
    _controller._querying = now;
  }

  /// Whether the regular expressions of a query go to the worker: where
  /// there are isolates, frames to slice by and a clock to time it.
  bool get _useWorker =>
      (_controller._regexInWorker ?? RegexWorker.supported) &&
      _binding?.frameWork != null &&
      _binding?.twkApp.clock != null;

  /// Makes the stages of the regular expressions of [path] over [doc], and
  /// the answers they set.
  (List<JsonStage>, JsonRegexBits) _regexStages(
    JsonPath path,
    JsonTape doc,
    _RunSlot slot,
  ) {
    final answers = JsonRegexBits(doc, path.regexes.length);
    final stages = <JsonStage>[];
    for (var i = 0; i < path.regexes.length; i++) {
      stages.add(
        JsonRegexPass(
          doc: doc,
          spec: path.regexes[i],
          bits: answers.bits[i],
          clock: _binding?.twkApp.clock,
          timeout: _controller._regexTimeout,
          useWorker: _useWorker,
          wake: () => slot.run?.wake(),
        ),
      );
    }
    return (stages, answers);
  }

  /// Makes the rows the filter keeps again, after what is expanded
  /// changed.
  void _reproject() {
    final doc = _doc;
    final exp = _exp;
    final f = _filterData;
    if (doc == null || exp == null || f == null) {
      return;
    }
    _useFilter(
      _JsonFilter(
        f.query,
        f.matched,
        f.keep,
        _JsonFilter.rowsOf(doc, exp, f.matched, f.keep),
        path: f.path,
      ),
    );
  }

  void _useFilter(_JsonFilter? f) {
    _filterData = f;
    _rows.filter = f;
  }

  /// The JSONPath [text] is, if it is one: `pathError` says why not.
  JsonPath? _pathOf(String text) {
    _controller._pathError = null;
    if (!text.startsWith(r'$')) {
      return null;
    }
    try {
      return JsonPath.parse(text);
    } on JsonPathException catch (e) {
      _controller._pathError = e;
      return null;
    }
  }

  /// Filters the keys by [query] (or the nodes a JSONPath selects, where
  /// it starts with `$`): keeps those that match and those above them,
  /// expanded, and selects the best match. The document is gone through a
  /// slice a frame: the first one now, the rest when the frames come.
  void _filter(String query) {
    final doc = _doc;
    final exp = _exp;
    if (doc == null || exp == null) {
      return;
    }
    final c = _controller;
    _filterRun?.cancel();
    _filterRun = null;
    c._queryProblem = null;
    _before ??= exp.snapshot();
    if (query.isEmpty) {
      c._pathError = null;
      _useFilter(null);
      _relayNext = true;
      _updateQuerying();
      return;
    }
    final collector = JsonFilterCollector(doc);
    final path = _pathOf(query);
    final stages = <JsonStage>[];
    final slot = _RunSlot();
    if (path != null) {
      final (regex, answers) = _regexStages(path, doc, slot);
      stages
        ..addAll(regex)
        ..add(
          JsonPathScan(
            path,
            doc,
            (n) => collector.add(n, 0),
            oracle: answers,
          ),
        );
    } else {
      stages.add(JsonKeyScan(doc, query, collector.add));
    }
    JsonRowsBuilder? builder;
    stages
      ..add(
        JsonCallStage(() {
          if (collector.any) {
            exp.expandWhere(0, (n) => jsonBitHas(collector.above, n));
          }
          builder = JsonRowsBuilder(
            doc,
            exp,
            collector.matched,
            collector.keep,
          );
        }),
      )
      ..add(JsonDeferredStage(() => builder!));
    var starting = true;
    late final JsonQueryRun run;
    run = JsonQueryRun(
      stages: stages,
      scheduler: _binding?.frameWork,
      done: (r) {
        _filterRun = null;
        _updateQuerying();
        c._queryProblem = r.problem;
        if (r.problem != null) {
          _useFilter(null);
        } else {
          _useFilter(
            _JsonFilter(
              query,
              collector.matched,
              collector.keep,
              builder!.rows,
              path: path != null,
            ),
          );
          if (collector.best >= 0) {
            c
              .._selected = collector.best
              .._follow = true;
          }
        }
        _relayNext = true;
        if (!starting && mounted) {
          c._tell();
        }
      },
    );
    slot.run = run;
    _filterRun = run;
    c._querying = true;
    run.start();
    starting = false;
    _updateQuerying();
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
    final selected = _controller._selected;
    _filterRun?.cancel();
    _filterRun = null;
    _updateQuerying();
    _controller._pathError = null;
    _controller._queryProblem = null;
    setState(() {
      _query = null;
      _before = null;
    });
    _useFilter(null);
    _field.clear();
    final c = _controller;
    final doc = _doc;
    final exp = _exp;
    if (doc != null && exp != null) {
      if (before != null) {
        exp.restore(before);
      }
      if (selected is int) {
        for (final above in doc.ancestors(
          selected < 0 ? ~selected : selected,
        )) {
          exp.set(above, true);
        }
      }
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
  /// empty. The keys and values are gone through a slice a frame, compared
  /// on the bytes; the ways are opened when that is done.
  void _prepareSearch(DocSearchQuery query) {
    final c = _controller;
    final doc = _doc;
    final exp = _exp;
    _searchRun?.cancel();
    _searchRun = null;
    _rows.pathHits = null;
    c._queryProblem = null;
    if (_query == null) {
      c._pathError = null;
    }
    if (query.isEmpty) {
      _updateQuerying();
      final before = c._beforeSearch;
      if (before != null && doc != null && exp != null) {
        c._beforeSearch = null;
        exp.restore(before);
        final selected = c._selected;
        if (selected is int) {
          for (final above in doc.ancestors(
            selected < 0 ? ~selected : selected,
          )) {
            exp.set(above, true);
          }
        }
        c._follow = true;
        _relay();
      }
      return;
    }
    if (doc == null || exp == null || query.mode == SearchMode.regex) {
      _updateQuerying();
      return;
    }
    final scope = c._scope;
    final ways = jsonBits(doc);
    final hits = jsonBits(doc);
    var any = false;
    void hit(int node) {
      jsonBitAdd(hits, node);
      for (
        var n = doc.parent(node);
        n >= 0 && !jsonBitHas(ways, n);
        n = doc.parent(n)
      ) {
        jsonBitAdd(ways, n);
        any = true;
      }
    }

    final path = query.mode == SearchMode.regex ? null : _pathOf(query.pattern);
    final slot = _RunSlot();
    final stages = <JsonStage>[];
    if (path != null) {
      final (regex, answers) = _regexStages(path, doc, slot);
      stages
        ..addAll(regex)
        ..add(JsonPathScan(path, doc, hit, oracle: answers));
      _rows.pathHits = hits;
    } else {
      stages.add(
        JsonTextScan(
          doc,
          query,
          keys: scope != JsonSearchScope.valuesOnly,
          values: scope != JsonSearchScope.keysOnly,
          hit: hit,
        ),
      );
    }
    c._beforeSearch ??= exp.snapshot();
    var starting = true;
    final run = JsonQueryRun(
      stages: stages,
      scheduler: _binding?.frameWork,
      done: (r) {
        _searchRun = null;
        _updateQuerying();
        c._queryProblem = r.problem;
        if (any) {
          exp.expandWhere(0, (n) => jsonBitHas(ways, n));
        }
        if (starting) {
          // the call that asked relays the rows itself
          if (any) {
            _relay();
          }
        } else if (mounted) {
          _relay();
          c._tell();
        }
      },
    );
    slot.run = run;
    _searchRun = run;
    c._querying = true;
    run.start();
    starting = false;
    _updateQuerying();
  }

  /// Enter and Space: fold the object or array selected, or show a string
  /// whole or cut.
  void _activate() {
    final key = _selectedKey;
    final doc = _doc;
    if (key == null || doc == null) {
      return;
    }
    final node = key < 0 ? ~key : key;
    if (doc.hasEntries(node)) {
      if (key < 0) {
        _controller._selected = node;
      }
      _toggleNode(node);
    } else if (_cut(doc, node, widget.maxStringLength)) {
      _controller._toggleWhole(node);
    }
  }

  /// Folds the object or array [container] when it is expanded, expands
  /// it when it is not.
  void _toggleNode(int container) {
    final c = _controller;
    final doc = _doc;
    final exp = _exp;
    if (doc == null || exp == null || !doc.hasEntries(container)) {
      return;
    }
    final at = exp.nodeToRow(container);
    final was = exp.rowsOf(container);
    exp.toggle(container);
    if (_filterData != null) {
      _relay();
    } else {
      if (at == null) {
        _rows.relayOut();
      } else {
        _rows.folded(at, was, exp.rowsOf(container));
      }
      _fixSelection();
    }
    c._tell();
  }

  void _expandBelow() {
    final key = _selectedKey;
    final exp = _exp;
    if (key == null || exp == null) {
      return;
    }
    exp.expandWhere(key < 0 ? ~key : key, (_) => true);
    _controller._changed();
  }

  void _setExpanded(bool expand) {
    final key = _selectedKey;
    final doc = _doc;
    final exp = _exp;
    if (key == null || doc == null || exp == null) {
      return;
    }
    final container = key < 0 ? ~key : key;
    if (doc.hasEntries(container) && exp.isExpanded(container) != expand) {
      if (key < 0) {
        _controller._selected = container;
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
    _controller._select(_rows.keyAt(i.clamp(0, n - 1)) as int);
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
    final key = _selectedKey;
    final doc = _doc;
    if (key == null || doc == null) {
      return;
    }
    if (key >= 0 && doc.hasEntries(key) && _exp!.isExpanded(key)) {
      _toggleNode(key);
    } else if (key < 0) {
      _controller._select(~key);
    } else if (doc.parent(key) case final parent when parent >= 0) {
      _controller._select(parent);
    }
  }

  void _right() {
    final key = _selectedKey;
    final doc = _doc;
    if (key == null || doc == null || key < 0 || !doc.hasEntries(key)) {
      return;
    }
    if (!_exp!.isExpanded(key)) {
      _toggleNode(key);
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
    final key = _selectedKey;
    final doc = _doc;
    if (key == null || doc == null) {
      return false;
    }
    return _copy(doc.encode(key < 0 ? ~key : key));
  }

  /// What Enter does to the row [key], for its hint; null for nothing.
  String? _enterHint(int? key) {
    final doc = _doc;
    if (key == null || doc == null) {
      return null;
    }
    final node = key < 0 ? ~key : key;
    if (doc.hasEntries(node)) {
      return _exp!.isExpanded(node) ? 'collapse' : 'expand';
    }
    if (_cut(doc, node, widget.maxStringLength)) {
      return _controller._whole.contains(node) ? 'cut' : 'show whole';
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
    final doc = _doc;
    final row = _controller.scrollRow + vy;
    if (doc == null || row < 0 || row >= _rows.itemCount) {
      return;
    }
    final key = _rows.keyAt(row) as int;
    _controller._select(key);
    if (vx < _JsonRows.chromeWidth(_rows.depthOf(key))) {
      if (key >= 0 && doc.hasEntries(key)) {
        _toggleNode(key);
      }
      return;
    }
    final onUrl = widget.onUrlTap;
    if (onUrl == null ||
        key < 0 ||
        doc.kind(key) != JsonKind.string ||
        !_mayBeWebAddress(doc.stringText(key, 8).$1)) {
      return;
    }
    final url = doc.stringText(key, null).$1;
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
    _binding = AppBinding.maybeOf(context);
    final theme = Theme.of(context);
    final syntax = widget.theme ?? SyntaxTheme.of(context);
    final doc = _doc;
    if (doc == null) {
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
      doc: doc,
      exp: c._exp,
      whole: c._whole,
      filter: _filterData,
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
    final selected = _selectedKey;
    _rows.select(selected, selectedStyle.pen);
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

  // where the parse failed, found once
  _ErrorPlace? _errorPlace;

  /// The error of a parse: its message, then the line it failed in with a
  /// caret under the place, windowed around the caret when too wide to fit.
  ///
  /// The text is only the bytes it was made into: lines are counted by a
  /// loop over them and only the window round the place is decoded and
  /// measured, so a broken minified file of any size costs no copy of it.
  Widget _failed(BuildContext context, ThemeData theme) {
    final error = _error;
    final bytes = _errorBytes ?? Uint8List(0);
    final offset = error?.offset;
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.hasBoundedWidth && constraints.maxWidth > 0
            ? constraints.maxWidth
            : 80;
        final seg = segmenterOf(context);
        final lines = <Widget>[];
        var message = error?.message ?? 'Not JSON';
        if (offset != null && offset >= 0 && offset <= bytes.length) {
          final place = _errorPlace ??= _ErrorPlace.of(bytes, offset);
          message = '$message at line ${place.line}, column ${place.column}';
          final lineText = place.text(bytes, maxWidth * 12);
          final rel = lineText.rel;
          final text = lineText.text;
          final caretWidth = seg.width(text.substring(0, rel));
          if (caretWidth < maxWidth &&
              text.length <= maxWidth * 4 &&
              !lineText.cutLeft &&
              !lineText.cutRight) {
            lines
              ..add(Text(text, wrap: TextWrap.none))
              ..add(Text('${' ' * caretWidth}^', style: theme.error));
          } else {
            final ellipsis = theme.glyphs.ellipsis;
            final eWidth = seg.width(ellipsis);
            final budget = math.max(1, maxWidth - eWidth * 2);
            final leftBudget = budget ~/ 2;
            var winStart = math.max(0, rel - maxWidth * 4);
            if (winStart > 0 && winStart < text.length) {
              final cu = text.codeUnitAt(winStart);
              if (cu >= 0xDC00 && cu <= 0xDFFF) {
                winStart--;
              }
            }
            var winEnd = math.min(text.length, rel + maxWidth * 4);
            if (winEnd > 0 && winEnd < text.length) {
              final cu = text.codeUnitAt(winEnd - 1);
              if (cu >= 0xD800 && cu <= 0xDBFF) {
                winEnd++;
              }
            }
            final leftSlice = text.substring(winStart, rel);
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
            final prefix = left > 0 || lineText.cutLeft ? ellipsis : '';
            final rightSlice = text.substring(rel, winEnd);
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
            final suffix = right < text.length || lineText.cutRight
                ? ellipsis
                : '';
            final snippet = '$prefix${text.substring(left, right)}$suffix';
            final caretX =
                seg.width(prefix) + seg.width(text.substring(left, rel));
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

/// Where a parse failed in the bytes of its text: the line and column (in
/// UTF-16 units) and the extent of the line.
final class _ErrorPlace {
  _ErrorPlace(this.offset, this.line, this.column, this.start, this.end);

  /// Counts the lines up to the byte [offset] of [bytes] in one loop.
  factory _ErrorPlace.of(Uint8List bytes, int offset) {
    var line = 1;
    var start = 0;
    for (var i = 0; i < offset; i++) {
      if (bytes[i] == 0x0A) {
        line++;
        start = i + 1;
      }
    }
    var end = offset;
    while (end < bytes.length && bytes[end] != 0x0A) {
      end++;
    }
    if (end > start && bytes[end - 1] == 0x0D) {
      end--;
    }
    final at = offset > end ? end : offset;
    var column = 1;
    for (var i = start; i < at; i++) {
      final b = bytes[i];
      if ((b & 0xC0) != 0x80) {
        column += b >= 0xF0 ? 2 : 1;
      }
    }
    return _ErrorPlace(at, line, column, start, end);
  }

  /// The byte the place is at, within its line.
  final int offset;
  final int line;
  final int column;

  /// Where the line starts and ends in the bytes.
  final int start;
  final int end;

  /// The part of the line [radius] bytes each way round the place, as
  /// text, with the place in it and whether the line goes on past either
  /// end.
  ({String text, int rel, bool cutLeft, bool cutRight}) text(
    Uint8List bytes,
    int radius,
  ) {
    var from = math.max(start, offset - radius);
    while (from < offset && (bytes[from] & 0xC0) == 0x80) {
      from++;
    }
    var to = math.min(end, offset + radius);
    while (to < end && (bytes[to] & 0xC0) == 0x80) {
      to++;
    }
    return (
      text: utf8.decode(
        Uint8List.sublistView(bytes, from, to),
        allowMalformed: true,
      ),
      rel: utf8
          .decode(
            Uint8List.sublistView(bytes, from, offset),
            allowMalformed: true,
          )
          .length,
      cutLeft: from > start,
      cutRight: to < end,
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
