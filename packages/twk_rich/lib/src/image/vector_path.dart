import 'dart:math' as math;
import 'dart:typed_data';

/// A 3 × 3 matrix of the plane's affine maps: the six numbers `a b c d e f`
/// of SVG's `matrix(a b c d e f)`, so that a point `(x, y)` goes to
/// `(a x + c y + e, b x + d y + f)`.
final class Matrix3 {
  /// The map given by its six numbers.
  const Matrix3(this.a, this.b, this.c, this.d, this.e, this.f);

  /// The shift by ([dx], [dy]).
  const Matrix3.translation(double dx, double dy) : this(1, 0, 0, 1, dx, dy);

  /// The scale by [sx] across and [sy] down (or [sx] for both).
  const Matrix3.scale(double sx, [double? sy]) : this(sx, 0, 0, sy ?? sx, 0, 0);

  /// The turn by [radians], from the x axis towards the y axis.
  factory Matrix3.rotation(double radians) {
    final s = math.sin(radians);
    final c = math.cos(radians);
    return Matrix3(c, s, -s, c, 0, 0);
  }

  /// The map that leaves every point where it is.
  static const identity = Matrix3(1, 0, 0, 1, 0, 0);

  /// The first number of the six.
  final double a;

  /// The second number of the six.
  final double b;

  /// The third number of the six.
  final double c;

  /// The fourth number of the six.
  final double d;

  /// The fifth number of the six: the shift across.
  final double e;

  /// The sixth number of the six: the shift down.
  final double f;

  /// The map that does [other] first, then this one.
  Matrix3 multiply(Matrix3 other) => Matrix3(
    a * other.a + c * other.b,
    b * other.a + d * other.b,
    a * other.c + c * other.d,
    b * other.c + d * other.d,
    a * other.e + c * other.f + e,
    b * other.e + d * other.f + f,
  );

  /// The determinant of the linear part.
  double get determinant => a * d - b * c;

  /// Whether it has an inverse (finite numbers, a determinant that is not
  /// nearly 0).
  bool get isInvertible {
    final det = determinant;
    return det.isFinite && det.abs() > 1e-12;
  }

  /// The map that undoes this one; null where there is none.
  Matrix3? invert() {
    if (!isInvertible) {
      return null;
    }
    final det = determinant;
    return Matrix3(
      d / det,
      -b / det,
      -c / det,
      a / det,
      (c * f - d * e) / det,
      (b * e - a * f) / det,
    );
  }

  /// The x of [x], [y] mapped.
  double mapX(double x, double y) => a * x + c * y + e;

  /// The y of [x], [y] mapped.
  double mapY(double x, double y) => b * x + d * y + f;

  /// How much it scales lengths, at most (the larger singular value).
  double get maxScale {
    final p = a * a + b * b + c * c + d * d;
    final q = determinant;
    final disc = math.sqrt(math.max(0, p * p - 4 * q * q));
    return math.sqrt((p + disc) / 2);
  }

  /// The six numbers in a list.
  List<double> toList() => [a, b, c, d, e, f];

  @override
  bool operator ==(Object other) =>
      other is Matrix3 &&
      other.a == a &&
      other.b == b &&
      other.c == c &&
      other.d == d &&
      other.e == e &&
      other.f == f;

  @override
  int get hashCode => Object.hash(a, b, c, d, e, f);

  @override
  String toString() => 'Matrix3($a, $b, $c, $d, $e, $f)';
}

/// How a path's segments are drawn: [move] starts a subpath at a point,
/// [line] a line to one, [quad] and [cubic] curves to one, [close] a line
/// back to the start of the subpath.
abstract final class PathVerb {
  /// One point.
  static const move = 0;

  /// One point.
  static const line = 1;

  /// Two points: control, end.
  static const quad = 2;

  /// Three points: two controls, end.
  static const cubic = 3;

  /// No point.
  static const close = 4;

  /// How many numbers (x and y of each point) a verb takes.
  static const arity = [2, 2, 4, 6, 0];
}

/// A path: subpaths of lines and Bézier curves, built one segment at a time.
///
/// An arc is made into cubic curves as it is added, so a path knows five
/// verbs only ([PathVerb]). [segmentLimit] bounds a path's segments, so
/// that a path made from untrusted data cannot grow without end.
final class VectorPath {
  /// An empty path.
  VectorPath();

  /// The path of [verbs] over [coords] (the `PathVerb`s and their numbers,
  /// as [verbs] and [coords] give them), not checked to be well formed.
  VectorPath.fromData(Iterable<int> verbs, Iterable<double> coords) {
    _verbs.addAll(verbs);
    _coords.addAll(coords);
    final last = _verbs.isEmpty ? -1 : _verbs.last;
    _open = last != -1 && last != PathVerb.close;
  }

  /// The most segments a path takes: one more is a [StateError].
  static const int segmentLimit = 1 << 20;

  final List<int> _verbs = [];
  final List<double> _coords = [];
  var _startX = 0.0;
  var _startY = 0.0;
  var _x = 0.0;
  var _y = 0.0;
  var _open = false;

  /// The verbs, in the order they were added; do not change the list.
  List<int> get verbs => _verbs;

  /// The numbers the verbs take, x then y of each of their points, in
  /// order; do not change the list.
  List<double> get coords => _coords;

  /// Whether nothing was added.
  bool get isEmpty => _verbs.isEmpty;

  /// How many segments (verbs) it has.
  int get length => _verbs.length;

  void _add(int verb) {
    if (_verbs.length >= segmentLimit) {
      throw StateError('A path has at most $segmentLimit segments');
    }
    _verbs.add(verb);
  }

  void _need() {
    if (!_open) {
      moveTo(_x, _y);
    }
  }

  /// Starts a subpath at ([x], [y]).
  void moveTo(double x, double y) {
    _add(PathVerb.move);
    _coords
      ..add(x)
      ..add(y);
    _startX = _x = x;
    _startY = _y = y;
    _open = true;
  }

  /// A line to ([x], [y]).
  void lineTo(double x, double y) {
    _need();
    _add(PathVerb.line);
    _coords
      ..add(x)
      ..add(y);
    _x = x;
    _y = y;
  }

  /// A quadratic curve to ([x], [y]) with the control point ([cx], [cy]).
  void quadTo(double cx, double cy, double x, double y) {
    _need();
    _add(PathVerb.quad);
    _coords
      ..add(cx)
      ..add(cy)
      ..add(x)
      ..add(y);
    _x = x;
    _y = y;
  }

  /// A cubic curve to ([x], [y]) with the control points ([c1x], [c1y]) and
  /// ([c2x], [c2y]).
  void cubicTo(
    double c1x,
    double c1y,
    double c2x,
    double c2y,
    double x,
    double y,
  ) {
    _need();
    _add(PathVerb.cubic);
    _coords
      ..add(c1x)
      ..add(c1y)
      ..add(c2x)
      ..add(c2y)
      ..add(x)
      ..add(y);
    _x = x;
    _y = y;
  }

  /// Ends the subpath with a line back to its start; what is added next
  /// starts a subpath at that start.
  void close() {
    if (!_open) {
      return;
    }
    _add(PathVerb.close);
    _x = _startX;
    _y = _startY;
    _open = false;
  }

  /// An elliptical arc to ([x], [y]) as SVG's `A` makes it: radii [rx] and
  /// [ry], the ellipse turned by [rotation] degrees, [largeArc] and [sweep]
  /// choosing among the four arcs that fit.
  void arcTo(
    double rx,
    double ry,
    double rotation,
    bool largeArc,
    bool sweep,
    double x,
    double y,
  ) {
    _need();
    final x0 = _x;
    final y0 = _y;
    if (x0 == x && y0 == y) {
      return;
    }
    var rxa = rx.abs();
    var rya = ry.abs();
    if (rxa < 1e-12 || rya < 1e-12) {
      lineTo(x, y);
      return;
    }
    final phi = rotation * math.pi / 180;
    final cosPhi = math.cos(phi);
    final sinPhi = math.sin(phi);
    final dx = (x0 - x) / 2;
    final dy = (y0 - y) / 2;
    final x1 = cosPhi * dx + sinPhi * dy;
    final y1 = -sinPhi * dx + cosPhi * dy;
    final lambda = x1 * x1 / (rxa * rxa) + y1 * y1 / (rya * rya);
    if (lambda > 1) {
      final s = math.sqrt(lambda);
      rxa *= s;
      rya *= s;
    }
    final num =
        rxa * rxa * rya * rya - rxa * rxa * y1 * y1 - rya * rya * x1 * x1;
    final den = rxa * rxa * y1 * y1 + rya * rya * x1 * x1;
    var coef = den == 0 ? 0.0 : math.sqrt(math.max(0, num / den));
    if (largeArc == sweep) {
      coef = -coef;
    }
    final cxp = coef * rxa * y1 / rya;
    final cyp = -coef * rya * x1 / rxa;
    final cx = cosPhi * cxp - sinPhi * cyp + (x0 + x) / 2;
    final cy = sinPhi * cxp + cosPhi * cyp + (y0 + y) / 2;
    final start = math.atan2((y1 - cyp) / rya, (x1 - cxp) / rxa);
    final end = math.atan2((-y1 - cyp) / rya, (-x1 - cxp) / rxa);
    var delta = end - start;
    if (sweep && delta < 0) {
      delta += 2 * math.pi;
    } else if (!sweep && delta > 0) {
      delta -= 2 * math.pi;
    }
    if (!delta.isFinite || !cx.isFinite || !cy.isFinite) {
      // radii so large that the arithmetic overflows: the arc is a line
      lineTo(x, y);
      return;
    }
    final pieces = math.max(1, (delta.abs() / (math.pi / 2) - 1e-9).ceil());
    final step = delta / pieces;
    final t = 4 / 3 * math.tan(step / 4);
    var a = start;
    for (var i = 0; i < pieces; i++) {
      final b = a + step;
      final ca = math.cos(a);
      final sa = math.sin(a);
      final cb = math.cos(b);
      final sb = math.sin(b);
      // points of the unit circle, then the ellipse's
      double px(double ux, double uy) =>
          cx + cosPhi * rxa * ux - sinPhi * rya * uy;
      double py(double ux, double uy) =>
          cy + sinPhi * rxa * ux + cosPhi * rya * uy;
      final last = i == pieces - 1;
      cubicTo(
        px(ca - t * sa, sa + t * ca),
        py(ca - t * sa, sa + t * ca),
        px(cb + t * sb, sb - t * cb),
        py(cb + t * sb, sb - t * cb),
        last ? x : px(cb, sb),
        last ? y : py(cb, sb),
      );
      a = b;
    }
  }

  /// A closed rectangle.
  void addRect(double x, double y, double width, double height) {
    moveTo(x, y);
    lineTo(x + width, y);
    lineTo(x + width, y + height);
    lineTo(x, y + height);
    close();
  }

  /// A closed rectangle with corners of radii [rx] and [ry].
  void addRoundRect(
    double x,
    double y,
    double width,
    double height,
    double rx,
    double ry,
  ) {
    final r = math.min(rx.abs(), width / 2);
    final s = math.min(ry.abs(), height / 2);
    if (r <= 0 || s <= 0) {
      addRect(x, y, width, height);
      return;
    }
    moveTo(x + r, y);
    lineTo(x + width - r, y);
    arcTo(r, s, 0, false, true, x + width, y + s);
    lineTo(x + width, y + height - s);
    arcTo(r, s, 0, false, true, x + width - r, y + height);
    lineTo(x + r, y + height);
    arcTo(r, s, 0, false, true, x, y + height - s);
    lineTo(x, y + s);
    arcTo(r, s, 0, false, true, x + r, y);
    close();
  }

  /// A closed ellipse centred on ([cx], [cy]).
  void addEllipse(double cx, double cy, double rx, double ry) {
    moveTo(cx + rx, cy);
    arcTo(rx, ry, 0, false, true, cx, cy + ry);
    arcTo(rx, ry, 0, false, true, cx - rx, cy);
    arcTo(rx, ry, 0, false, true, cx, cy - ry);
    arcTo(rx, ry, 0, false, true, cx + rx, cy);
    close();
  }

  /// A polygon through [points] (x, y, x, y, ...), closed where [closed].
  void addPolygon(List<double> points, {bool closed = true}) {
    for (var i = 0; i + 1 < points.length; i += 2) {
      if (i == 0) {
        moveTo(points[0], points[1]);
      } else {
        lineTo(points[i], points[i + 1]);
      }
    }
    if (closed) {
      close();
    }
  }

  /// The box that holds every point of the path, its control points
  /// included, as left, top, right, bottom; null for an empty path.
  (double, double, double, double)? get bounds {
    if (_coords.isEmpty) {
      return null;
    }
    var minX = _coords[0];
    var maxX = minX;
    var minY = _coords[1];
    var maxY = minY;
    for (var i = 2; i + 1 < _coords.length; i += 2) {
      final x = _coords[i];
      final y = _coords[i + 1];
      minX = math.min(minX, x);
      maxX = math.max(maxX, x);
      minY = math.min(minY, y);
      maxY = math.max(maxY, y);
    }
    return (minX, minY, maxX, maxY);
  }

  /// The path in two typed lists, which an isolate's port takes.
  (Uint8List, Float64List) toTyped() => (
    Uint8List.fromList(_verbs),
    Float64List.fromList(_coords),
  );
}
