/// A JSONPath (RFC 9535) compiled once and run over a [JsonTape]: the
/// nodes it selects are found by walking the tape, with no map or list
/// built of the document, in slices of a budget of operations.
library;

import 'tape.dart';

/// Why a text is not a JSONPath this engine runs.
class JsonPathException implements FormatException {
  /// An error at [offset] of [query].
  JsonPathException(this.message, this.query, [this.offset]);

  @override
  final String message;

  /// The text that was parsed.
  final String query;

  @override
  final int? offset;

  @override
  dynamic get source => query;

  @override
  String toString() =>
      'JsonPathException: $message'
      '${offset == null ? '' : ' (at $offset)'}';
}

/// A text that is a valid JSONPath of RFC 9535 which this engine does not
/// run (a regular expression that is not a literal).
final class JsonPathUnsupported extends JsonPathException {
  /// An unsupported construct at [offset] of [query].
  JsonPathUnsupported(super.message, super.query, [super.offset]);
}

/// A regular expression of a query, to be run over the strings of the
/// document by the guarded path of the search, not in the evaluation.
final class JsonRegexSpec {
  /// The expression: [pattern], matched against the whole string when
  /// [full].
  const JsonRegexSpec(this.pattern, this.full);

  /// The expression as written.
  final String pattern;

  /// Whether the whole string is to match (`match()`), else a part of it
  /// (`search()`, `=~`).
  final bool full;

  /// The expression to give a `RegExp` (multi-line: the worker's flags),
  /// the whole-string kind anchored at the ends of the text.
  String get dartPattern {
    final p = _dotMatchesNoLineBreak(pattern);
    return full ? r'(?<![\s\S])(?:' + p + r')(?![\s\S])' : p;
  }

  // an I-Regexp `.` is any character but a line feed or a carriage return
  // (a Dart one also leaves out U+2028 and U+2029)
  static String _dotMatchesNoLineBreak(String p) {
    if (!p.contains('.')) {
      return p;
    }
    final out = StringBuffer();
    var inClass = false;
    for (var i = 0; i < p.length; i++) {
      final c = p[i];
      if (c == r'\' && i + 1 < p.length) {
        out
          ..write(c)
          ..write(p[++i]);
      } else if (inClass) {
        inClass = c != ']';
        out.write(c);
      } else if (c == '[') {
        inClass = true;
        out.write(c);
      } else {
        out.write(c == '.' ? r'[^\n\r]' : c);
      }
    }
    return '$out';
  }

  @override
  bool operator ==(Object other) =>
      other is JsonRegexSpec && other.pattern == pattern && other.full == full;

  @override
  int get hashCode => Object.hash(pattern, full);
}

/// What says whether the string of a node matches a regular expression of
/// the query: the evaluation does not run one itself.
abstract interface class JsonRegexOracle {
  /// Whether the string [node] matches the expression [regex] of
  /// [JsonPath.regexes].
  bool matches(int regex, int node);
}

// ------------------------------------------------------------- syntax --

sealed class _Sel {}

final class _NameSel extends _Sel {
  _NameSel(this.name);
  final String name;
}

final class _IndexSel extends _Sel {
  _IndexSel(this.index);
  final int index;
}

final class _WildSel extends _Sel {}

final class _SliceSel extends _Sel {
  _SliceSel(this.start, this.end, this.step);
  final int? start;
  final int? end;
  final int? step;
}

final class _FilterSel extends _Sel {
  _FilterSel(this.expr);
  final _Expr expr;
}

final class _Segment {
  _Segment(this.descendant, this.sels);
  final bool descendant;
  final List<_Sel> sels;
}

final class _Query {
  _Query(this.absolute, this.segments);
  final bool absolute;
  final List<_Segment> segments;

  bool get singular => segments.every(
    (s) =>
        !s.descendant &&
        s.sels.length == 1 &&
        (s.sels[0] is _NameSel || s.sels[0] is _IndexSel),
  );
}

// logical expressions
sealed class _Expr {}

final class _Or extends _Expr {
  _Or(this.a, this.b);
  final _Expr a;
  final _Expr b;
}

final class _And extends _Expr {
  _And(this.a, this.b);
  final _Expr a;
  final _Expr b;
}

final class _Not extends _Expr {
  _Not(this.a);
  final _Expr a;
}

final class _Test extends _Expr {
  _Test(this.query);
  final _Query query;
}

final class _Cmp extends _Expr {
  _Cmp(this.op, this.a, this.b);
  final String op;
  final _Val a;
  final _Val b;
}

final class _Rx extends _Expr {
  _Rx(this.regex, this.arg);
  // an index of JsonPath.regexes, or -1 where the expression is not valid
  // (nothing matches it)
  final int regex;
  final _Val arg;
}

// what a comparison compares
sealed class _Val {}

final class _Lit extends _Val {
  _Lit(this.value);
  final Object? value;
}

final class _Sing extends _Val {
  _Sing(this.query);
  final _Query query;
}

final class _Len extends _Val {
  _Len(this.arg);
  final _Val arg;
}

final class _Count extends _Val {
  _Count(this.query);
  final _Query query;
}

final class _One extends _Val {
  _One(this.query);
  final _Query query;
}

// ------------------------------------------------------------- parser --

const _maxInt = 9007199254740991;
const _big = 9007199254740991;

int _clamp(int v, int lo, int hi) => v < lo ? lo : (v > hi ? hi : v);

final class _Parser {
  _Parser(this.s);

  final String s;
  var i = 0;
  final regexes = <JsonRegexSpec>[];

  Never fail(String why, [int? at]) => throw JsonPathException(why, s, at ?? i);

  bool get done => i >= s.length;
  int get cur => i < s.length ? s.codeUnitAt(i) : -1;

  void ws() {
    while (i < s.length) {
      final c = s.codeUnitAt(i);
      if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D) {
        i++;
      } else {
        break;
      }
    }
  }

  bool eat(String t) {
    if (s.startsWith(t, i)) {
      i += t.length;
      return true;
    }
    return false;
  }

  _Query parse() {
    if (cur != 0x24) {
      fail(r'a query starts with $');
    }
    i++;
    final segs = segments();
    if (!done) {
      fail('unexpected ${s[i]}');
    }
    return _Query(true, segs);
  }

  List<_Segment> segments() {
    final out = <_Segment>[];
    while (true) {
      final before = i;
      ws();
      final seg = segment();
      if (seg == null) {
        i = before;
        return out;
      }
      out.add(seg);
    }
  }

  _Segment? segment() {
    if (eat('..')) {
      if (cur == 0x5B) {
        return _Segment(true, bracketed());
      }
      if (cur == 0x2A) {
        i++;
        return _Segment(true, [_WildSel()]);
      }
      final name = shorthand();
      if (name == null) {
        fail('a name, * or [ after ..');
      }
      return _Segment(true, [_NameSel(name)]);
    }
    if (cur == 0x2E) {
      i++;
      if (cur == 0x2A) {
        i++;
        return _Segment(false, [_WildSel()]);
      }
      final name = shorthand();
      if (name == null) {
        fail('a name or * after .');
      }
      return _Segment(false, [_NameSel(name)]);
    }
    if (cur == 0x5B) {
      return _Segment(false, bracketed());
    }
    return null;
  }

  static bool _nameFirst(int c) =>
      (c >= 0x41 && c <= 0x5A) ||
      (c >= 0x61 && c <= 0x7A) ||
      c == 0x5F ||
      c >= 0x80;

  String? shorthand() {
    if (done || !_nameFirst(cur)) {
      return null;
    }
    final start = i;
    while (!done && (_nameFirst(cur) || (cur >= 0x30 && cur <= 0x39))) {
      i++;
    }
    return s.substring(start, i);
  }

  List<_Sel> bracketed() {
    i++; // [
    final out = <_Sel>[];
    while (true) {
      ws();
      out.add(selector());
      ws();
      if (cur == 0x2C) {
        i++;
        continue;
      }
      if (cur == 0x5D) {
        i++;
        return out;
      }
      fail('expected , or ]');
    }
  }

  _Sel selector() {
    final c = cur;
    if (c == 0x22 || c == 0x27) {
      return _NameSel(stringLiteral());
    }
    if (c == 0x2A) {
      i++;
      return _WildSel();
    }
    if (c == 0x3F) {
      i++;
      ws();
      return _FilterSel(logicalOr());
    }
    // an index or a slice
    int? start;
    if (c == 0x2D || (c >= 0x30 && c <= 0x39)) {
      start = integer();
    }
    ws();
    if (cur != 0x3A) {
      if (start == null) {
        fail('a selector');
      }
      return _IndexSel(start);
    }
    i++;
    ws();
    int? end;
    if (cur == 0x2D || (cur >= 0x30 && cur <= 0x39)) {
      end = integer();
    }
    ws();
    int? step;
    if (cur == 0x3A) {
      i++;
      ws();
      if (cur == 0x2D || (cur >= 0x30 && cur <= 0x39)) {
        step = integer();
      }
    }
    return _SliceSel(start, end, step);
  }

  /// An integer of a selector: no leading zeros, not `-0`, within I-JSON.
  int integer() {
    final start = i;
    if (cur == 0x2D) {
      i++;
    }
    final digits = i;
    while (!done && cur >= 0x30 && cur <= 0x39) {
      i++;
    }
    if (i == digits) {
      fail('digits');
    }
    if (s.codeUnitAt(digits) == 0x30 && i - digits > 1) {
      fail('a leading zero', start);
    }
    final text = s.substring(start, i);
    if (text == '-0') {
      fail('-0', start);
    }
    final v = int.tryParse(text);
    if (v == null || v.abs() > _maxInt) {
      fail('an integer out of range', start);
    }
    return v;
  }

  String stringLiteral() {
    final quote = cur;
    i++;
    final out = StringBuffer();
    while (true) {
      if (done) {
        fail('an unterminated string');
      }
      final c = cur;
      if (c == quote) {
        i++;
        return out.toString();
      }
      if (c < 0x20) {
        fail('a control character in a string');
      }
      if (c != 0x5C) {
        out.writeCharCode(c);
        i++;
        continue;
      }
      i++;
      final e = cur;
      i++;
      switch (e) {
        case 0x62:
          out.writeCharCode(8);
        case 0x66:
          out.writeCharCode(12);
        case 0x6E:
          out.writeCharCode(10);
        case 0x72:
          out.writeCharCode(13);
        case 0x74:
          out.writeCharCode(9);
        case 0x2F:
        case 0x5C:
          out.writeCharCode(e);
        case 0x22 when quote == 0x22:
        case 0x27 when quote == 0x27:
          out.writeCharCode(e);
        case 0x75:
          final u = hex4();
          if (u >= 0xD800 && u <= 0xDBFF) {
            if (!s.startsWith(r'\u', i)) {
              fail('a lone surrogate');
            }
            i += 2;
            final lo = hex4();
            if (lo < 0xDC00 || lo > 0xDFFF) {
              fail('a lone surrogate');
            }
            out
              ..writeCharCode(u)
              ..writeCharCode(lo);
          } else if (u >= 0xDC00 && u <= 0xDFFF) {
            fail('a lone surrogate');
          } else {
            out.writeCharCode(u);
          }
        default:
          fail('an escape');
      }
    }
  }

  int hex4() {
    if (i + 4 > s.length) {
      fail('four hex digits');
    }
    final t = s.substring(i, i + 4);
    if (!RegExp(r'^[0-9a-fA-F]{4}$').hasMatch(t)) {
      fail('four hex digits');
    }
    i += 4;
    return int.parse(t, radix: 16);
  }

  // ---------------------------------------------------------- filters --

  _Expr logicalOr() {
    var a = logicalAnd();
    while (true) {
      ws();
      if (s.startsWith('||', i)) {
        i += 2;
        ws();
        a = _Or(a, logicalAnd());
      } else {
        return a;
      }
    }
  }

  _Expr logicalAnd() {
    var a = basic();
    while (true) {
      ws();
      if (s.startsWith('&&', i)) {
        i += 2;
        ws();
        a = _And(a, basic());
      } else {
        return a;
      }
    }
  }

  _Expr basic() {
    var negate = false;
    if (cur == 0x21) {
      negate = true;
      i++;
      ws();
    }
    _Expr wrap(_Expr e) => negate ? _Not(e) : e;
    if (cur == 0x28) {
      i++;
      ws();
      final e = logicalOr();
      ws();
      if (cur != 0x29) {
        fail('a )');
      }
      i++;
      return wrap(e);
    }
    final term = this.term();
    ws();
    final op = comparisonOp();
    if (op != null) {
      if (negate) {
        fail('! before a comparison');
      }
      ws();
      final right = this.term();
      if (op == '=~') {
        if (right is! _Lit || right.value is! _RegexLiteral) {
          fail('a /regular expression/ after =~');
        }
        final id = regexId((right.value! as _RegexLiteral).pattern, false);
        return _Rx(id, comparable(term));
      }
      return _Cmp(op, comparable(term), comparable(right));
    }
    if (term is _Query) {
      return wrap(_Test(term));
    }
    if (term is _Expr) {
      return wrap(term);
    }
    fail('a test or a comparison');
  }

  String? comparisonOp() {
    for (final op in const ['==', '!=', '<=', '>=', '<', '>', '=~']) {
      if (s.startsWith(op, i)) {
        i += op.length;
        return op;
      }
    }
    return null;
  }

  _Val comparable(Object? t) {
    if (t is _Lit) {
      if (t.value is _RegexLiteral) {
        fail('a regular expression outside =~');
      }
      return t;
    }
    if (t is _Query) {
      if (!t.singular) {
        fail('a query that is not singular in a comparison');
      }
      return _Sing(t);
    }
    if (t is _Val) {
      return t;
    }
    fail('a comparable');
  }

  /// A literal, a query or a function call: a [_Lit], a [_Query], a [_Val]
  /// (a function of a value type) or an [_Expr] (of a logical type).
  Object term() {
    final c = cur;
    if (c == 0x40 || c == 0x24) {
      i++;
      return _Query(c == 0x24, segments());
    }
    if (c == 0x22 || c == 0x27) {
      return _Lit(stringLiteral());
    }
    if (c == 0x2D || (c >= 0x30 && c <= 0x39)) {
      return _Lit(number());
    }
    if (c == 0x2F) {
      return _Lit(_RegexLiteral(regexLiteral()));
    }
    final start = i;
    while (!done &&
        ((cur >= 0x61 && cur <= 0x7A) ||
            (cur >= 0x30 && cur <= 0x39 && i > start) ||
            cur == 0x5F)) {
      i++;
    }
    final name = s.substring(start, i);
    if (name.isEmpty) {
      fail('an expression');
    }
    if (cur == 0x28) {
      i++;
      return function(name, start);
    }
    switch (name) {
      case 'true':
        return _Lit(true);
      case 'false':
        return _Lit(false);
      case 'null':
        return _Lit(null);
    }
    fail('an expression', start);
  }

  num number() {
    final start = i;
    if (cur == 0x2D) {
      i++;
    }
    final digits = i;
    while (!done && cur >= 0x30 && cur <= 0x39) {
      i++;
    }
    if (i == digits) {
      fail('digits');
    }
    if (s.codeUnitAt(digits) == 0x30 && i - digits > 1) {
      fail('a leading zero', start);
    }
    var isInt = true;
    if (cur == 0x2E) {
      i++;
      final f = i;
      while (!done && cur >= 0x30 && cur <= 0x39) {
        i++;
      }
      if (i == f) {
        fail('digits after .');
      }
      isInt = false;
    }
    if (cur == 0x65 || cur == 0x45) {
      i++;
      if (cur == 0x2B || cur == 0x2D) {
        i++;
      }
      final e = i;
      while (!done && cur >= 0x30 && cur <= 0x39) {
        i++;
      }
      if (i == e) {
        fail('digits of an exponent');
      }
      isInt = false;
    }
    final text = s.substring(start, i);
    return isInt
        ? (int.tryParse(text) ?? double.parse(text))
        : double.parse(text);
  }

  String regexLiteral() {
    i++; // /
    final out = StringBuffer();
    while (true) {
      if (done) {
        fail('an unterminated regular expression');
      }
      final c = cur;
      if (c == 0x2F) {
        i++;
        return out.toString();
      }
      if (c == 0x5C && i + 1 < s.length) {
        if (s.codeUnitAt(i + 1) == 0x2F) {
          out.write('/');
        } else {
          out
            ..write(r'\')
            ..writeCharCode(s.codeUnitAt(i + 1));
        }
        i += 2;
        continue;
      }
      out.writeCharCode(c);
      i++;
    }
  }

  int regexId(String pattern, bool full) {
    try {
      RegExp(JsonRegexSpec(pattern, full).dartPattern, unicode: true);
    } on FormatException {
      return -1;
    }
    final spec = JsonRegexSpec(pattern, full);
    final at = regexes.indexOf(spec);
    if (at >= 0) {
      return at;
    }
    regexes.add(spec);
    return regexes.length - 1;
  }

  Object function(String name, int start) {
    final args = <Object>[];
    ws();
    if (cur != 0x29) {
      while (true) {
        ws();
        args.add(term());
        ws();
        if (cur == 0x2C) {
          i++;
          continue;
        }
        break;
      }
    }
    if (cur != 0x29) {
      fail('a ) after the arguments');
    }
    i++;
    _Val value(Object a) {
      if (a is _Lit && a.value is! _RegexLiteral) {
        return a;
      }
      if (a is _Query && a.singular) {
        return _Sing(a);
      }
      if (a is _Val) {
        return a;
      }
      fail('an argument of a value type', start);
    }

    _Query nodes(Object a) => a is _Query ? a : fail('a query', start);
    void arity(int n) {
      if (args.length != n) {
        fail('$name takes $n arguments', start);
      }
    }

    switch (name) {
      case 'length':
        arity(1);
        return _Len(value(args[0]));
      case 'count':
        arity(1);
        return _Count(nodes(args[0]));
      case 'value':
        arity(1);
        return _One(nodes(args[0]));
      case 'match':
      case 'search':
        arity(2);
        final text = value(args[0]);
        final p = value(args[1]);
        if (p is _Lit && p.value is String) {
          final full = name == 'match';
          final id = regexId(p.value! as String, full);
          return _Rx(id, text);
        }
        if (p is _Lit) {
          // a pattern that is no string matches nothing
          return _Rx(-1, text);
        }
        throw JsonPathUnsupported(
          'the pattern of $name is not a string literal',
          s,
          start,
        );
    }
    fail('unknown function $name', start);
  }
}

// a `/re/` of the `=~` operator, until the comparison takes it
final class _RegexLiteral {
  _RegexLiteral(this.pattern);
  final String pattern;
}

// --------------------------------------------------------------- path --

/// A JSONPath, parsed and checked once.
final class JsonPath {
  JsonPath._(this.source, this._query, this.regexes);

  /// Parses [query]; throws a [JsonPathException] where it is not RFC
  /// 9535's (with the `=~` operator and `/regular expressions/` added),
  /// and a [JsonPathUnsupported] where it is but this does not run it.
  factory JsonPath.parse(String query) {
    final parser = _Parser(query);
    final q = parser.parse();
    final path = JsonPath._(query, q, List.unmodifiable(parser.regexes));
    return path;
  }

  /// The text it was made of.
  final String source;

  final _Query _query;

  /// The regular expressions of its filters, to be answered by a
  /// [JsonRegexOracle] by their index.
  final List<JsonRegexSpec> regexes;

  /// Whether it selects at most one node.
  bool get isSingular => _query.singular;

  /// The nodes it selects of [doc], in order (one may come more than
  /// once), run to the end: [oracle] answers its regular expressions, and
  /// by default they are run in this isolate, unguarded.
  List<int> select(JsonTape doc, {JsonRegexOracle? oracle}) {
    final run = JsonPathRun(this, doc, oracle: oracle);
    final out = <int>[];
    run.step(_big, out.add);
    return out;
  }
}

/// An oracle that runs the regular expressions where it is asked, in this
/// isolate and with no limit: for tests and small documents.
final class DirectRegexOracle implements JsonRegexOracle {
  /// An oracle of [path]'s expressions over [doc].
  DirectRegexOracle(this.path, this.doc)
    : _regexes = [
        for (final r in path.regexes)
          RegExp(r.dartPattern, multiLine: true, unicode: true),
      ];

  /// The query.
  final JsonPath path;

  /// The document.
  final JsonTape doc;
  final List<RegExp> _regexes;

  @override
  bool matches(int regex, int node) =>
      doc.kind(node) == JsonKind.string &&
      _regexes[regex].hasMatch(doc.stringText(node, null).$1);
}

final class _Nothing {
  const _Nothing();
}

const _nothing = _Nothing();

// a node as an operand of a comparison
final class _Ref {
  const _Ref(this.node);
  final int node;
}

/// A run of a [JsonPath] over a tape, a slice of operations at a time.
///
/// What a step does costs [ops]: a node visited, a key compared, a filter
/// tested count one each; a step ends once it has spent its units, so the
/// work between two ends is the units and what one node costs (a filter
/// with a query in it is tested whole).
final class JsonPathRun {
  /// A run of [path] over [doc] from the root.
  JsonPathRun(this.path, this.doc, {JsonRegexOracle? oracle})
    : _oracle =
          oracle ??
          (path.regexes.isEmpty ? null : DirectRegexOracle(path, doc)) {
    _it = _seg(path._query.segments, 0, 0).iterator;
  }

  /// The query.
  final JsonPath path;

  /// The document.
  final JsonTape doc;
  final JsonRegexOracle? _oracle;
  late final Iterator<int> _it;
  var _done = false;

  /// The operations spent so far.
  var ops = 0;
  int _limit = _big;

  /// Whether every node is found.
  bool get isDone => _done;

  /// Works for about [units] operations, giving each node found to [hit];
  /// returns whether it is done.
  bool step(int units, void Function(int node) hit) {
    if (_done) {
      return true;
    }
    _limit = units >= _big - ops ? _big : ops + units;
    while (_it.moveNext()) {
      final v = _it.current;
      if (v == _pause) {
        return false;
      }
      hit(v);
      if (ops >= _limit) {
        return false;
      }
    }
    _done = true;
    return true;
  }

  static const _pause = -1;

  // ------------------------------------------------------- selection --

  Iterable<int> _seg(List<_Segment> segs, int i, int node) sync* {
    if (i == segs.length) {
      ops++;
      yield node;
      return;
    }
    final seg = segs[i];
    if (!seg.descendant) {
      yield* _select(segs, i, seg, node);
      return;
    }
    final end = doc.end(node);
    var v = node;
    while (v < end) {
      ops++;
      if (ops >= _limit) {
        yield _pause;
      }
      if (doc.isKey(v)) {
        v++;
        continue;
      }
      if (doc.isContainer(v)) {
        yield* _select(segs, i, seg, v);
        if (doc.isFlat(v)) {
          v = doc.end(v);
          continue;
        }
      }
      v++;
    }
  }

  Iterable<int> _select(
    List<_Segment> segs,
    int i,
    _Segment seg,
    int node,
  ) sync* {
    final last = i + 1 == segs.length;
    final container = doc.isContainer(node);
    if (!container) {
      return;
    }
    final obj = doc.isObject(node);
    final count = doc.childCount(node);
    for (final sel in seg.sels) {
      switch (sel) {
        case _NameSel():
          if (!obj) {
            break;
          }
          var c = doc.firstChild(node);
          for (var k = count; k > 0; k--) {
            ops++;
            if (ops >= _limit) {
              yield _pause;
            }
            if (doc.keyIs(c, sel.name)) {
              if (last) {
                ops++;
                yield c;
              } else {
                yield* _seg(segs, i + 1, c);
              }
              break;
            }
            c = doc.end(c) + 1;
          }
        case _IndexSel():
          if (obj) {
            break;
          }
          final k = sel.index < 0 ? count + sel.index : sel.index;
          if (k >= 0 && k < count) {
            final c = doc.child(node, k);
            if (last) {
              ops++;
              yield c;
            } else {
              yield* _seg(segs, i + 1, c);
            }
          }
        case _WildSel():
          var c = doc.firstChild(node);
          for (var k = count; k > 0; k--) {
            ops++;
            if (ops >= _limit) {
              yield _pause;
            }
            if (last) {
              yield c;
            } else {
              yield* _seg(segs, i + 1, c);
            }
            c = obj ? doc.end(c) + 1 : doc.end(c);
          }
        case _SliceSel():
          if (obj) {
            break;
          }
          final step = sel.step ?? 1;
          if (step == 0) {
            break;
          }
          int norm(int v) => v >= 0 ? v : count + v;
          int lower;
          int upper;
          if (step > 0) {
            final ns = norm(sel.start ?? 0);
            final ne = norm(sel.end ?? count);
            lower = _clamp(ns, 0, count);
            upper = _clamp(ne, 0, count);
          } else {
            final ns = norm(sel.start ?? count - 1);
            final ne = norm(sel.end ?? -count - 1);
            upper = _clamp(ns, -1, count - 1);
            lower = _clamp(ne, -1, count - 1);
          }
          if (step > 0) {
            var k = lower;
            var c = k < upper ? doc.child(node, k) : -1;
            while (k < upper) {
              ops++;
              if (ops >= _limit) {
                yield _pause;
              }
              if (last) {
                yield c;
              } else {
                yield* _seg(segs, i + 1, c);
              }
              if (step == 1) {
                c = doc.end(c);
                k++;
              } else {
                k += step;
                if (k < upper) {
                  c = doc.child(node, k);
                }
              }
            }
          } else {
            var k = upper;
            while (lower < k) {
              ops++;
              if (ops >= _limit) {
                yield _pause;
              }
              final c = doc.child(node, k);
              if (last) {
                yield c;
              } else {
                yield* _seg(segs, i + 1, c);
              }
              k += step;
            }
          }
        case _FilterSel():
          var c = doc.firstChild(node);
          for (var k = count; k > 0; k--) {
            ops++;
            if (ops >= _limit) {
              yield _pause;
            }
            if (_test(sel.expr, c)) {
              if (last) {
                yield c;
              } else {
                yield* _seg(segs, i + 1, c);
              }
            }
            c = obj ? doc.end(c) + 1 : doc.end(c);
          }
      }
    }
  }

  // --------------------------------------------------------- filters --

  // the first node of a query from [cur], the nodes of it counted (up to
  // two) and the one there is: run at once, whatever the slice
  int _count(_Query q, int cur, int most) {
    final saved = _limit;
    _limit = _big;
    var n = 0;
    final it = _seg(q.segments, 0, q.absolute ? 0 : cur).iterator;
    while (n < most && it.moveNext()) {
      n++;
      _last = it.current;
    }
    _limit = saved;
    return n;
  }

  var _last = -1;

  bool _test(_Expr e, int cur) {
    switch (e) {
      case _Or():
        return _test(e.a, cur) || _test(e.b, cur);
      case _And():
        return _test(e.a, cur) && _test(e.b, cur);
      case _Not():
        return !_test(e.a, cur);
      case _Test():
        if (e.query.singular) {
          return _walk(e.query, cur) >= 0;
        }
        return _count(e.query, cur, 1) > 0;
      case _Rx():
        final v = _val(e.arg, cur);
        if (e.regex < 0 || v is! _Ref || doc.kind(v.node) != JsonKind.string) {
          return false;
        }
        return _oracle!.matches(e.regex, v.node);
      case _Cmp():
        return _compare(e, cur);
    }
  }

  // the node of a singular query from [cur]; -1 for none
  int _walk(_Query q, int cur) {
    var n = q.absolute ? 0 : cur;
    for (final seg in q.segments) {
      ops++;
      final sel = seg.sels[0];
      if (!doc.isContainer(n)) {
        return -1;
      }
      switch (sel) {
        case _NameSel():
          if (!doc.isObject(n)) {
            return -1;
          }
          var c = doc.firstChild(n);
          var found = -1;
          for (var k = doc.childCount(n); k > 0; k--) {
            ops++;
            if (doc.keyIs(c, sel.name)) {
              found = c;
              break;
            }
            c = doc.end(c) + 1;
          }
          if (found < 0) {
            return -1;
          }
          n = found;
        case _IndexSel():
          if (doc.isObject(n)) {
            return -1;
          }
          final count = doc.childCount(n);
          final k = sel.index < 0 ? count + sel.index : sel.index;
          if (k < 0 || k >= count) {
            return -1;
          }
          n = doc.child(n, k);
        default:
          return -1;
      }
    }
    return n;
  }

  // a value of a comparison: a literal, a [_Ref] to a node, or nothing
  Object? _val(_Val v, int cur) {
    switch (v) {
      case _Lit():
        return v.value;
      case _Sing():
        final n = _walk(v.query, cur);
        return n < 0 ? _nothing : _Ref(n);
      case _Count():
        return _count(v.query, cur, _big);
      case _One():
        return _count(v.query, cur, 2) == 1 ? _Ref(_last) : _nothing;
      case _Len():
        final a = _val(v.arg, cur);
        if (a is String) {
          return a.runes.length;
        }
        if (a is _Ref) {
          switch (doc.kind(a.node)) {
            case JsonKind.string:
              return _stringLength(a.node);
            case JsonKind.array:
            case JsonKind.object:
              return doc.childCount(a.node);
          }
        }
        return _nothing;
    }
  }

  int _stringLength(int n) {
    final b = doc.source;
    if (b != null && !doc.hasEscapes(n)) {
      var count = 0;
      final s = doc.textStart(n);
      for (var k = s; k < s + doc.textLength(n); k++) {
        final c = b.codeUnitAt(k);
        // a low surrogate after a high one is the same character
        if (c < 0xDC00 ||
            c > 0xDFFF ||
            k == s ||
            !_isHigh(b.codeUnitAt(k - 1))) {
          count++;
        }
      }
      return count;
    }
    return doc.stringText(n, null).$1.runes.length;
  }

  bool _compare(_Cmp e, int cur) {
    final a = _val(e.a, cur);
    final b = _val(e.b, cur);
    switch (e.op) {
      case '==':
        return _equal(a, b);
      case '!=':
        return !_equal(a, b);
      case '<':
        return _less(a, b);
      case '>':
        return _less(b, a);
      case '<=':
        return _less(a, b) || _equal(a, b);
      case '>=':
        return _less(b, a) || _equal(a, b);
    }
    return false;
  }

  // ----------------------------------------------------------- values --

  num? _num(Object? v) {
    if (v is num) {
      return v;
    }
    if (v is _Ref && doc.kind(v.node) == JsonKind.number) {
      return _numberAt(v.node);
    }
    return null;
  }

  num _numberAt(int n) {
    final b = doc.source;
    if (b == null) {
      return num.parse(doc.scalarText(n));
    }
    final s = doc.textStart(n);
    final len = doc.textLength(n);
    // plain integers of up to 15 digits on the slice, nothing built
    if (len <= 16) {
      var k = s;
      var neg = false;
      if (b.codeUnitAt(k) == 0x2D) {
        neg = true;
        k++;
      }
      var v = 0;
      var ok = k < s + len;
      for (; k < s + len; k++) {
        final d = b.codeUnitAt(k) - 0x30;
        if (d < 0 || d > 9) {
          ok = false;
          break;
        }
        v = v * 10 + d;
      }
      if (ok) {
        return neg ? -v : v;
      }
    }
    return double.parse(b.substring(s, s + len));
  }

  // a string operand: a Dart string, or a node's text
  bool _isString(Object? v) =>
      v is String || (v is _Ref && doc.kind(v.node) == JsonKind.string);

  String _text(Object? v) =>
      v is String ? v : doc.stringText((v! as _Ref).node, null).$1;

  bool _equal(Object? a, Object? b) {
    if (identical(a, _nothing) || identical(b, _nothing)) {
      return identical(a, b);
    }
    if (a is _Ref && b is _Ref) {
      return _deepEqual(a.node, b.node);
    }
    if (a is _Ref) {
      return _nodeEqual(a.node, b);
    }
    if (b is _Ref) {
      return _nodeEqual(b.node, a);
    }
    return a == b;
  }

  bool _nodeEqual(int n, Object? lit) {
    switch (doc.kind(n)) {
      case JsonKind.number:
        return lit is num && _numberAt(n) == lit;
      case JsonKind.string:
        if (lit is! String) {
          return false;
        }
        return _stringEquals(n, lit);
      case JsonKind.trueValue:
        return lit == true;
      case JsonKind.falseValue:
        return lit == false;
      case JsonKind.nullValue:
        return lit == null;
    }
    return false;
  }

  bool _stringEquals(int n, String lit) {
    final b = doc.source;
    if (b != null && !doc.hasEscapes(n)) {
      return doc.textLength(n) == lit.length &&
          b.startsWith(lit, doc.textStart(n));
    }
    return doc.stringText(n, null).$1 == lit;
  }

  bool _deepEqual(int a, int b) {
    final ka = doc.kind(a);
    if (ka != doc.kind(b)) {
      return false;
    }
    switch (ka) {
      case JsonKind.number:
        return _numberAt(a) == _numberAt(b);
      case JsonKind.string:
        final bytes = doc.source;
        if (bytes != null && !doc.hasEscapes(a) && !doc.hasEscapes(b)) {
          final la = doc.textLength(a);
          if (la != doc.textLength(b)) {
            return false;
          }
          final sa = doc.textStart(a);
          final sb = doc.textStart(b);
          for (var k = 0; k < la; k++) {
            if (bytes.codeUnitAt(sa + k) != bytes.codeUnitAt(sb + k)) {
              return false;
            }
          }
          return true;
        }
        return doc.stringText(a, null).$1 == doc.stringText(b, null).$1;
      case JsonKind.array:
        final count = doc.childCount(a);
        if (count != doc.childCount(b)) {
          return false;
        }
        var x = doc.firstChild(a);
        var y = doc.firstChild(b);
        for (var k = 0; k < count; k++) {
          if (!_deepEqual(x, y)) {
            return false;
          }
          x = doc.end(x);
          y = doc.end(y);
        }
        return true;
      case JsonKind.object:
        final count = doc.childCount(a);
        if (count != doc.childCount(b)) {
          return false;
        }
        var x = doc.firstChild(a);
        for (var k = 0; k < count; k++) {
          final name = doc.keyText(x)!;
          final other = _member(b, name);
          if (other < 0 || !_deepEqual(x, other)) {
            return false;
          }
          x = doc.end(x) + 1;
        }
        return true;
    }
    return true;
  }

  int _member(int obj, String name) {
    var c = doc.firstChild(obj);
    for (var k = doc.childCount(obj); k > 0; k--) {
      ops++;
      if (doc.keyIs(c, name)) {
        return c;
      }
      c = doc.end(c) + 1;
    }
    return -1;
  }

  bool _less(Object? a, Object? b) {
    final x = _num(a);
    final y = _num(b);
    if (x != null && y != null) {
      return x < y;
    }
    if (_isString(a) && _isString(b)) {
      return _compareStrings(a, b) < 0;
    }
    return false;
  }

  int _compareStrings(Object? a, Object? b) {
    if (a is _Ref && b is _Ref) {
      final bytes = doc.source;
      if (bytes != null && !doc.hasEscapes(a.node) && !doc.hasEscapes(b.node)) {
        // code units compare as code points do, but for surrogates
        final sa = doc.textStart(a.node);
        final sb = doc.textStart(b.node);
        final la = doc.textLength(a.node);
        final lb = doc.textLength(b.node);
        final n = la < lb ? la : lb;
        for (var k = 0; k < n; k++) {
          final x = bytes.codeUnitAt(sa + k);
          final y = bytes.codeUnitAt(sb + k);
          if (x != y) {
            if (x < 0xD800 && y < 0xD800) {
              return x - y;
            }
            return _compareRunes(
              bytes.substring(sa, sa + la),
              bytes.substring(sb, sb + lb),
            );
          }
        }
        return la - lb;
      }
    }
    return _compareRunes(_text(a), _text(b));
  }

  static bool _isHigh(int c) => c >= 0xD800 && c <= 0xDBFF;

  static int _compareRunes(String a, String b) {
    final x = a.runes.iterator;
    final y = b.runes.iterator;
    while (true) {
      final hx = x.moveNext();
      final hy = y.moveNext();
      if (!hx || !hy) {
        return hx ? 1 : (hy ? -1 : 0);
      }
      if (x.current != y.current) {
        return x.current - y.current;
      }
    }
  }
}
