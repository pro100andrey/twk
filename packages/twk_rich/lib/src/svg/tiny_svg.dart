import 'dart:math' as math;

import '../image/vector_paint.dart';
import '../image/vector_path.dart';
import '../image/vector_picture.dart';
import '../image/vector_raster.dart' show flatten;

/// What a document that [parseSvg] cannot read fails with: the text is
/// not XML, or not SVG, its path data is not path data, or it is larger
/// or deeper than the limits allow. [offset] is where in the text.
final class SvgException implements FormatException {
  /// An error of [message], at [offset] of the [source] where known.
  const SvgException(this.message, [this.source, this.offset]);

  @override
  final String message;

  @override
  final Object? source;

  @override
  final int? offset;

  @override
  String toString() =>
      'SvgException: $message${offset == null ? '' : ' (at $offset)'}';
}

/// What a document may take to be read: past any of them it is refused
/// with an [SvgException], so that a hostile one costs a bounded time and
/// memory.
final class SvgLimits {
  /// The limits; the default ones are for pictures a person drew.
  const SvgLimits({
    this.textLength = 4 << 20,
    this.elements = 100000,
    this.depth = 64,
    this.pathLength = 1 << 20,
    this.pathSegments = 250000,
    this.drawn = 200000,
    this.segments = 1000000,
    this.attributes = 256,
  });

  /// The most characters of the document.
  final int textLength;

  /// The most elements.
  final int elements;

  /// The most elements inside one another.
  final int depth;

  /// The most characters of one path's data (`d`).
  final int pathLength;

  /// The most segments of one path.
  final int pathSegments;

  /// The most elements drawn, `use` copies counted.
  final int drawn;

  /// The most path segments drawn in all, `use` copies counted: what
  /// [pathSegments] and [drawn] bound apart, one large path used many
  /// times multiplies.
  final int segments;

  /// The most attributes of one element.
  final int attributes;
}

/// Reads [source], a document of the SVG that this reader knows (the
/// package's `svg.dart` says which), as a picture.
///
/// ```dart
/// final picture = parseSvg(
///   '<svg viewBox="0 0 10 10"><circle cx="5" cy="5" r="4" fill="red"/></svg>',
/// );
/// ```
///
/// Throws an [SvgException] for a document that is not well formed or goes
/// past [limits]; what the reader does not know (filters, masks, clips,
/// text, CSS, dashes) is left out of the picture, not an error.
VectorPicture parseSvg(String source, {SvgLimits limits = const SvgLimits()}) {
  if (source.length > limits.textLength) {
    throw SvgException(
      'The document is longer than ${limits.textLength} characters',
    );
  }
  final root = _Xml(source, limits).parse();
  return _Reader(root, limits).picture();
}

// XML

final class _Node {
  _Node(this.name, this.attrs);

  final String name;
  final Map<String, String> attrs;
  final List<_Node> children = [];
}

bool _space(int c) => c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D;

bool _letter(int c) => c >= 0x61 && c <= 0x7A || c >= 0x41 && c <= 0x5A;

bool _nameChar(int c) =>
    c >= 0x61 && c <= 0x7A ||
    c >= 0x41 && c <= 0x5A ||
    c >= 0x30 && c <= 0x39 ||
    c == 0x2D ||
    c == 0x5F ||
    c == 0x3A ||
    c == 0x2E ||
    c > 0x7F;

// the markup of XML a picture is made of: elements and their attributes,
// and the comments, instructions and doctype that are skipped
final class _Xml {
  _Xml(this.s, this.limits);

  final String s;
  final SvgLimits limits;
  var i = 0;
  var count = 0;

  Never fail(String message) => throw SvgException(message, s, i);

  _Node parse() {
    final stack = <_Node>[];
    _Node? root;
    final n = s.length;
    while (i < n) {
      final lt = s.indexOf('<', i);
      if (lt < 0) {
        break;
      }
      i = lt;
      if (s.startsWith('<!--', i)) {
        final end = s.indexOf('-->', i + 4);
        if (end < 0) {
          fail('A comment is not closed');
        }
        i = end + 3;
      } else if (s.startsWith('<![CDATA[', i)) {
        final end = s.indexOf(']]>', i + 9);
        if (end < 0) {
          fail('A CDATA section is not closed');
        }
        i = end + 3;
      } else if (s.startsWith('<?', i)) {
        final end = s.indexOf('?>', i + 2);
        if (end < 0) {
          fail('A processing instruction is not closed');
        }
        i = end + 2;
      } else if (s.startsWith('<!', i)) {
        _doctype();
      } else if (s.startsWith('</', i)) {
        i += 2;
        final name = _name();
        while (i < n && _space(s.codeUnitAt(i))) {
          i++;
        }
        if (i >= n || s[i] != '>') {
          fail('An end tag is not closed');
        }
        i++;
        if (stack.isEmpty || stack.last.name != name) {
          fail('The end tag </$name> closes nothing open');
        }
        stack.removeLast();
        if (stack.isEmpty) {
          break;
        }
      } else {
        final isRoot = stack.isEmpty;
        i++;
        final (node, closed) = _tag(stack);
        if (isRoot) {
          root = node;
          if (closed) {
            break;
          }
        }
      }
    }
    if (stack.isNotEmpty) {
      fail('The element <${stack.last.name}> is not closed');
    }
    if (root == null) {
      fail('No element');
    }
    return root;
  }

  void _doctype() {
    // <!DOCTYPE ... [ ... ]> : skipped; entities are not expanded
    var depth = 0;
    final n = s.length;
    while (i < n) {
      final c = s.codeUnitAt(i);
      if (c == 0x5B) {
        depth++;
      } else if (c == 0x5D) {
        depth--;
      } else if (c == 0x3E && depth <= 0) {
        i++;
        return;
      }
      i++;
    }
    fail('A declaration is not closed');
  }

  String _name() {
    final start = i;
    while (i < s.length && _nameChar(s.codeUnitAt(i))) {
      i++;
    }
    if (i == start) {
      fail('A name was expected');
    }
    return _local(s.substring(start, i));
  }

  // the name without the namespace prefix of SVG's own (and XLink's)
  static String _local(String name) {
    final colon = name.indexOf(':');
    return colon < 0 ? name : name.substring(colon + 1);
  }

  // an element's start tag, i after the '<'; the element is given to the
  // stack unless it closes itself
  (_Node, bool) _tag(List<_Node> stack) {
    if (++count > limits.elements) {
      fail('More than ${limits.elements} elements');
    }
    final name = _local(_rawName());
    final attrs = <String, String>{};
    final n = s.length;
    var selfClosed = false;
    while (true) {
      while (i < n && _space(s.codeUnitAt(i))) {
        i++;
      }
      if (i >= n) {
        fail('A tag is not closed');
      }
      final c = s[i];
      if (c == '>') {
        i++;
        break;
      }
      if (c == '/') {
        if (i + 1 < n && s[i + 1] == '>') {
          i += 2;
          selfClosed = true;
          break;
        }
        fail('A / in a tag');
      }
      if (attrs.length >= limits.attributes) {
        fail('More than ${limits.attributes} attributes');
      }
      final start = i;
      while (i < n && _nameChar(s.codeUnitAt(i))) {
        i++;
      }
      if (i == start) {
        fail('An attribute name was expected');
      }
      final attr = s.substring(start, i);
      while (i < n && _space(s.codeUnitAt(i))) {
        i++;
      }
      if (i >= n || s[i] != '=') {
        fail('An attribute has no value');
      }
      i++;
      while (i < n && _space(s.codeUnitAt(i))) {
        i++;
      }
      if (i >= n || (s[i] != '"' && s[i] != "'")) {
        fail('An attribute value is not quoted');
      }
      final quote = s[i++];
      final end = s.indexOf(quote, i);
      if (end < 0) {
        fail('An attribute value is not closed');
      }
      final value = _decode(s.substring(i, end));
      i = end + 1;
      final colon = attr.indexOf(':');
      if (colon < 0) {
        attrs[attr] = value;
      } else if (attr.startsWith('xlink:')) {
        attrs[attr.substring(6)] = value;
      }
    }
    final node = _Node(name, attrs);
    if (stack.isNotEmpty) {
      stack.last.children.add(node);
    }
    if (selfClosed) {
      return (node, true);
    }
    if (stack.length >= limits.depth) {
      fail('Elements more than ${limits.depth} deep');
    }
    stack.add(node);
    return (node, false);
  }

  String _rawName() {
    final start = i;
    while (i < s.length && _nameChar(s.codeUnitAt(i))) {
      i++;
    }
    if (i == start) {
      fail('A tag name was expected');
    }
    return s.substring(start, i);
  }

  static final _entity = RegExp(r'&(#x[0-9a-fA-F]{1,6}|#[0-9]{1,7}|\w+);');

  static String _decode(String v) {
    if (!v.contains('&')) {
      return v;
    }
    return v.replaceAllMapped(_entity, (m) {
      final e = m[1]!;
      switch (e) {
        case 'amp':
          return '&';
        case 'lt':
          return '<';
        case 'gt':
          return '>';
        case 'quot':
          return '"';
        case 'apos':
          return "'";
      }
      if (e.startsWith('#')) {
        final code = e.startsWith('#x')
            ? int.tryParse(e.substring(2), radix: 16)
            : int.tryParse(e.substring(1));
        if (code != null && code > 0 && code <= 0x10FFFF) {
          return String.fromCharCode(code);
        }
      }
      return m[0]!;
    });
  }
}

// numbers, path data, transforms, colours

// reads numbers and flags from a string, which none of the callers' formats
// separates the same way
final class _Scan {
  _Scan(this.s);

  final String s;
  var i = 0;

  bool get done {
    skip();
    return i >= s.length;
  }

  void skip({bool commas = true}) {
    while (i < s.length) {
      final c = s.codeUnitAt(i);
      if (_space(c) || (commas && c == 0x2C)) {
        i++;
      } else {
        break;
      }
    }
  }

  Never fail(String message) => throw SvgException(message, s, i);

  // a number: sign, digits, a point, digits, an exponent
  double number() {
    skip();
    final start = i;
    final n = s.length;
    if (i < n && (s[i] == '+' || s[i] == '-')) {
      i++;
    }
    var digits = 0;
    while (i < n && _digit(s.codeUnitAt(i))) {
      i++;
      digits++;
    }
    if (i < n && s[i] == '.') {
      i++;
      while (i < n && _digit(s.codeUnitAt(i))) {
        i++;
        digits++;
      }
    }
    if (digits == 0) {
      i = start;
      fail('A number was expected');
    }
    if (i < n && (s[i] == 'e' || s[i] == 'E')) {
      var j = i + 1;
      if (j < n && (s[j] == '+' || s[j] == '-')) {
        j++;
      }
      if (j < n && _digit(s.codeUnitAt(j))) {
        while (j < n && _digit(s.codeUnitAt(j))) {
          j++;
        }
        i = j;
      }
    }
    final v = double.parse(s.substring(start, i));
    if (!v.isFinite) {
      i = start;
      fail('A number out of range');
    }
    return v;
  }

  bool flag() {
    skip();
    if (i < s.length && (s[i] == '0' || s[i] == '1')) {
      return s[i++] == '1';
    }
    fail('A flag (0 or 1) was expected');
  }

  static bool _digit(int c) => c >= 0x30 && c <= 0x39;
}

VectorPath _pathData(String d, SvgLimits limits) {
  if (d.length > limits.pathLength) {
    throw SvgException('Path data longer than ${limits.pathLength} characters');
  }
  final path = VectorPath();
  final sc = _Scan(d);
  var x = 0.0;
  var y = 0.0;
  var startX = 0.0;
  var startY = 0.0;
  // the last control point, for the smooth curves
  var cx = 0.0;
  var cy = 0.0;
  var last = '';
  var cmd = '';
  var first = true;
  while (!sc.done) {
    final c = d[sc.i];
    if (_letter(c.codeUnitAt(0))) {
      if (!'MmLlHhVvCcSsQqTtAaZz'.contains(c)) {
        sc.fail('The path command $c is not one');
      }
      cmd = c;
      sc.i++;
      if (first && c != 'M' && c != 'm') {
        sc.fail('Path data starts with something but a moveto');
      }
      first = false;
      if (c == 'Z' || c == 'z') {
        path.close();
        x = startX;
        y = startY;
        last = 'z';
        continue;
      }
    } else if (cmd.isEmpty || cmd == 'Z' || cmd == 'z') {
      sc.fail('A number where a path command was expected');
    }
    if (path.length > limits.pathSegments) {
      sc.fail('A path of more than ${limits.pathSegments} segments');
    }
    final rel = cmd == cmd.toLowerCase();
    switch (cmd.toUpperCase()) {
      case 'M':
        final nx = sc.number() + (rel ? x : 0);
        final ny = sc.number() + (rel ? y : 0);
        path.moveTo(nx, ny);
        x = startX = nx;
        y = startY = ny;
        // what follows a moveto without a command is a lineto
        cmd = rel ? 'l' : 'L';
        last = 'M';
      case 'L':
        x = sc.number() + (rel ? x : 0);
        y = sc.number() + (rel ? y : 0);
        path.lineTo(x, y);
        last = 'L';
      case 'H':
        x = sc.number() + (rel ? x : 0);
        path.lineTo(x, y);
        last = 'L';
      case 'V':
        y = sc.number() + (rel ? y : 0);
        path.lineTo(x, y);
        last = 'L';
      case 'C':
        final x1 = sc.number() + (rel ? x : 0);
        final y1 = sc.number() + (rel ? y : 0);
        final x2 = sc.number() + (rel ? x : 0);
        final y2 = sc.number() + (rel ? y : 0);
        final nx = sc.number() + (rel ? x : 0);
        final ny = sc.number() + (rel ? y : 0);
        path.cubicTo(x1, y1, x2, y2, nx, ny);
        cx = x2;
        cy = y2;
        x = nx;
        y = ny;
        last = 'C';
      case 'S':
        final x2 = sc.number() + (rel ? x : 0);
        final y2 = sc.number() + (rel ? y : 0);
        final nx = sc.number() + (rel ? x : 0);
        final ny = sc.number() + (rel ? y : 0);
        final smooth = last == 'C';
        path.cubicTo(
          smooth ? 2 * x - cx : x,
          smooth ? 2 * y - cy : y,
          x2,
          y2,
          nx,
          ny,
        );
        cx = x2;
        cy = y2;
        x = nx;
        y = ny;
        last = 'C';
      case 'Q':
        final x1 = sc.number() + (rel ? x : 0);
        final y1 = sc.number() + (rel ? y : 0);
        final nx = sc.number() + (rel ? x : 0);
        final ny = sc.number() + (rel ? y : 0);
        path.quadTo(x1, y1, nx, ny);
        cx = x1;
        cy = y1;
        x = nx;
        y = ny;
        last = 'Q';
      case 'T':
        final nx = sc.number() + (rel ? x : 0);
        final ny = sc.number() + (rel ? y : 0);
        final smooth = last == 'Q';
        final x1 = smooth ? 2 * x - cx : x;
        final y1 = smooth ? 2 * y - cy : y;
        path.quadTo(x1, y1, nx, ny);
        cx = x1;
        cy = y1;
        x = nx;
        y = ny;
        last = 'Q';
      case 'A':
        final rx = sc.number();
        final ry = sc.number();
        final rot = sc.number();
        final large = sc.flag();
        final sweep = sc.flag();
        final nx = sc.number() + (rel ? x : 0);
        final ny = sc.number() + (rel ? y : 0);
        path.arcTo(rx, ry, rot, large, sweep, nx, ny);
        x = nx;
        y = ny;
        last = 'A';
    }
  }
  return path;
}

Matrix3 _transformList(String t) {
  var m = Matrix3.identity;
  final sc = _Scan(t);
  var count = 0;
  while (!sc.done) {
    final start = sc.i;
    while (sc.i < t.length && _letter(t.codeUnitAt(sc.i))) {
      sc.i++;
    }
    final name = t.substring(start, sc.i);
    sc.skip(commas: false);
    if (name.isEmpty || sc.i >= t.length || t[sc.i] != '(') {
      sc.fail('A transform was expected');
    }
    sc.i++;
    final args = <double>[];
    while (true) {
      sc.skip();
      if (sc.i >= t.length) {
        sc.fail('A transform is not closed');
      }
      if (t[sc.i] == ')') {
        sc.i++;
        break;
      }
      args.add(sc.number());
      if (args.length > 6) {
        sc.fail('A transform with too many numbers');
      }
    }
    final Matrix3 step;
    switch ((name, args.length)) {
      case ('matrix', 6):
        step = Matrix3(
          args[0],
          args[1],
          args[2],
          args[3],
          args[4],
          args[5],
        );
      case ('translate', 1):
        step = Matrix3.translation(args[0], 0);
      case ('translate', 2):
        step = Matrix3.translation(args[0], args[1]);
      case ('scale', 1):
        step = Matrix3.scale(args[0]);
      case ('scale', 2):
        step = Matrix3.scale(args[0], args[1]);
      case ('rotate', 1):
        step = Matrix3.rotation(args[0] * math.pi / 180);
      case ('rotate', 3):
        step = Matrix3.translation(args[1], args[2])
            .multiply(Matrix3.rotation(args[0] * math.pi / 180))
            .multiply(Matrix3.translation(-args[1], -args[2]));
      case ('skewX', 1):
        step = Matrix3(1, 0, math.tan(args[0] * math.pi / 180), 1, 0, 0);
      case ('skewY', 1):
        step = Matrix3(1, math.tan(args[0] * math.pi / 180), 0, 1, 0, 0);
      default:
        sc.fail('The transform $name(${args.length} numbers) is not one');
    }
    m = m.multiply(step);
    if (++count > 64) {
      sc.fail('More than 64 transforms in a list');
    }
  }
  return m;
}

const _named = <String, int>{
  'black': 0x000000,
  'silver': 0xC0C0C0,
  'gray': 0x808080,
  'grey': 0x808080,
  'white': 0xFFFFFF,
  'maroon': 0x800000,
  'red': 0xFF0000,
  'purple': 0x800080,
  'fuchsia': 0xFF00FF,
  'magenta': 0xFF00FF,
  'green': 0x008000,
  'lime': 0x00FF00,
  'olive': 0x808000,
  'yellow': 0xFFFF00,
  'navy': 0x000080,
  'blue': 0x0000FF,
  'teal': 0x008080,
  'aqua': 0x00FFFF,
  'cyan': 0x00FFFF,
  'orange': 0xFFA500,
  'pink': 0xFFC0CB,
  'brown': 0xA52A2A,
  'gold': 0xFFD700,
  'indigo': 0x4B0082,
  'violet': 0xEE82EE,
  'coral': 0xFF7F50,
  'salmon': 0xFA8072,
  'khaki': 0xF0E68C,
  'crimson': 0xDC143C,
  'turquoise': 0x40E0D0,
  'tan': 0xD2B48C,
  'beige': 0xF5F5DC,
  'ivory': 0xFFFFF0,
  'lavender': 0xE6E6FA,
  'orchid': 0xDA70D6,
  'plum': 0xDDA0DD,
  'sienna': 0xA0522D,
  'chocolate': 0xD2691E,
  'tomato': 0xFF6347,
  'orangered': 0xFF4500,
  'darkgray': 0xA9A9A9,
  'darkgrey': 0xA9A9A9,
  'lightgray': 0xD3D3D3,
  'lightgrey': 0xD3D3D3,
  'dimgray': 0x696969,
  'darkred': 0x8B0000,
  'darkgreen': 0x006400,
  'darkblue': 0x00008B,
  'lightblue': 0xADD8E6,
  'lightgreen': 0x90EE90,
  'skyblue': 0x87CEEB,
  'steelblue': 0x4682B4,
  'royalblue': 0x4169E1,
  'forestgreen': 0x228B22,
  'limegreen': 0x32CD32,
  'seagreen': 0x2E8B57,
  'slategray': 0x708090,
  'slategrey': 0x708090,
};

// A colour as 0xAARRGGBB; null where the text is none of the forms.
int? _color(String text) {
  final t = text.trim().toLowerCase();
  if (t == 'transparent') {
    return 0;
  }
  if (t.startsWith('#')) {
    final hex = t.substring(1);
    final v = int.tryParse(hex, radix: 16);
    if (v == null) {
      return null;
    }
    switch (hex.length) {
      case 3:
        final r = v >> 8 & 0xF;
        final g = v >> 4 & 0xF;
        final b = v & 0xF;
        return 0xFF000000 | r * 17 << 16 | g * 17 << 8 | b * 17;
      case 4:
        final r = v >> 12 & 0xF;
        final g = v >> 8 & 0xF;
        final b = v >> 4 & 0xF;
        final a = v & 0xF;
        return a * 17 << 24 | r * 17 << 16 | g * 17 << 8 | b * 17;
      case 6:
        return 0xFF000000 | v;
      case 8:
        return (v & 0xFF) << 24 | v >> 8;
    }
    return null;
  }
  if (t.startsWith('rgb')) {
    final open = t.indexOf('(');
    final close = t.lastIndexOf(')');
    if (open < 0 || close < open) {
      return null;
    }
    final parts = t
        .substring(open + 1, close)
        .split(RegExp(r'[\s,/]+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.length < 3 || parts.length > 4) {
      return null;
    }
    int? channel(String p) {
      if (p.endsWith('%')) {
        final v = double.tryParse(p.substring(0, p.length - 1));
        return v == null ? null : (v.clamp(0, 100) * 2.55).round();
      }
      final v = double.tryParse(p);
      return v?.clamp(0, 255).round();
    }

    final r = channel(parts[0]);
    final g = channel(parts[1]);
    final b = channel(parts[2]);
    if (r == null || g == null || b == null) {
      return null;
    }
    var a = 255;
    if (parts.length == 4) {
      final p = parts[3];
      final v = p.endsWith('%')
          ? (double.tryParse(p.substring(0, p.length - 1)) ?? double.nan) / 100
          : double.tryParse(p);
      if (v == null || v.isNaN) {
        return null;
      }
      a = (v.clamp(0, 1) * 255).round();
    }
    return a << 24 | r << 16 | g << 8 | b;
  }
  final named = _named[t];
  return named == null ? null : 0xFF000000 | named;
}

// the picture

// the properties that a child takes from its parent
final class _Style {
  const _Style({
    this.fill = '#000000',
    this.stroke = 'none',
    this.fillOpacity = 1,
    this.strokeOpacity = 1,
    this.strokeWidth = 1,
    this.cap = StrokeCap.butt,
    this.join = StrokeJoin.miter,
    this.miter = 4,
    this.rule = FillRule.nonZero,
    this.color = 0xFF000000,
  });

  final String fill;
  final String stroke;
  final double fillOpacity;
  final double strokeOpacity;
  final double strokeWidth;
  final StrokeCap cap;
  final StrokeJoin join;
  final double miter;
  final FillRule rule;
  final int color;

  _Style apply(Map<String, String> p) {
    if (p.isEmpty) {
      return this;
    }
    double number(String? v, double def) {
      if (v == null) {
        return def;
      }
      final t = v.trim();
      if (t.endsWith('%')) {
        return (double.tryParse(t.substring(0, t.length - 1)) ?? def * 100) /
            100;
      }
      return double.tryParse(t) ?? def;
    }

    return _Style(
      fill: p['fill']?.trim() ?? fill,
      stroke: p['stroke']?.trim() ?? stroke,
      fillOpacity: number(p['fill-opacity'], fillOpacity).clamp(0.0, 1.0),
      strokeOpacity: number(p['stroke-opacity'], strokeOpacity).clamp(0.0, 1.0),
      strokeWidth: p.containsKey('stroke-width')
          ? _length(p['stroke-width'], 100, strokeWidth).clamp(0.0, 1e6)
          : strokeWidth,
      cap: switch (p['stroke-linecap']?.trim()) {
        'round' => StrokeCap.round,
        'square' => StrokeCap.square,
        'butt' => StrokeCap.butt,
        _ => cap,
      },
      join: switch (p['stroke-linejoin']?.trim()) {
        'round' => StrokeJoin.round,
        'bevel' => StrokeJoin.bevel,
        'miter' || 'miter-clip' => StrokeJoin.miter,
        _ => join,
      },
      miter: number(p['stroke-miterlimit'], miter).clamp(1.0, 1e3),
      rule: switch (p['fill-rule']?.trim()) {
        'evenodd' => FillRule.evenOdd,
        'nonzero' => FillRule.nonZero,
        _ => rule,
      },
      color: p.containsKey('color') ? (_color(p['color']!) ?? color) : color,
    );
  }
}

// a length in user units: a number with a unit, or a percentage of [base]
double _length(String? text, double base, double def) {
  if (text == null) {
    return def;
  }
  final t = text.trim();
  final m = RegExp(
    r'^([+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)\s*(px|pt|pc|mm|cm|in|em|ex|%)?$',
  ).firstMatch(t);
  if (m == null) {
    return def;
  }
  final v = double.parse(m[1]!);
  if (!v.isFinite) {
    return def;
  }
  return switch (m[2]) {
    'pt' => v * 96 / 72,
    'pc' => v * 16,
    'mm' => v * 96 / 25.4,
    'cm' => v * 96 / 2.54,
    'in' => v * 96,
    'em' => v * 16,
    'ex' => v * 8,
    '%' => v * base / 100,
    _ => v,
  };
}

const _properties = {
  'fill',
  'stroke',
  'fill-opacity',
  'stroke-opacity',
  'stroke-width',
  'stroke-linecap',
  'stroke-linejoin',
  'stroke-miterlimit',
  'fill-rule',
  'color',
  'display',
  'opacity',
  'stop-color',
  'stop-opacity',
};

// the presentation attributes of [n] and its style declarations
Map<String, String> _props(_Node n) {
  final out = <String, String>{};
  for (final e in n.attrs.entries) {
    if (_properties.contains(e.key)) {
      out[e.key] = e.value;
    }
  }
  final style = n.attrs['style'];
  if (style != null) {
    for (final decl in style.split(';')) {
      final colon = decl.indexOf(':');
      if (colon <= 0) {
        continue;
      }
      final name = decl.substring(0, colon).trim();
      if (_properties.contains(name)) {
        out[name] = decl
            .substring(colon + 1)
            .replaceAll('!important', '')
            .trim();
      }
    }
  }
  return out;
}

final class _Reader {
  _Reader(this.root, this.limits);

  final _Node root;
  final SvgLimits limits;
  final _ids = <String, _Node>{};
  late final PixelCanvas _canvas;
  var _viewWidth = 100.0;
  var _viewHeight = 100.0;
  var _drawn = 0;
  var _segments = 0;
  final _using = <_Node>{};

  Never _fail(String message) => throw SvgException(message);

  VectorPicture picture() {
    if (root.name != 'svg') {
      _fail('The root element is <${root.name}>, not <svg>');
    }
    // the elements by their ids, the first of each id standing
    final todo = [root];
    while (todo.isNotEmpty) {
      final n = todo.removeLast();
      final id = n.attrs['id'];
      if (id != null) {
        _ids.putIfAbsent(id, () => n);
      }
      todo.addAll(n.children);
    }
    final vb = _viewBox(root.attrs['viewBox']);
    final w = _size(root.attrs['width']);
    final h = _size(root.attrs['height']);
    var width = w ?? vb?.$3 ?? 100.0;
    var height = h ?? vb?.$4 ?? 100.0;
    if (vb != null) {
      // one side given, the other follows the aspect of the box
      if (w != null && h == null) {
        height = w * vb.$4 / vb.$3;
      } else if (h != null && w == null) {
        width = h * vb.$3 / vb.$4;
      }
    }
    if (!(width > 0 && height > 0 && width <= 1e6 && height <= 1e6)) {
      _fail('The picture is $width × $height');
    }
    _canvas = PixelCanvas(width, height);
    if (vb != null) {
      _viewWidth = vb.$3;
      _viewHeight = vb.$4;
      _canvas.transform(_fitBox(vb, width, height, root.attrs));
    } else {
      _viewWidth = width;
      _viewHeight = height;
    }
    _draw(root, const _Style(), 1);
    return _canvas.finish();
  }

  static (double, double, double, double)? _viewBox(String? text) {
    if (text == null) {
      return null;
    }
    final sc = _Scan(text);
    final v = <double>[];
    while (!sc.done && v.length < 4) {
      v.add(sc.number());
    }
    if (v.length != 4 || !sc.done) {
      throw SvgException('The viewBox is not 4 numbers', text);
    }
    if (!(v[2] > 0 && v[3] > 0)) {
      throw SvgException('The viewBox is $v wide or high by nothing', text);
    }
    return (v[0], v[1], v[2], v[3]);
  }

  // a width or height; percentages are the box's own, so none
  static double? _size(String? text) {
    if (text == null || text.trim().endsWith('%')) {
      return null;
    }
    final v = _length(text, 100, double.nan);
    return v.isNaN ? null : v;
  }

  static Matrix3 _fitBox(
    (double, double, double, double) vb,
    double width,
    double height,
    Map<String, String> attrs,
  ) {
    final par = (attrs['preserveAspectRatio'] ?? 'xMidYMid meet')
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p != 'defer')
        .toList();
    final align = par.isEmpty ? 'xMidYMid' : par[0];
    final slice = par.length > 1 && par[1] == 'slice';
    final sx = width / vb.$3;
    final sy = height / vb.$4;
    if (align == 'none') {
      return Matrix3.scale(
        sx,
        sy,
      ).multiply(Matrix3.translation(-vb.$1, -vb.$2));
    }
    final s = slice ? math.max(sx, sy) : math.min(sx, sy);
    final extraX = width - vb.$3 * s;
    final extraY = height - vb.$4 * s;
    final dx = align.contains('xMin')
        ? 0.0
        : (align.contains('xMax') ? extraX : extraX / 2);
    final dy = align.contains('YMin')
        ? 0.0
        : (align.contains('YMax') ? extraY : extraY / 2);
    return Matrix3.translation(
      dx,
      dy,
    ).multiply(Matrix3.scale(s)).multiply(Matrix3.translation(-vb.$1, -vb.$2));
  }

  double _x(String? v, [double def = 0]) => _length(v, _viewWidth, def);
  double _y(String? v, [double def = 0]) => _length(v, _viewHeight, def);

  void _draw(_Node n, _Style parent, double group) {
    if (++_drawn > limits.drawn) {
      _fail('More than ${limits.drawn} elements drawn');
    }
    final props = _props(n);
    if (props['display']?.trim() == 'none') {
      return;
    }
    final style = parent.apply(props);
    final opacity = group * _opacityOf(props['opacity']);
    final transform = n.attrs['transform'];
    final moved = transform != null;
    if (moved) {
      _canvas
        ..save()
        ..transform(_transformList(transform));
    }
    switch (n.name) {
      case 'svg' || 'g' || 'a' || 'switch' || 'symbol':
        for (final c in n.children) {
          _draw(c, style, opacity);
        }
      case 'use':
        _use(n, style, opacity);
      case 'path':
        _shape(n, _pathData(n.attrs['d'] ?? '', limits), style, opacity);
      case 'rect':
        _rect(n, style, opacity);
      case 'circle':
        final r = _length(n.attrs['r'], _diagonal, 0);
        if (r > 0) {
          _shape(
            n,
            VectorPath()
              ..addEllipse(_x(n.attrs['cx']), _y(n.attrs['cy']), r, r),
            style,
            opacity,
          );
        }
      case 'ellipse':
        final rx = _x(n.attrs['rx']);
        final ry = _y(n.attrs['ry']);
        if (rx > 0 && ry > 0) {
          _shape(
            n,
            VectorPath()
              ..addEllipse(_x(n.attrs['cx']), _y(n.attrs['cy']), rx, ry),
            style,
            opacity,
          );
        }
      case 'line':
        _shape(
          n,
          VectorPath()
            ..moveTo(_x(n.attrs['x1']), _y(n.attrs['y1']))
            ..lineTo(_x(n.attrs['x2']), _y(n.attrs['y2'])),
          style,
          opacity,
          line: true,
        );
      case 'polyline' || 'polygon':
        final sc = _Scan(n.attrs['points'] ?? '');
        final pts = <double>[];
        while (!sc.done) {
          pts.add(sc.number());
          if (pts.length > limits.pathSegments * 2) {
            _fail('A polyline of more than ${limits.pathSegments} points');
          }
        }
        if (pts.length.isOdd) {
          pts.removeLast();
        }
        if (pts.length >= 4) {
          _shape(
            n,
            VectorPath()..addPolygon(pts, closed: n.name == 'polygon'),
            style,
            opacity,
          );
        }
    }
    if (moved) {
      _canvas.restore();
    }
  }

  double get _diagonal =>
      math.sqrt((_viewWidth * _viewWidth + _viewHeight * _viewHeight) / 2);

  static double _opacityOf(String? v) {
    if (v == null) {
      return 1;
    }
    final t = v.trim();
    final n = t.endsWith('%')
        ? (double.tryParse(t.substring(0, t.length - 1)) ?? 100) / 100
        : double.tryParse(t);
    return (n ?? 1).clamp(0.0, 1.0);
  }

  void _use(_Node n, _Style style, double opacity) {
    final href = n.attrs['href'];
    if (href == null || !href.startsWith('#')) {
      return;
    }
    final target = _ids[href.substring(1)];
    if (target == null || !_using.add(target)) {
      return;
    }
    _canvas
      ..save()
      ..translate(_x(n.attrs['x']), _y(n.attrs['y']));
    _draw(target, style, opacity);
    _canvas.restore();
    _using.remove(target);
  }

  void _rect(_Node n, _Style style, double opacity) {
    final w = _x(n.attrs['width']);
    final h = _y(n.attrs['height']);
    if (!(w > 0 && h > 0)) {
      return;
    }
    final x = _x(n.attrs['x']);
    final y = _y(n.attrs['y']);
    final rxGiven = n.attrs['rx'];
    final ryGiven = n.attrs['ry'];
    var rx = _x(rxGiven, -1);
    var ry = _y(ryGiven, -1);
    if (rx < 0 && ry < 0) {
      rx = 0;
      ry = 0;
    } else if (rx < 0) {
      rx = ry;
    } else if (ry < 0) {
      ry = rx;
    }
    final path = VectorPath();
    if (rx > 0 && ry > 0) {
      path.addRoundRect(x, y, w, h, rx, ry);
    } else {
      path.addRect(x, y, w, h);
    }
    _shape(n, path, style, opacity);
  }

  void _shape(
    _Node n,
    VectorPath path,
    _Style style,
    double opacity, {
    bool line = false,
  }) {
    if (path.isEmpty) {
      return;
    }
    _segments += path.length;
    if (_segments > limits.segments) {
      _fail('More than ${limits.segments} path segments drawn');
    }
    if (!line) {
      final paint = _paintOf(style.fill, style, path);
      if (paint != null) {
        _canvas.fillPath(
          path,
          paint,
          rule: style.rule,
          opacity: opacity * style.fillOpacity,
        );
      }
    }
    if (style.strokeWidth > 0) {
      final paint = _paintOf(style.stroke, style, path);
      if (paint != null) {
        _canvas.strokePath(
          path,
          paint,
          width: style.strokeWidth,
          cap: style.cap,
          join: style.join,
          miterLimit: style.miter,
          opacity: opacity * style.strokeOpacity,
        );
      }
    }
  }

  // The paint [text] says for [path]; null for none (and for what does not
  // resolve).
  VectorPaint? _paintOf(String text, _Style style, VectorPath path) {
    final t = text.trim();
    if (t == 'none' || t.isEmpty) {
      return null;
    }
    if (t == 'currentColor') {
      return VectorPaint.solid(style.color);
    }
    if (t.startsWith('url(')) {
      final close = t.indexOf(')');
      if (close < 0) {
        return null;
      }
      var id = t.substring(4, close).trim();
      if ((id.startsWith("'") && id.endsWith("'")) ||
          (id.startsWith('"') && id.endsWith('"'))) {
        id = id.substring(1, id.length - 1);
      }
      final fallback = t.substring(close + 1).trim();
      final node = id.startsWith('#') ? _ids[id.substring(1)] : null;
      if (node != null &&
          (node.name == 'linearGradient' || node.name == 'radialGradient')) {
        final g = _gradient(node, path);
        if (g != null) {
          return g;
        }
      }
      return fallback.isEmpty ? null : _paintOf(fallback, style, path);
    }
    final c = _color(t);
    return c == null ? null : VectorPaint.solid(c);
  }

  // [name] of a gradient, or of the gradients its href leads to
  String? _inherited(_Node g, String name) {
    var n = g;
    for (var hops = 0; hops < 8; hops++) {
      final v = n.attrs[name];
      if (v != null) {
        return v;
      }
      final href = n.attrs['href'];
      final next = href != null && href.startsWith('#')
          ? _ids[href.substring(1)]
          : null;
      if (next == null ||
          (next.name != 'linearGradient' && next.name != 'radialGradient')) {
        return null;
      }
      n = next;
    }
    return null;
  }

  List<_Node> _stopsOf(_Node g) {
    var n = g;
    for (var hops = 0; hops < 8; hops++) {
      final stops = [
        for (final c in n.children)
          if (c.name == 'stop') c,
      ];
      if (stops.isNotEmpty) {
        return stops;
      }
      final href = n.attrs['href'];
      final next = href != null && href.startsWith('#')
          ? _ids[href.substring(1)]
          : null;
      if (next == null ||
          (next.name != 'linearGradient' && next.name != 'radialGradient')) {
        return const [];
      }
      n = next;
    }
    return const [];
  }

  VectorPaint? _gradient(_Node g, VectorPath path) {
    final stopNodes = _stopsOf(g);
    final stops = <GradientStop>[];
    var previous = 0.0;
    for (final s in stopNodes) {
      final p = _props(s);
      final offsetText = s.attrs['offset']?.trim() ?? '0';
      var offset = offsetText.endsWith('%')
          ? (double.tryParse(offsetText.substring(0, offsetText.length - 1)) ??
                    0) /
                100
          : (double.tryParse(offsetText) ?? 0);
      offset = offset.clamp(0.0, 1.0);
      if (offset < previous) {
        offset = previous;
      }
      previous = offset;
      final color = _color(p['stop-color'] ?? 'black') ?? 0xFF000000;
      final alpha = ((color >> 24 & 0xFF) * _opacityOf(p['stop-opacity']))
          .round();
      stops.add(GradientStop(offset, alpha << 24 | color & 0xFFFFFF));
    }
    if (stops.isEmpty) {
      return null;
    }
    if (stops.length == 1) {
      return VectorPaint.solid(stops.first.argb);
    }
    final userSpace = _inherited(g, 'gradientUnits') == 'userSpaceOnUse';
    var transform = Matrix3.identity;
    if (!userSpace) {
      final pts = flatten(path, Matrix3.identity, 0.25);
      var minX = double.infinity;
      var minY = double.infinity;
      var maxX = double.negativeInfinity;
      var maxY = double.negativeInfinity;
      for (final line in pts) {
        for (var i = 0; i < line.points.length; i += 2) {
          minX = math.min(minX, line.points[i]);
          maxX = math.max(maxX, line.points[i]);
          minY = math.min(minY, line.points[i + 1]);
          maxY = math.max(maxY, line.points[i + 1]);
        }
      }
      if (!(maxX - minX > 1e-9 && maxY - minY > 1e-9)) {
        return null;
      }
      transform = Matrix3(maxX - minX, 0, 0, maxY - minY, minX, minY);
    }
    final gt = _inherited(g, 'gradientTransform');
    if (gt != null) {
      transform = transform.multiply(_transformList(gt));
    }
    final spread = switch (_inherited(g, 'spreadMethod')?.trim()) {
      'reflect' => SpreadMethod.reflect,
      'repeat' => SpreadMethod.repeat,
      _ => SpreadMethod.pad,
    };
    // in the box's units a number is a fraction; in the user's, a length
    double coord(String name, double def, double base) {
      final v = _inherited(g, name);
      if (v == null) {
        return def;
      }
      if (userSpace) {
        return _length(v, base, def);
      }
      final t = v.trim();
      return t.endsWith('%')
          ? (double.tryParse(t.substring(0, t.length - 1)) ?? def * 100) / 100
          : (double.tryParse(t) ?? def);
    }

    final w = userSpace ? _viewWidth : 1.0;
    final h = userSpace ? _viewHeight : 1.0;
    final d = userSpace ? _diagonal : 1.0;
    if (g.name == 'linearGradient') {
      return VectorPaint.linear(
        coord('x1', 0, w),
        coord('y1', 0, h),
        coord('x2', userSpace ? w : 1, w),
        coord('y2', 0, h),
        stops,
        spread: spread,
        transform: transform,
      );
    }
    final cx = coord('cx', userSpace ? w / 2 : 0.5, w);
    final cy = coord('cy', userSpace ? h / 2 : 0.5, h);
    final r = coord('r', userSpace ? d / 2 : 0.5, d);
    if (!(r > 0)) {
      return stops.last.argb == 0 ? null : VectorPaint.solid(stops.last.argb);
    }
    return VectorPaint.radial(
      cx,
      cy,
      r,
      stops,
      fx: coord('fx', cx, w),
      fy: coord('fy', cy, h),
      spread: spread,
      transform: transform,
    );
  }
}
