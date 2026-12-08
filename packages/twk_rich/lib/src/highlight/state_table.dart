/// The states a lexer ends a line in, interned: [StateTable], [StateId] and
/// [LexStateNode].
library;

/// A state a lexer ended a line in, as the number of its node in a
/// [StateTable]. Two states of one table are equal exactly when their ids
/// are, in one comparison however deep they nest. [root] is where a source
/// starts, and what a lexer returns when nothing is open.
extension type const StateId(int id) {
  /// The state of the start of a source: nothing open.
  static const root = StateId(0);

  /// Whether this is the [root] state.
  bool get isRoot => id == 0;
}

/// One state of a [StateTable]: the [mode] a lexer is in, such as a string,
/// a block comment or code interpolated in a string, above the state it
/// returns to ([parent]), which is null at the bottom.
///
/// A node is made by [StateTable.node] only, so one table holds one node
/// for equal fields and nodes are equal when they are identical.
final class LexStateNode {
  LexStateNode._(
    this.lang,
    this.mode,
    this.flags,
    this.text,
    this.parent,
    this.inner,
    this.depth,
    this._hash,
    this._table,
  );

  /// The language the node embeds, as its registry numbers them
  /// (`LanguageRegistry.idOf`), for a node a lexer made to hand lines to
  /// the language of a Markdown fence or a heredoc; 0 for any other.
  final int lang;

  /// What lexing is inside of, as the lexer numbers its modes.
  final int mode;

  /// What the mode needs as a number: how deep comments or brackets nest,
  /// the flags of a string, counters.
  final int flags;

  /// What the mode needs as text, such as the word that ends a heredoc.
  final String text;

  /// The node lexing returns to when this one ends; null at the bottom.
  final LexStateNode? parent;

  /// For a node that embeds a language, the state that language is in, a
  /// chain of its own that ends in null at its bottom, which the host
  /// lexer hands to the guest's lexer (`TokenScanner.embed`); null for the
  /// guest's root state and for every node that embeds nothing.
  final LexStateNode? inner;

  /// How many nodes there are down to the bottom, through [parent] and
  /// [inner], this one included: 1 at the bottom, at most
  /// [StateTable.maxDepth].
  final int depth;

  final int _hash;
  final StateTable _table;
  LexStateNode? _next; // the next in the bucket of the same hash

  /// A node like this one with [flags] instead, in the same table.
  LexStateNode withFlags(int flags) => _table.node(
    mode,
    flags: flags,
    text: text,
    parent: parent,
    inner: inner,
    lang: lang,
  );

  /// A node like this one with [inner] (the guest's state, null for its
  /// root) and, when given, [flags] instead, in the same table.
  LexStateNode withInner(LexStateNode? inner, {int? flags}) => _table.node(
    mode,
    flags: flags ?? this.flags,
    text: text,
    parent: parent,
    inner: inner,
    lang: lang,
  );

  /// The number of this node in its table; changes when the table
  /// collects.
  int get id => _id;
  var _id = 0;

  @override
  String toString() =>
      'LexStateNode($mode, flags: $flags, text: $text, parent: $parent)';
}

/// The states of one source, each held once: `node(...)` of the same
/// fields is the same node and the same [StateId], so comparing states, at
/// the end of a line or of a checkpoint, is comparing two integers.
///
/// A state nests at most [maxDepth] deep: a node asked for above that is
/// not made, the parent is what comes back, so the table does not grow
/// with the nesting of the source. Past [collectAt] nodes the owner
/// collects ([collect]) what its live states do not reach.
final class StateTable {
  /// An empty table, which holds only the root state.
  StateTable();

  /// How deep states nest at most.
  static const maxDepth = 64;

  /// How many nodes the table holds before its owner is to [collect].
  static const collectAt = 65536;

  final List<LexStateNode?> _nodes = [null];
  var _buckets = <int, LexStateNode>{};

  /// How many states the table holds, the root included.
  int get length => _nodes.length;

  /// Whether the table has grown past [collectAt].
  bool get wantsCollect => _nodes.length > collectAt;

  /// The node of [id]; null for the root.
  LexStateNode? operator [](StateId id) => _nodes[id.id];

  /// The state of [node], the root for null.
  StateId idOf(LexStateNode? node) => StateId(node?._id ?? 0);

  /// The node of a state in [mode] above [parent] (the root when null), with
  /// the number [flags] and the [text] it needs, the [lang] it embeds and
  /// the [inner] state of that guest. At [maxDepth] nesting it is [parent]
  /// itself: nothing is pushed. An [inner] that is [maxDepth] deep itself
  /// is left out: the guest starts again from its root.
  LexStateNode node(
    int mode, {
    int flags = 0,
    String text = '',
    LexStateNode? parent,
    LexStateNode? inner,
    int lang = 0,
  }) {
    if (parent != null && parent.depth >= maxDepth) {
      return parent;
    }
    final guest = inner != null && inner.depth >= maxDepth ? null : inner;
    var hash = mode * 0x9E3779B1 + lang;
    hash = (hash ^ (hash >>> 29)) * 0x85EBCA6B + flags;
    hash = (hash ^ (hash >>> 31)) * 0xC2B2AE35 + text.hashCode;
    hash = (hash ^ (hash >>> 27)) * 0x9E3779B1 + (parent?._hash ?? 0);
    hash = (hash ^ (hash >>> 25)) * 0x85EBCA6B + (guest?._hash ?? 0);
    hash ^= hash >>> 32;
    for (var n = _buckets[hash]; n != null; n = n._next) {
      if (n.mode == mode &&
          n.flags == flags &&
          n.lang == lang &&
          identical(n.parent, parent) &&
          identical(n.inner, guest) &&
          n.text == text) {
        return n;
      }
    }
    final made =
        LexStateNode._(
            lang,
            mode,
            flags,
            text,
            parent,
            guest,
            1 + _deeper(parent, guest),
            hash,
            this,
          )
          .._next = _buckets[hash]
          .._id = _nodes.length;
    _buckets[hash] = made;
    _nodes.add(made);
    return made;
  }

  static int _deeper(LexStateNode? parent, LexStateNode? inner) {
    final p = parent?.depth ?? 0;
    final i = inner?.depth ?? 0;
    return p > i ? p : i;
  }

  /// The state of one node of [mode] with [flags] and [text] at the bottom.
  StateId state(int mode, {int flags = 0, String text = ''}) =>
      idOf(node(mode, flags: flags, text: text));

  /// Forgets the nodes the [roots] do not reach, renumbering the rest, and
  /// rewrites [roots] to the new numbers (a negative entry is skipped).
  void collect(List<int> roots) {
    final live = <LexStateNode>{};
    final pending = <LexStateNode>[];
    for (final r in roots) {
      final node = r > 0 ? _nodes[r] : null;
      if (node != null) {
        pending.add(node);
      }
    }
    while (pending.isNotEmpty) {
      final n = pending.removeLast();
      if (!live.add(n)) {
        continue;
      }
      if (n.parent != null) {
        pending.add(n.parent!);
      }
      if (n.inner != null) {
        pending.add(n.inner!);
      }
    }
    final old = [..._nodes];
    final byOld = <int, int>{0: 0};
    _nodes
      ..clear()
      ..add(null);
    _buckets = {};
    // ascending old order keeps a parent before its children
    for (final n in old) {
      if (n == null || !live.contains(n)) {
        continue;
      }
      byOld[n._id] = _nodes.length;
      n._id = _nodes.length;
      n._next = _buckets[n._hash];
      _buckets[n._hash] = n;
      _nodes.add(n);
    }
    for (var i = 0; i < roots.length; i++) {
      if (roots[i] >= 0) {
        roots[i] = byOld[roots[i]]!;
      }
    }
  }
}
