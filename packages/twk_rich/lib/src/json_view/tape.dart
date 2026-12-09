/// The structural tape: a JSON document as two `uint32` words a node in
/// one typed list, scanned from UTF-8 in one pass (no `jsonDecode`, no
/// object a node), or made from a Dart value behind the same interface.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// How deep a document may nest: a tape's depth is 12 bits.
const jsonMaxDepth = 4095;

/// The direct children of a container a jump table entry is every.
const jsonJumpStride = 256;

/// The kinds of a node, in the low 3 bits of its first word.
abstract final class JsonKind {
  /// An object: its entries are key nodes and value nodes in pairs.
  static const object = 0;

  /// An array.
  static const array = 1;

  /// A string, or a key.
  static const string = 2;

  /// A number, as written.
  static const number = 3;

  /// `true`.
  static const trueValue = 4;

  /// `false`.
  static const falseValue = 5;

  /// `null`.
  static const nullValue = 6;

  /// A value that cannot be shown as one: `<cycle>`, the error a `toJson`
  /// threw (a tape made from a Dart value only).
  static const marker = 7;
}

const _fEscapes = 0x08;
const _fKey = 0x10;
const _fContainer = 0x20;
const _fFlat = 0x40;
const _fLast = 0x80;

// bits 8.. of the first word: the length of a scalar's text, this much
// meaning "see _longs"; the depth of a container
const _lenEscape = 0xFFFFFF;

/// A text that is a segment of a path: `.name` where it is an identifier,
/// else `["a key"]`; an [int] as an index.
void writeJsonPathSegment(StringBuffer out, Object segment) {
  if (segment is int) {
    out
      ..write('[')
      ..write(segment)
      ..write(']');
    return;
  }
  final name = '$segment';
  if (_identifier.hasMatch(name)) {
    out
      ..write('.')
      ..write(name);
  } else {
    out
      ..write('[')
      ..write(jsonEncode(name))
      ..write(']');
  }
}

final _identifier = RegExp(r'^[A-Za-z_$][A-Za-z0-9_$]*$');

/// A JSON document as a tape of nodes.
///
/// A node is two words (8 bytes): the kind, the flags, and the length of its
/// text (the depth, for a container); and the start of its text in the
/// source (or the place of its value in the list of values of a tape made
/// from a Dart value), or, for a container, its id. What only a container
/// has is in lists by that id: how many entries, the node after its last
/// descendant, its parent, its jump table. The parent and the depth of a
/// scalar are found from the container that holds it. In an object each
/// entry is two nodes in a row, a key and its value; the value's node is
/// what a row stands for.
///
/// Nothing is decoded until asked for: [keyText] and [stringText] read the
/// slice they are asked about, unescaping only a string that has escapes.
final class JsonTape {
  JsonTape._(
    this._w,
    this.nodeCount,
    this._text,
    this._values,
    this._raws,
    this._counts,
    this._jumpStarts,
    this._containerNodes,
    this._containerEnds,
    this._containerParents,
    this._containerBits,
    this._containerRank,
    this._longs,
    this._jump,
    this.root,
  );

  /// Scans [text], JSON, in one pass; the paths of its values start with
  /// [root]. The tape keeps [text] itself, no copy of it. Throws a
  /// [FormatException] with the offset (in UTF-16 code units, as
  /// `jsonDecode` gives it) where the text is not JSON.
  factory JsonTape.parse(String text, {String root = r'$'}) {
    final scanner = _Scanner(text)..run();
    return scanner.assembler.finish(text: text, root: root);
  }

  /// The tape of the Dart value [value]: a [Map], a [List] (a [Set] as
  /// one), a [String], a [num], a [bool] or null; any other object as what
  /// its `toJson()` gives, or its `toString()`; a value inside itself as
  /// `<cycle>`. [sortKeys] orders the keys of the maps.
  factory JsonTape.fromObject(
    Object? value, {
    bool sortKeys = false,
    String root = r'$',
  }) {
    final b = _ObjectBuilder(sortKeys)..put(value);
    return b.assembler.finish(
      values: b.values,
      raws: b.raws,
      root: root,
    );
  }

  final Uint32List _w;

  /// How many nodes there are.
  final int nodeCount;

  final String? _text;
  final List<Object?>? _values;
  final List<Object?>? _raws;
  final Int32List _counts;
  // by container id, only of those with a jump table
  final Map<int, int> _jumpStarts;
  final Int32List _containerNodes;
  final Int32List _containerEnds;
  final Int32List _containerParents;

  /// A bit a node, set for a container, and how many are set before each
  /// word of them: the rank of a node among the containers, at once.
  final Uint32List _containerBits;
  final Int32List _containerRank;
  final Map<int, int> _longs;
  final Uint32List _jump;

  /// The first segment of the paths.
  final String root;

  /// How many objects and arrays there are.
  int get containerCount => _containerNodes.length;

  /// How many jump entries there are in all.
  int get jumpTotal => _jump.length;

  /// How many bytes the typed lists of the tape take (not the source).
  int get byteSize =>
      _w.lengthInBytes +
      _counts.lengthInBytes +
      _containerNodes.lengthInBytes +
      _containerEnds.lengthInBytes +
      _containerParents.lengthInBytes +
      _containerBits.lengthInBytes +
      _containerRank.lengthInBytes +
      _jump.lengthInBytes;

  /// The length of the source text the tape holds (the string it was
  /// scanned from, not a copy); 0 for a tape made from a value.
  int get sourceLength => _text?.length ?? 0;

  // ---------------------------------------------------------- structure --

  /// The kind of [n], one of [JsonKind].
  int kind(int n) => _w[n << 1] & 0x7;

  /// How many levels below the root [n] is.
  int depth(int n) {
    final w = _w[n << 1];
    if ((w & _fContainer) != 0) {
      return (w >> 8) & 0xFFF;
    }
    final p = parent(n);
    return p < 0 ? 0 : ((_w[p << 1] >> 8) & 0xFFF) + 1;
  }

  /// Whether [n] is an object or an array.
  bool isContainer(int n) => (_w[n << 1] & _fContainer) != 0;

  /// Whether [n] is an object.
  bool isObject(int n) => (_w[n << 1] & (_fContainer | 0x7)) == _fContainer;

  /// Whether [n] is the key node of an entry of an object.
  bool isKey(int n) => (_w[n << 1] & _fKey) != 0;

  /// Whether [n] is a container whose entries are all scalars.
  bool isFlat(int n) => (_w[n << 1] & _fFlat) != 0;

  /// The parent of [n]; -1 for the root.
  int parent(int n) {
    if (isContainer(n)) {
      return _containerParents[_cid(n)];
    }
    // the last container that starts before [n] and the ones around it:
    // the first that reaches [n]
    final word = n >> 5;
    final below = _containerBits[word] & ((1 << (n & 31)) - 1);
    final lo = _containerRank[word] + _popCount(below);
    for (var c = lo - 1; c >= 0;) {
      if (_containerEnds[c] > n) {
        return _containerNodes[c];
      }
      final p = _containerParents[c];
      if (p < 0) {
        return -1;
      }
      c = _cid(p);
    }
    return -1;
  }

  /// The node after the last node of the subtree of [n].
  int end(int n) {
    final i = n << 1;
    return (_w[i] & _fContainer) != 0 ? _containerEnds[_w[i + 1]] : n + 1;
  }

  static int _popCount(int word) {
    final a = word - ((word >> 1) & 0x55555555);
    final b = (a & 0x33333333) + ((a >> 2) & 0x33333333);
    final c = (b + (b >> 4)) & 0x0F0F0F0F;
    return ((c * 0x01010101) & 0xFFFFFFFF) >> 24;
  }

  int _cid(int n) => _w[(n << 1) + 1];

  /// The id of the container [n], an index of `0 until containerCount`.
  int containerId(int n) => _cid(n);

  /// The node of the container with id [cid].
  int containerNode(int cid) => _containerNodes[cid];

  /// How many entries the container [n] has (0 for anything else).
  int childCount(int n) =>
      (_w[n << 1] & _fContainer) != 0 ? _counts[_cid(n)] : 0;

  /// Whether [n] is an object or array with entries.
  bool hasEntries(int n) => childCount(n) > 0;

  /// Whether the value [n] is the one of its parent's entries that comes
  /// last.
  bool isLast(int n) => n == 0 || (_w[n << 1] & _fLast) != 0;

  /// Whether [n] stands in an object: it has a key node before it.
  bool inObject(int n) => n > 0 && !isKey(n) && isKey(n - 1);

  /// The value node of the first entry of the container [n].
  int firstChild(int n) => isObject(n) ? n + 2 : n + 1;

  /// The value node of the entry that follows the value node [c].
  int nextSibling(int c) => inObject(c) ? end(c) + 1 : end(c);

  int _tableLength(int n) {
    final count = childCount(n);
    return isFlat(n) || count <= jsonJumpStride
        ? 0
        : (count - 1) ~/ jsonJumpStride;
  }

  /// Where the jump entries of [n] start in [_jump] and how many there are
  /// (entry `j - 1` is the value node of child `j * 256`).
  int jumpStart(int n) => _jumpStarts[_cid(n)]!;

  /// How many jump entries the container [n] has.
  int jumpLength(int n) => _tableLength(n);

  /// The value node of the entry [k] of the container [n]: at once for a
  /// container of scalars, else from the jump table and at most 255 steps.
  int child(int n, int k) {
    assert(k >= 0 && k < childCount(n), 'entry $k of ${childCount(n)}');
    final obj = isObject(n);
    if (isFlat(n)) {
      return obj ? n + 2 + 2 * k : n + 1 + k;
    }
    final j = k ~/ jsonJumpStride;
    var c = j == 0 ? firstChild(n) : _jump[_jumpStarts[_cid(n)]! + j - 1];
    for (var r = k - j * jsonJumpStride; r > 0; r--) {
      c = obj ? end(c) + 1 : end(c);
    }
    return c;
  }

  /// The index of the value node [c] among the entries of its parent.
  int indexInParent(int c) {
    final p = parent(c);
    assert(p >= 0, 'the root has no parent');
    final obj = isObject(p);
    if (isFlat(p)) {
      return obj ? (c - p - 2) >> 1 : c - p - 1;
    }
    final (block, from) = _blockOf(p, c);
    var k = block * jsonJumpStride;
    for (var x = from; x != c; x = obj ? end(x) + 1 : end(x)) {
      k++;
    }
    return k;
  }

  /// The jump block of [c], an entry of [p], and the node its walk starts
  /// at: the entry before it that has a jump entry.
  (int, int) _blockOf(int p, int c) {
    final len = _tableLength(p);
    if (len == 0) {
      return (0, firstChild(p));
    }
    final start = _jumpStarts[_cid(p)]!;
    // the last entry <= c
    var lo = 0;
    var hi = len;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_jump[start + mid] <= c) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo == 0 ? (0, firstChild(p)) : (lo, _jump[start + lo - 1]);
  }

  /// The node the jump block number [block] of the container [n] starts
  /// at: its entry `block * 256`.
  int blockStartNode(int n, int block) =>
      block == 0 ? firstChild(n) : _jump[_jumpStarts[_cid(n)]! + block - 1];

  /// The node where the jump block of the value node [c] in [p] starts,
  /// and the block's number.
  (int, int) blockOf(int p, int c) {
    final (block, from) = _blockOf(p, c);
    return (block, from);
  }

  // ------------------------------------------------------------ decoding --

  /// Whether the text of [n] has escapes (a string only).
  bool hasEscapes(int n) => (_w[n << 1] & _fEscapes) != 0;

  /// The source text, where the tape was scanned from one; null for a
  /// tape made from a value. [textStart] and [textLength] are offsets (in
  /// code units) into it.
  String? get source => _text;

  /// Where the text of the scalar [n] starts in [source], undecoded: the
  /// content of a string (between its quotes, escapes as written), the
  /// digits of a number.
  int textStart(int n) => _w[(n << 1) + 1];

  /// How many code units the text of the scalar [n] takes in [source].
  int textLength(int n) {
    final len = _w[n << 1] >> 8;
    return len == _lenEscape ? _longs[n]! : len;
  }

  /// Whether the key of the value node [n] is [name]: compared on the
  /// source, decoded only where the key has escapes.
  bool keyIs(int n, String name) => inObject(n) && _keyIs(n - 1, name);

  /// The key of the value node [n] as text; null where it is in an array
  /// or is the root.
  String? keyText(int n) => inObject(n) ? _keyOf(n - 1) : null;

  String _keyOf(int keyNode) {
    final values = _values;
    if (values != null) {
      return '${values[_w[(keyNode << 1) + 1]]}';
    }
    return _decode(
      textStart(keyNode),
      textLength(keyNode),
      hasEscapes(keyNode),
      null,
    ).$1;
  }

  /// The key of the value node [n] as it was given: a [String] or an
  /// [int]; null in an array.
  Object? keyObject(int n) {
    if (!inObject(n)) {
      return null;
    }
    final values = _values;
    return values != null ? values[_w[((n - 1) << 1) + 1]] : _keyOf(n - 1);
  }

  /// The text of the string [n], the first [max] characters of it when
  /// given, and whether it was cut there.
  (String, bool) stringText(int n, int? max) {
    final values = _values;
    if (values != null) {
      final text = values[_w[(n << 1) + 1]]! as String;
      if (max == null) {
        return (text, false);
      }
      var count = 0;
      var at = 0;
      while (at < text.length) {
        if (count == max) {
          return (text.substring(0, at), true);
        }
        final c = text.codeUnitAt(at);
        at += c >= 0xD800 && c <= 0xDBFF && at + 1 < text.length ? 2 : 1;
        count++;
      }
      return (text, false);
    }
    return _decode(textStart(n), textLength(n), hasEscapes(n), max);
  }

  /// The text of a number, `true`, `false` or `null` as it was written, or
  /// of a marker.
  String scalarText(int n) {
    final i = n << 1;
    switch (_w[i] & 0x7) {
      case JsonKind.trueValue:
        return 'true';
      case JsonKind.falseValue:
        return 'false';
      case JsonKind.nullValue:
        return 'null';
    }
    final values = _values;
    if (values != null) {
      return '${values[_w[i + 1]]}';
    }
    final s = _w[i + 1];
    return _text!.substring(s, s + textLength(n));
  }

  /// Decodes `len` code units of the source from `start`: unescaped when
  /// [escapes], at most [max] characters (code points).
  (String, bool) _decode(int start, int len, bool escapes, int? max) {
    final b = _text!;
    final end = start + len;
    if (!escapes) {
      if (max == null) {
        return (b.substring(start, end), false);
      }
      var count = 0;
      var i = start;
      while (i < end) {
        if (count == max) {
          return (b.substring(start, i), true);
        }
        final c = b.codeUnitAt(i);
        i += c >= 0xD800 && c <= 0xDBFF && i + 1 < end ? 2 : 1;
        count++;
      }
      return (b.substring(start, end), false);
    }
    final out = <int>[];
    var count = 0;
    var lastHigh = false;
    var i = start;
    while (i < end) {
      var cp = b.codeUnitAt(i);
      var width = 1;
      if (cp == 0x5C) {
        final e = b.codeUnitAt(i + 1);
        width = 2;
        switch (e) {
          case 0x62:
            cp = 8;
          case 0x66:
            cp = 12;
          case 0x6E:
            cp = 10;
          case 0x72:
            cp = 13;
          case 0x74:
            cp = 9;
          case 0x75:
            cp = 0;
            for (var h = 0; h < 4; h++) {
              cp = cp * 16 + _hex(b.codeUnitAt(i + 2 + h));
            }
            width = 6;
          default:
            cp = e;
        }
      }
      final low = cp >= 0xDC00 && cp <= 0xDFFF;
      if (!(low && lastHigh)) {
        if (max != null && count == max) {
          return (String.fromCharCodes(out), true);
        }
        count++;
      }
      lastHigh = cp >= 0xD800 && cp <= 0xDBFF;
      out.add(cp);
      i += width;
    }
    return (String.fromCharCodes(out), false);
  }

  static int _hex(int c) =>
      c <= 0x39 ? c - 0x30 : (c >= 0x61 ? c - 0x61 + 10 : c - 0x41 + 10);

  // ------------------------------------------------------------- paths --

  /// The path of the value [n], as [writeJsonPathSegment] writes its
  /// segments after [root]: built on demand, a copy and a reveal want it.
  String pathOf(int n) {
    final segments = <Object>[];
    for (var v = n; v > 0; v = parent(v)) {
      final p = parent(v);
      if (isObject(p)) {
        final key = keyObject(v);
        segments.add(key is int ? key : '$key');
      } else {
        segments.add(indexInParent(v));
      }
    }
    final out = StringBuffer(root);
    for (var i = segments.length - 1; i >= 0; i--) {
      writeJsonPathSegment(out, segments[i]);
    }
    return out.toString();
  }

  /// The node at [path], one [pathOf] wrote; -1 for none.
  int resolve(String path) {
    final segments = parseJsonPath(path, root);
    if (segments == null) {
      return -1;
    }
    var n = 0;
    for (final segment in segments) {
      if (!isContainer(n)) {
        return -1;
      }
      final next = _entry(n, segment);
      if (next < 0) {
        return -1;
      }
      n = next;
    }
    return n;
  }

  /// The ancestors of [n], the root first, [n] itself not among them.
  List<int> ancestors(int n) {
    final out = <int>[];
    for (var p = parent(n); p >= 0; p = parent(p)) {
      out.add(p);
    }
    return out.reversed.toList();
  }

  int _entry(int n, Object segment) {
    final count = childCount(n);
    if (isObject(n)) {
      var c = firstChild(n);
      for (var k = 0; k < count; k++) {
        if (_keyIs(c - 1, segment)) {
          return c;
        }
        c = end(c) + 1;
      }
      return -1;
    }
    if (segment is! int || segment < 0 || segment >= count) {
      return -1;
    }
    return child(n, segment);
  }

  bool _keyIs(int keyNode, Object segment) {
    final values = _values;
    if (values != null) {
      final key = values[_w[(keyNode << 1) + 1]];
      return segment is int
          ? key == segment
          : (key is String && key == segment);
    }
    if (segment is! String) {
      return false;
    }
    final len = textLength(keyNode);
    if (!hasEscapes(keyNode)) {
      return len == segment.length &&
          _text!.startsWith(segment, textStart(keyNode));
    }
    return _keyOf(keyNode) == segment;
  }

  // ------------------------------------------------------------- values --

  /// The value of [n] as Dart values: for a tape made from a value, what
  /// it was given as; else a [Map], [List], [String], [num], [bool] or
  /// null as `jsonDecode` makes them.
  Object? valueOf(int n) {
    final raws = _raws;
    if (raws != null) {
      return raws[n];
    }
    return _decodeValue(n);
  }

  Object? _decodeValue(int n) {
    switch (kind(n)) {
      case JsonKind.object:
        final map = <String, Object?>{};
        var c = firstChild(n);
        for (var k = childCount(n); k > 0; k--) {
          map[_keyOf(c - 1)] = _decodeValue(c);
          c = end(c) + 1;
        }
        return map;
      case JsonKind.array:
        final list = <Object?>[];
        var c = firstChild(n);
        for (var k = childCount(n); k > 0; k--) {
          list.add(_decodeValue(c));
          c = end(c);
        }
        return list;
      case JsonKind.string:
        return stringText(n, null).$1;
      case JsonKind.number:
        return num.parse(scalarText(n));
      case JsonKind.trueValue:
        return true;
      case JsonKind.falseValue:
        return false;
      case JsonKind.nullValue:
        return null;
      default:
        return scalarText(n);
    }
  }

  /// The value [n] as JSON text, indented two blanks a level.
  String encode(int n) {
    final out = StringBuffer();
    _encode(n, 0, out);
    return out.toString();
  }

  void _encode(int n, int level, StringSink out) {
    switch (kind(n)) {
      case JsonKind.object:
      case JsonKind.array:
        final obj = isObject(n);
        final count = childCount(n);
        if (count == 0) {
          out.write(obj ? '{}' : '[]');
          return;
        }
        out.write(obj ? '{' : '[');
        var c = firstChild(n);
        final pad = '  ' * (level + 1);
        for (var k = 0; k < count; k++) {
          out
            ..write(k == 0 ? '\n' : ',\n')
            ..write(pad);
          if (obj) {
            out
              ..write(jsonEncode(_keyOf(c - 1)))
              ..write(': ');
          }
          _encode(c, level + 1, out);
          c = obj ? end(c) + 1 : end(c);
        }
        out
          ..write('\n')
          ..write('  ' * level)
          ..write(obj ? '}' : ']');
      case JsonKind.string:
        out.write(jsonEncode(stringText(n, null).$1));
      case JsonKind.number:
        final text = scalarText(n);
        final finite =
            _values == null || (double.tryParse(text)?.isFinite ?? false);
        out.write(finite ? text : jsonEncode(text));
      case JsonKind.marker:
        out.write(jsonEncode(scalarText(n)));
      default:
        out.write(scalarText(n));
    }
  }
}

/// The segments of [path], which starts with [root]: an [int] for `[0]`,
/// a [String] for `.name` and `["a key"]`; null where it is not one
/// [writeJsonPathSegment]s write.
List<Object>? parseJsonPath(String path, String root) {
  if (!path.startsWith(root)) {
    return null;
  }
  final out = <Object>[];
  var i = root.length;
  while (i < path.length) {
    final c = path.codeUnitAt(i);
    if (c == 0x2E) {
      final from = ++i;
      while (i < path.length &&
          path.codeUnitAt(i) != 0x2E &&
          path.codeUnitAt(i) != 0x5B) {
        i++;
      }
      out.add(path.substring(from, i));
    } else if (c == 0x5B) {
      i++;
      if (i < path.length && path.codeUnitAt(i) == 0x22) {
        final from = i++;
        while (i < path.length && path.codeUnitAt(i) != 0x22) {
          i += path.codeUnitAt(i) == 0x5C ? 2 : 1;
        }
        i++;
        if (i >= path.length || path.codeUnitAt(i) != 0x5D) {
          return null;
        }
        try {
          out.add(jsonDecode(path.substring(from, i)) as String);
        } on FormatException {
          return null;
        }
        i++;
      } else {
        final from = i;
        while (i < path.length && path.codeUnitAt(i) != 0x5D) {
          i++;
        }
        if (i >= path.length) {
          return null;
        }
        final index = int.tryParse(path.substring(from, i));
        if (index == null) {
          return null;
        }
        out.add(index);
        i++;
      }
    } else {
      return null;
    }
  }
  return out;
}

/// Builds the lists of a tape node by node.
final class _Assembler {
  _Assembler(int estimate) : _w = Uint32List(math.max(estimate, 16) * 2);

  Uint32List _w;
  var n = 0;
  var _counts = Int32List(16);
  final _jumpStarts = <int, int>{};
  var _containerNodes = Int32List(16);
  var _containerEnds = Int32List(16);
  var _containerParents = Int32List(16);
  var containers = 0;
  var _jump = Uint32List(16);
  var _jumpLength = 0;
  final _longs = <int, int>{};

  // the open containers
  final _stNode = Int32List(jsonMaxDepth + 1);
  final _stCount = Int32List(jsonMaxDepth + 1);
  final _stLast = Int32List(jsonMaxDepth + 1);
  final _stFlat = Uint8List(jsonMaxDepth + 1);
  final stObject = Uint8List(jsonMaxDepth + 1);
  var sp = 0;

  void _add(int w0, int w1) {
    final i = n << 1;
    if (i + 2 > _w.length) {
      final bigger = Uint32List(_w.length + (_w.length >> 1) + 16)
        ..setRange(0, i, _w);
      _w = bigger;
    }
    _w[i] = w0;
    _w[i + 1] = w1;
    n++;
  }

  int get _parent => sp == 0 ? -1 : _stNode[sp - 1];

  /// Opens an object or array; its node.
  int open(int kind) {
    final node = n;
    final cid = containers++;
    if (cid == _counts.length) {
      _counts = _grow32(_counts);
      _containerNodes = _grow32(_containerNodes);
      _containerEnds = _grow32(_containerEnds);
      _containerParents = _grow32(_containerParents);
    }
    _containerNodes[cid] = node;
    _containerParents[cid] = _parent;
    if (sp > 0) {
      _stCount[sp - 1]++;
      _stFlat[sp - 1] = 0;
      _stLast[sp - 1] = node;
    }
    _add(kind | _fContainer | (sp << 8), cid);
    _stNode[sp] = node;
    _stCount[sp] = 0;
    _stFlat[sp] = 1;
    stObject[sp] = kind == JsonKind.object ? 1 : 0;
    sp++;
    return node;
  }

  static Int32List _grow32(Int32List list) =>
      Int32List(list.length * 2)..setRange(0, list.length, list);

  /// Adds the value node of a scalar: its text is [length] long from [at].
  int scalar(int kind, int flags, int at, int length) {
    final node = n;
    if (sp > 0) {
      _stCount[sp - 1]++;
      _stLast[sp - 1] = node;
    }
    _add(kind | flags | (_lengthWord(node, length) << 8), at);
    return node;
  }

  int _lengthWord(int node, int length) {
    if (length < _lenEscape) {
      return length;
    }
    _longs[node] = length;
    return _lenEscape;
  }

  /// Adds the key node of the entry about to be added to the open object.
  void key(int flags, int at, int length) {
    final node = n;
    _add(
      JsonKind.string | _fKey | flags | (_lengthWord(node, length) << 8),
      at,
    );
  }

  /// Closes the container opened last.
  void close() {
    sp--;
    final node = _stNode[sp];
    final i = node << 1;
    final cid = _w[i + 1];
    final count = _stCount[sp];
    _counts[cid] = count;
    _containerEnds[cid] = n;
    if (count > 0) {
      _w[_stLast[sp] << 1] |= _fLast;
    }
    if (_stFlat[sp] == 1) {
      _w[i] |= _fFlat;
    } else if (count > jsonJumpStride) {
      _buildJump(node, cid, count);
    }
  }

  void _buildJump(int node, int cid, int count) {
    final obj = (_w[node << 1] & 0x7) == JsonKind.object;
    _jumpStarts[cid] = _jumpLength;
    var c = obj ? node + 2 : node + 1;
    for (var k = 1; k < count; k++) {
      final i = c << 1;
      final e = (_w[i] & _fContainer) != 0 ? _containerEnds[_w[i + 1]] : c + 1;
      c = obj ? e + 1 : e;
      if (k % jsonJumpStride == 0) {
        if (_jumpLength == _jump.length) {
          _jump = Uint32List(_jump.length * 2)..setRange(0, _jumpLength, _jump);
        }
        _jump[_jumpLength++] = c;
      }
    }
  }

  JsonTape finish({
    required String root,
    String? text,
    List<Object?>? values,
    List<Object?>? raws,
  }) {
    final words = n << 1;
    // a list with room to spare is copied to one that fits
    final w = _w.length - words > words >> 3
        ? Uint32List.sublistView(_w, 0, words).sublist(0)
        : Uint32List.sublistView(_w, 0, words);
    final bits = Uint32List((n >> 5) + 1);
    final rank = Int32List(bits.length);
    for (var c = 0; c < containers; c++) {
      final node = _containerNodes[c];
      bits[node >> 5] |= 1 << (node & 31);
    }
    for (var i = 1; i < bits.length; i++) {
      rank[i] = rank[i - 1] + JsonTape._popCount(bits[i - 1]);
    }
    Int32List fit(Int32List l) =>
        Int32List.sublistView(l, 0, containers).sublist(0);
    return JsonTape._(
      w,
      n,
      text,
      values,
      raws,
      fit(_counts),
      _jumpStarts,
      fit(_containerNodes),
      fit(_containerEnds),
      fit(_containerParents),
      bits,
      rank,
      _longs,
      Uint32List.sublistView(_jump, 0, _jumpLength).sublist(0),
      root,
    );
  }
}

/// Scans JSON text into an assembler.
final class _Scanner {
  _Scanner(this.b) : len = b.length, assembler = _Assembler(b.length ~/ 6);

  final String b;
  final int len;
  final _Assembler assembler;
  var _escapes = false;

  Never _unexpected(int at) =>
      throw FormatException('Unexpected character', null, at);

  Never _eof() => throw FormatException('Unexpected end of input', null, len);

  int _ws(int from) {
    var i = from;
    while (i < len) {
      final c = b.codeUnitAt(i);
      if (c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09) {
        i++;
      } else {
        break;
      }
    }
    return i;
  }

  /// The index of the quote that ends the string whose text starts at
  /// [from].
  int _string(int from) {
    _escapes = false;
    var i = from;
    while (true) {
      if (i >= len) {
        throw FormatException('Unterminated string', null, len);
      }
      final c = b.codeUnitAt(i);
      if (c == 0x22) {
        return i;
      }
      if (c == 0x5C) {
        _escapes = true;
        i++;
        if (i >= len) {
          _eof();
        }
        switch (b.codeUnitAt(i)) {
          case 0x22 || 0x5C || 0x2F || 0x62 || 0x66 || 0x6E || 0x72 || 0x74:
            break;
          case 0x75:
            for (var h = 1; h <= 4; h++) {
              if (i + h >= len) {
                _eof();
              }
              final x = b.codeUnitAt(i + h);
              if (!((x >= 0x30 && x <= 0x39) ||
                  (x >= 0x41 && x <= 0x46) ||
                  (x >= 0x61 && x <= 0x66))) {
                throw FormatException('Invalid unicode escape', null, i + h);
              }
            }
            i += 4;
          default:
            throw FormatException('Invalid escape', null, i);
        }
      } else if (c < 0x20) {
        throw FormatException('Control character in string', null, i);
      }
      i++;
    }
  }

  int _digits(int from) {
    var i = from;
    while (i < len && b.codeUnitAt(i) >= 0x30 && b.codeUnitAt(i) <= 0x39) {
      i++;
    }
    if (i == from) {
      if (i >= len) {
        _eof();
      }
      _unexpected(i);
    }
    return i;
  }

  /// The end of the number that starts at [from].
  int _number(int from) {
    var i = from;
    if (b.codeUnitAt(i) == 0x2D) {
      i++;
      if (i >= len) {
        _eof();
      }
    }
    if (b.codeUnitAt(i) == 0x30) {
      i++;
    } else if (b.codeUnitAt(i) >= 0x31 && b.codeUnitAt(i) <= 0x39) {
      i = _digits(i);
    } else {
      _unexpected(i);
    }
    if (i < len && b.codeUnitAt(i) == 0x2E) {
      i = _digits(i + 1);
    }
    if (i < len && (b.codeUnitAt(i) == 0x65 || b.codeUnitAt(i) == 0x45)) {
      i++;
      if (i < len && (b.codeUnitAt(i) == 0x2B || b.codeUnitAt(i) == 0x2D)) {
        i++;
      }
      i = _digits(i);
    }
    return i;
  }

  int _word(int i, String word) {
    for (var k = 0; k < word.length; k++) {
      if (i + k >= len) {
        _eof();
      }
      // as jsonDecode does, the word is what is at fault
      if (b.codeUnitAt(i + k) != word.codeUnitAt(k)) {
        _unexpected(i);
      }
    }
    return i + word.length;
  }

  void run() {
    final a = assembler;
    var i = _ws(0);
    var needKey = false;
    while (true) {
      if (i >= len) {
        _eof();
      }
      if (needKey) {
        if (b.codeUnitAt(i) != 0x22) {
          _unexpected(i);
        }
        final stop = _string(i + 1);
        a.key(_escapes ? _fEscapes : 0, i + 1, stop - i - 1);
        i = _ws(stop + 1);
        if (i >= len) {
          _eof();
        }
        if (b.codeUnitAt(i) != 0x3A) {
          _unexpected(i);
        }
        i = _ws(i + 1);
        if (i >= len) {
          _eof();
        }
        needKey = false;
      }
      final c = b.codeUnitAt(i);
      var done = false;
      if (c == 0x7B || c == 0x5B) {
        if (a.sp >= jsonMaxDepth) {
          throw FormatException('Nesting too deep', null, i);
        }
        a.open(c == 0x7B ? JsonKind.object : JsonKind.array);
        i = _ws(i + 1);
        if (i >= len) {
          _eof();
        }
        if (b.codeUnitAt(i) == (c == 0x7B ? 0x7D : 0x5D)) {
          a.close();
          i++;
          done = true;
        } else {
          needKey = c == 0x7B;
          continue;
        }
      } else if (c == 0x22) {
        final stop = _string(i + 1);
        a.scalar(
          JsonKind.string,
          _escapes ? _fEscapes : 0,
          i + 1,
          stop - i - 1,
        );
        i = stop + 1;
        done = true;
      } else if (c == 0x2D || (c >= 0x30 && c <= 0x39)) {
        final stop = _number(i);
        a.scalar(JsonKind.number, 0, i, stop - i);
        i = stop;
        done = true;
      } else if (c == 0x74) {
        a.scalar(JsonKind.trueValue, 0, i, 4);
        i = _word(i, 'true');
        done = true;
      } else if (c == 0x66) {
        a.scalar(JsonKind.falseValue, 0, i, 5);
        i = _word(i, 'false');
        done = true;
      } else if (c == 0x6E) {
        a.scalar(JsonKind.nullValue, 0, i, 4);
        i = _word(i, 'null');
        done = true;
      } else {
        _unexpected(i);
      }
      assert(done, 'a value was read');
      // what follows a value
      while (true) {
        i = _ws(i);
        if (a.sp == 0) {
          if (i != len) {
            _unexpected(i);
          }
          return;
        }
        if (i >= len) {
          _eof();
        }
        final d = b.codeUnitAt(i);
        final obj = a.stObject[a.sp - 1] == 1;
        if (d == 0x2C) {
          i = _ws(i + 1);
          needKey = obj;
          break;
        }
        if (d == (obj ? 0x7D : 0x5D)) {
          a.close();
          i++;
          continue;
        }
        _unexpected(i);
      }
    }
  }
}

/// Makes a tape of a Dart value.
final class _ObjectBuilder {
  _ObjectBuilder(this.sortKeys);

  final bool sortKeys;
  final assembler = _Assembler(64);
  final values = <Object?>[];
  final raws = <Object?>[];

  // the values (as given, and as JSON) of the containers open
  final _above = <Object>[];

  void _scalar(int kind, Object? text, Object? raw) {
    final at = values.length;
    values.add(text);
    assembler.scalar(kind, 0, at, 0);
    raws.add(raw);
  }

  void _marker(String text, Object? raw) => _scalar(JsonKind.marker, text, raw);

  void put(Object? raw) {
    final json = _jsonOf(raw);
    switch (json) {
      case _Marker(:final text):
        _marker(text, raw);
      case null:
        assembler.scalar(JsonKind.nullValue, 0, 0, 0);
        raws.add(raw);
      case final bool b:
        assembler.scalar(b ? JsonKind.trueValue : JsonKind.falseValue, 0, 0, 0);
        raws.add(raw);
      case final String s:
        _scalar(JsonKind.string, s, raw);
      case final num x:
        _scalar(JsonKind.number, '$x', raw);
      case final Map<Object?, Object?> map:
        _container(JsonKind.object, raw, map, () => _entries(map));
      case final List<Object?> list:
        _container(JsonKind.array, raw, list, () {
          for (final item in list) {
            put(item);
          }
        });
      default:
        _marker('$json', raw);
    }
  }

  void _container(int kind, Object? raw, Object json, void Function() body) {
    if (assembler.sp >= jsonMaxDepth) {
      _marker('<too deep>', raw);
      return;
    }
    assembler.open(kind);
    raws.add(raw);
    _above
      ..add(raw!)
      ..add(json);
    body();
    _above
      ..removeLast()
      ..removeLast();
    assembler.close();
  }

  void _entries(Map<Object?, Object?> map) {
    final keys = map.keys.toList();
    if (sortKeys) {
      keys.sort((a, b) => '$a'.compareTo('$b'));
    }
    // a key that is neither a string nor an int is its text, told apart
    // from the other keys by a number where they are alike
    final used = {
      for (final key in keys)
        if (key is String) key,
    };
    for (final key in keys) {
      final Object segment;
      if (key is String || key is int) {
        segment = key!;
      } else {
        var text = '$key';
        for (var n = 2; used.contains(text); n++) {
          text = '$key ($n)';
        }
        used.add(text);
        segment = text;
      }
      final at = values.length;
      values.add(segment);
      assembler.key(0, at, 0);
      raws.add(null);
      put(map[key]);
    }
  }

  /// [raw] as JSON: a JSON value as it is (a [Set] as a list), a marker
  /// for one of the values above it, else what its `toJson()` gives, or
  /// its `toString()` where it has none.
  Object? _jsonOf(Object? raw) {
    if (raw == null || raw is String || raw is num || raw is bool) {
      return raw;
    }
    if (_isAbove(raw)) {
      return _cycle;
    }
    if (raw is Map || raw is List) {
      return raw;
    }
    if (raw is Set) {
      return raw.toList(growable: false);
    }
    Object? json;
    try {
      // whatever it is, it may have one
      json = (raw as dynamic).toJson();
      // a method it does not have
      // ignore: avoid_catching_errors
    } on NoSuchMethodError {
      return '$raw';
      // what a toJson throws shows in its place, whatever it is
      // ignore: avoid_catches_without_on_clauses
    } catch (error) {
      return _Marker('<toJson() threw $error>');
    }
    if (json == null || json is String || json is num || json is bool) {
      return json;
    }
    if (_isAbove(json)) {
      return _cycle;
    }
    if (json is Map || json is List) {
      return json;
    }
    if (json is Set) {
      return json.toList(growable: false);
    }
    return '$json';
  }

  bool _isAbove(Object value) {
    for (var i = _above.length - 1; i >= 0; i--) {
      if (identical(_above[i], value)) {
        return true;
      }
    }
    return false;
  }
}

/// What stands in for a value that cannot be shown as one.
final class _Marker {
  const _Marker(this.text);

  final String text;
}

const _cycle = _Marker('<cycle>');
