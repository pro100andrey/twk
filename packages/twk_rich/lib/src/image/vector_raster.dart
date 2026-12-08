import 'dart:math' as math;
import 'dart:typed_data';

import 'bitmap.dart';
import 'vector_paint.dart';
import 'vector_path.dart';

/// The lines of the outlines to fill, in device pixels, each with its
/// direction: the input of [Rasterizer.fill].
final class EdgeBuffer {
  /// Most edges held: those past it are dropped, [truncated] told.
  static const int limit = 4 << 20;

  var _data = Float64List(1024);
  var _count = 0;
  double _minY = double.infinity;
  double _maxY = double.negativeInfinity;

  /// How many edges it holds.
  int get length => _count;

  /// Whether an edge was dropped for the [limit].
  var truncated = false;

  /// Adds the line from ([x0], [y0]) to ([x1], [y1]); a level one is no edge
  /// (it covers no area), nor is one with a number that is not finite.
  void line(double x0, double y0, double x1, double y1) {
    if (y0 == y1 || !(x0 + y0 + x1 + y1).isFinite) {
      return;
    }
    if (_count >= limit) {
      truncated = true;
      return;
    }
    if (_count * 4 + 4 > _data.length) {
      final bigger = Float64List(_data.length * 2)
        ..setRange(0, _data.length, _data);
      _data = bigger;
    }
    final i = _count++ * 4;
    _data[i] = x0;
    _data[i + 1] = y0;
    _data[i + 2] = x1;
    _data[i + 3] = y1;
    final lo = y0 < y1 ? y0 : y1;
    final hi = y0 < y1 ? y1 : y0;
    if (lo < _minY) {
      _minY = lo;
    }
    if (hi > _maxY) {
      _maxY = hi;
    }
  }

  /// A closed polygon of [points] (x, y, x, y, ...), its last point joined
  /// to its first.
  void polygon(List<double> points) {
    final n = points.length ~/ 2;
    if (n < 2) {
      return;
    }
    for (var i = 0; i < n; i++) {
      final j = i + 1 == n ? 0 : i + 1;
      line(points[2 * i], points[2 * i + 1], points[2 * j], points[2 * j + 1]);
    }
  }
}

/// A subpath as straight lines: x, y of each point, and whether it was
/// closed.
typedef Polyline = ({List<double> points, bool closed});

/// The subpaths of [path] mapped by [m], their curves made lines that keep
/// within [tolerance] of them (at most 128 lines to a curve).
List<Polyline> flatten(VectorPath path, Matrix3 m, double tolerance) {
  final out = <Polyline>[];
  var pts = <double>[];
  var sx = 0.0;
  var sy = 0.0;
  var cx = 0.0;
  var cy = 0.0;
  var have = false;
  final verbs = path.verbs;
  final c = path.coords;
  var k = 0;
  void end(bool closed) {
    if (pts.length >= 4) {
      out.add((points: pts, closed: closed));
    }
    pts = <double>[];
    have = false;
  }

  void add(double x, double y) {
    pts
      ..add(x)
      ..add(y);
    cx = x;
    cy = y;
    have = true;
  }

  // a segment after a close starts at the subpath's start again
  void ensure() {
    if (!have) {
      add(sx, sy);
    }
  }

  for (final verb in verbs) {
    switch (verb) {
      case PathVerb.move:
        end(false);
        sx = m.mapX(c[k], c[k + 1]);
        sy = m.mapY(c[k], c[k + 1]);
        k += 2;
        add(sx, sy);
      case PathVerb.line:
        ensure();
        add(m.mapX(c[k], c[k + 1]), m.mapY(c[k], c[k + 1]));
        k += 2;
      case PathVerb.quad:
        ensure();
        final x1 = m.mapX(c[k], c[k + 1]);
        final y1 = m.mapY(c[k], c[k + 1]);
        final x2 = m.mapX(c[k + 2], c[k + 3]);
        final y2 = m.mapY(c[k + 2], c[k + 3]);
        k += 4;
        final dev = math.sqrt(
          math.pow(cx - 2 * x1 + x2, 2) + math.pow(cy - 2 * y1 + y2, 2),
        );
        final n = _steps(dev / (4 * tolerance));
        final x0 = cx;
        final y0 = cy;
        for (var i = 1; i <= n; i++) {
          final t = i / n;
          final u = 1 - t;
          add(
            u * u * x0 + 2 * u * t * x1 + t * t * x2,
            u * u * y0 + 2 * u * t * y1 + t * t * y2,
          );
        }
      case PathVerb.cubic:
        ensure();
        final x1 = m.mapX(c[k], c[k + 1]);
        final y1 = m.mapY(c[k], c[k + 1]);
        final x2 = m.mapX(c[k + 2], c[k + 3]);
        final y2 = m.mapY(c[k + 2], c[k + 3]);
        final x3 = m.mapX(c[k + 4], c[k + 5]);
        final y3 = m.mapY(c[k + 4], c[k + 5]);
        k += 6;
        final d1 = math.sqrt(
          math.pow(cx - 2 * x1 + x2, 2) + math.pow(cy - 2 * y1 + y2, 2),
        );
        final d2 = math.sqrt(
          math.pow(x1 - 2 * x2 + x3, 2) + math.pow(y1 - 2 * y2 + y3, 2),
        );
        final n = _steps(0.75 * math.max(d1, d2) / tolerance);
        final x0 = cx;
        final y0 = cy;
        for (var i = 1; i <= n; i++) {
          final t = i / n;
          final u = 1 - t;
          final a = u * u * u;
          final b = 3 * u * u * t;
          final cc = 3 * u * t * t;
          final d = t * t * t;
          add(
            a * x0 + b * x1 + cc * x2 + d * x3,
            a * y0 + b * y1 + cc * y2 + d * y3,
          );
        }
      case PathVerb.close:
        if (have) {
          end(true);
          cx = sx;
          cy = sy;
        }
    }
  }
  end(false);
  return out;
}

// the lines for a curve whose flatness takes [squared] to be under the
// tolerance: sqrt of it, within 1 to 128
int _steps(double squared) {
  if (!squared.isFinite) {
    return 1;
  }
  final n = math.sqrt(squared).ceil();
  return n < 1 ? 1 : (n > 128 ? 128 : n);
}

/// Makes the outline of a stroke from [lines] (in the shape's own
/// coordinates), drawn through [m] into [out]: each line's segments as
/// rectangles, the corners and ends as pieces of their own, all wound the
/// same way, so that filled with [FillRule.nonZero] they are one stroke.
void strokeLines(
  List<Polyline> lines,
  double width,
  StrokeCap cap,
  StrokeJoin join,
  double miterLimit,
  Matrix3 m,
  EdgeBuffer out,
) {
  final hw = width / 2;
  if (!(hw > 0) || !hw.isFinite) {
    return;
  }
  final scale = m.maxScale;
  final arc = scale * hw <= 0.25
      ? math.pi / 2
      : 2 * math.acos(math.max(0, 1 - 0.01 / (scale * hw)));
  void emit(List<double> p) {
    // wound the same way on the device whatever the map does
    final q = List<double>.filled(p.length, 0);
    var area = 0.0;
    for (var i = 0; i < p.length; i += 2) {
      q[i] = m.mapX(p[i], p[i + 1]);
      q[i + 1] = m.mapY(p[i], p[i + 1]);
    }
    final n = q.length ~/ 2;
    for (var i = 0; i < n; i++) {
      final j = i + 1 == n ? 0 : i + 1;
      area += q[2 * i] * q[2 * j + 1] - q[2 * j] * q[2 * i + 1];
    }
    if (area < 0) {
      final r = <double>[];
      for (var i = n - 1; i >= 0; i--) {
        r
          ..add(q[2 * i])
          ..add(q[2 * i + 1]);
      }
      out.polygon(r);
    } else {
      out.polygon(q);
    }
  }

  // [from] to [to] radians round (px, py), as points
  void arcPoints(
    List<double> into,
    double px,
    double py,
    double from,
    double to,
  ) {
    final steps = math.max(1, math.min(128, ((to - from).abs() / arc).ceil()));
    for (var i = 0; i <= steps; i++) {
      final a = from + (to - from) * i / steps;
      into
        ..add(px + hw * math.cos(a))
        ..add(py + hw * math.sin(a));
    }
  }

  for (final line in lines) {
    final raw = line.points;
    // the points, with the repeats left out
    final p = <double>[];
    for (var i = 0; i < raw.length; i += 2) {
      if (p.isEmpty ||
          (raw[i] - p[p.length - 2]).abs() > 1e-12 ||
          (raw[i + 1] - p[p.length - 1]).abs() > 1e-12) {
        p
          ..add(raw[i])
          ..add(raw[i + 1]);
      }
    }
    var closed = line.closed;
    if (closed &&
        p.length > 2 &&
        (p[0] - p[p.length - 2]).abs() < 1e-12 &&
        (p[1] - p[p.length - 1]).abs() < 1e-12) {
      p.length -= 2;
    }
    final n = p.length ~/ 2;
    if (n == 0) {
      continue;
    }
    if (n == 1) {
      if (cap == StrokeCap.round) {
        final d = <double>[];
        arcPoints(d, p[0], p[1], 0, 2 * math.pi);
        emit(d);
      } else if (cap == StrokeCap.square) {
        emit([
          p[0] - hw,
          p[1] - hw,
          p[0] + hw,
          p[1] - hw,
          p[0] + hw,
          p[1] + hw,
          p[0] - hw,
          p[1] + hw,
        ]);
      }
      continue;
    }
    if (n == 2) {
      closed = false;
    }
    final segments = closed ? n : n - 1;
    final ux = List<double>.filled(segments, 0);
    final uy = List<double>.filled(segments, 0);
    for (var i = 0; i < segments; i++) {
      final j = (i + 1) % n;
      final dx = p[2 * j] - p[2 * i];
      final dy = p[2 * j + 1] - p[2 * i + 1];
      final len = math.sqrt(dx * dx + dy * dy);
      ux[i] = dx / len;
      uy[i] = dy / len;
    }
    for (var i = 0; i < segments; i++) {
      final j = (i + 1) % n;
      final nx = -uy[i] * hw;
      final ny = ux[i] * hw;
      emit([
        p[2 * i] + nx,
        p[2 * i + 1] + ny,
        p[2 * j] + nx,
        p[2 * j + 1] + ny,
        p[2 * j] - nx,
        p[2 * j + 1] - ny,
        p[2 * i] - nx,
        p[2 * i + 1] - ny,
      ]);
    }
    // the corners
    final first = closed ? 0 : 1;
    final last = closed ? n : n - 1;
    for (var v = first; v < last; v++) {
      final a = (v - 1 + segments) % segments;
      final b = v % segments;
      final cross = ux[a] * uy[b] - uy[a] * ux[b];
      final dot = ux[a] * ux[b] + uy[a] * uy[b];
      if (cross.abs() < 1e-9 && dot > 0) {
        continue;
      }
      final side = cross > 0 ? -1.0 : 1.0;
      final nax = -uy[a] * side;
      final nay = ux[a] * side;
      final nbx = -uy[b] * side;
      final nby = ux[b] * side;
      final vx = p[2 * v];
      final vy = p[2 * v + 1];
      switch (join) {
        case StrokeJoin.round:
          final from = math.atan2(nay, nax);
          final delta = math.atan2(
            nax * nby - nay * nbx,
            nax * nbx + nay * nby,
          );
          final d = <double>[vx, vy];
          arcPoints(d, vx, vy, from, from + delta);
          emit(d);
        case StrokeJoin.miter
            when 1 + dot > 1e-9 && math.sqrt(2 / (1 + dot)) <= miterLimit:
          final k = hw / (1 + dot);
          emit([
            vx,
            vy,
            vx + hw * nax,
            vy + hw * nay,
            vx + k * (nax + nbx),
            vy + k * (nay + nby),
            vx + hw * nbx,
            vy + hw * nby,
          ]);
        case _:
          emit([
            vx,
            vy,
            vx + hw * nax,
            vy + hw * nay,
            vx + hw * nbx,
            vy + hw * nby,
          ]);
      }
    }
    if (!closed && cap != StrokeCap.butt) {
      for (final atEnd in [false, true]) {
        final px = atEnd ? p[2 * (n - 1)] : p[0];
        final py = atEnd ? p[2 * (n - 1) + 1] : p[1];
        final ox = atEnd ? ux[segments - 1] : -ux[0];
        final oy = atEnd ? uy[segments - 1] : -uy[0];
        if (cap == StrokeCap.square) {
          final nx = -oy * hw;
          final ny = ox * hw;
          emit([
            px + nx,
            py + ny,
            px + nx + hw * ox,
            py + ny + hw * oy,
            px - nx + hw * ox,
            py - ny + hw * oy,
            px - nx,
            py - ny,
          ]);
        } else {
          final d = <double>[];
          final mid = math.atan2(oy, ox);
          arcPoints(d, px, py, mid - math.pi / 2, mid + math.pi / 2);
          emit(d);
        }
      }
    }
  }
}

/// Fills outlines on a [Bitmap] with exact coverage of every pixel: each
/// edge adds its signed area to one row of coverage ([coverage], a
/// `Float32List` of the bitmap's width), the running sum along the row is
/// how much of each pixel is inside, and the pixel takes the paint in that
/// part, over what it had.
///
/// The coverage of a pixel is the area of the outline's inside in it, to
/// what a 32-bit float keeps of it, where the outline does not cross
/// itself within the pixel; where it does the fill rule is applied to the
/// sum, as other rasterisers do.
final class Rasterizer {
  /// A rasterizer drawing on [bitmap].
  Rasterizer(this.bitmap)
    : coverage = Float32List(bitmap.width + 2),
      _width = bitmap.width,
      _height = bitmap.height;

  /// What is drawn on.
  final Bitmap bitmap;

  /// The row's coverage, a pixel's at its index, while a row is made; zero
  /// between rows.
  final Float32List coverage;

  final int _width;
  final int _height;
  var _lo = 0;
  var _hi = 0;

  /// Draws the inside of [edges] by [rule] with [paint], whose own
  /// coordinates [paintToDevice] maps to the bitmap's pixels, its alpha
  /// times [opacity].
  void fill(
    EdgeBuffer edges,
    FillRule rule,
    VectorPaint paint,
    Matrix3 paintToDevice,
    double opacity,
  ) {
    final count = edges.length;
    if (count == 0 || opacity <= 0) {
      return;
    }
    final shader = _Shader.of(paint, paintToDevice, opacity);
    if (shader == null) {
      return;
    }
    final data = edges._data;
    final w = _width.toDouble();
    // the edges that can touch a pixel, by the row they start in
    final starts = Int32List(count);
    final rows = Int32List(_height + 1);
    var kept = 0;
    for (var i = 0; i < count; i++) {
      final x0 = data[4 * i];
      final y0 = data[4 * i + 1];
      final x1 = data[4 * i + 2];
      final y1 = data[4 * i + 3];
      final top = y0 < y1 ? y0 : y1;
      final bottom = y0 < y1 ? y1 : y0;
      if (bottom <= 0 || top >= _height || (x0 >= w && x1 >= w)) {
        continue;
      }
      final row = top <= 0 ? 0 : top.floor();
      starts[kept++] = i;
      rows[row + 1]++;
    }
    if (kept == 0) {
      return;
    }
    for (var r = 0; r < _height; r++) {
      rows[r + 1] += rows[r];
    }
    final order = Int32List(kept);
    final fillAt = Int32List.fromList(rows);
    for (var k = 0; k < kept; k++) {
      final i = starts[k];
      final top = math.min(data[4 * i + 1], data[4 * i + 3]);
      final row = top <= 0 ? 0 : top.floor();
      order[fillAt[row]++] = i;
    }
    final active = Int32List(kept);
    var activeCount = 0;
    var next = 0;
    final firstRow = edges._minY <= 0 ? 0 : edges._minY.floor();
    final lastRow = edges._maxY >= _height ? _height : edges._maxY.ceil();
    for (var y = firstRow; y < lastRow; y++) {
      while (next < kept && rows[y + 1] > next) {
        active[activeCount++] = order[next++];
      }
      if (activeCount == 0) {
        continue;
      }
      _lo = _width + 1;
      _hi = 0;
      var write = 0;
      for (var a = 0; a < activeCount; a++) {
        final i = active[a];
        var x0 = data[4 * i];
        var y0 = data[4 * i + 1];
        var x1 = data[4 * i + 2];
        var y1 = data[4 * i + 3];
        var dir = 1.0;
        if (y0 > y1) {
          dir = -1.0;
          final tx = x0;
          x0 = x1;
          x1 = tx;
          final ty = y0;
          y0 = y1;
          y1 = ty;
        }
        final ya = y0 > y ? y0 : y.toDouble();
        final yb = y1 < y + 1 ? y1 : y + 1.0;
        if (yb > ya) {
          final slope = (x1 - x0) / (y1 - y0);
          _segment(
            x0 + (ya - y0) * slope,
            x0 + (yb - y0) * slope,
            dir * (yb - ya),
            w,
          );
        }
        if (y1 > y + 1) {
          active[write++] = i;
        }
      }
      activeCount = write;
      _resolve(y, rule, shader);
    }
  }

  // the edge's part in a row, from x [xa] to [xb] for [d] of height down
  void _segment(double xa, double xb, double d, double w) {
    if (xa < 0 && xb > 0 || xa > 0 && xb < 0) {
      final t = -xa / (xb - xa);
      _segment(xa, 0, d * t, w);
      _segment(0, xb, d * (1 - t), w);
      return;
    }
    if (xa < w && xb > w || xa > w && xb < w) {
      final t = (w - xa) / (xb - xa);
      _segment(xa, w, d * t, w);
      _segment(w, xb, d * (1 - t), w);
      return;
    }
    if (xa <= 0 && xb <= 0) {
      coverage[0] += d;
      if (_lo > 0) {
        _lo = 0;
      }
      if (_hi < 1) {
        _hi = 1;
      }
      return;
    }
    if (xa >= w && xb >= w) {
      return;
    }
    final lo = xa < xb ? xa : xb;
    final hi = xa < xb ? xb : xa;
    final lo0 = lo.floorToDouble();
    final i0 = lo0.toInt();
    final i1 = hi.ceil();
    if (i0 < _lo) {
      _lo = i0;
    }
    if (i1 + 1 > _hi) {
      _hi = i1 + 1;
    }
    final acc = coverage;
    if (i1 <= i0 + 1) {
      final mid = 0.5 * (xa + xb) - lo0;
      acc[i0] += d - d * mid;
      acc[i0 + 1] += d * mid;
      return;
    }
    final s = 1 / (hi - lo);
    final f0 = lo - lo0;
    final a0 = 0.5 * s * (1 - f0) * (1 - f0);
    final f1 = hi - i1 + 1;
    final am = 0.5 * s * f1 * f1;
    acc[i0] += d * a0;
    if (i1 == i0 + 2) {
      acc[i0 + 1] += d * (1 - a0 - am);
    } else {
      final a1 = s * (1.5 - f0);
      acc[i0 + 1] += d * (a1 - a0);
      for (var x = i0 + 2; x < i1 - 1; x++) {
        acc[x] += d * s;
      }
      final a2 = a1 + (i1 - i0 - 3) * s;
      acc[i1 - 1] += d * (1 - a2 - am);
    }
    acc[i1] += d * am;
  }

  // the row's sums made coverage by [rule], drawn, and cleared
  void _resolve(int y, FillRule rule, _Shader shader) {
    final acc = coverage;
    final pixels = bitmap.pixels;
    final lo = _lo;
    final hi = _hi < _width ? _hi : _width;
    var sum = 0.0;
    var x = lo;
    for (; x < _width; x++) {
      sum += acc[x];
      if (x >= hi && sum.abs() < 1e-5) {
        break;
      }
      final v = sum < 0 ? -sum : sum;
      final c = rule == FillRule.nonZero
          ? (v > 1 ? 1.0 : v)
          : () {
              final t = v - 2 * (v / 2).floorToDouble();
              return t > 1 ? 2 - t : t;
            }();
      if (c < 1 / 1024) {
        continue;
      }
      final (r, g, b, a) = shader.at(x, y);
      final sa = a * c * (1 / 255);
      final i = (y * _width + x) * 4;
      if (sa >= 0.998) {
        pixels[i] = r;
        pixels[i + 1] = g;
        pixels[i + 2] = b;
        pixels[i + 3] = 255;
        continue;
      }
      final da = pixels[i + 3] * (1 / 255);
      final keep = da * (1 - sa);
      final oa = sa + keep;
      if (oa <= 0) {
        continue;
      }
      pixels[i] = ((r * sa + pixels[i] * keep) / oa + 0.5).toInt();
      pixels[i + 1] = ((g * sa + pixels[i + 1] * keep) / oa + 0.5).toInt();
      pixels[i + 2] = ((b * sa + pixels[i + 2] * keep) / oa + 0.5).toInt();
      pixels[i + 3] = (oa * 255 + 0.5).toInt();
    }
    final end = (x > hi ? x : hi) + 2;
    acc.fillRange(lo, end > acc.length ? acc.length : end, 0);
  }
}

// What colours a pixel: a colour or a gradient's table of 256.
final class _Shader {
  _Shader._solid(int argb, double opacity)
    : _r = argb >> 16 & 0xFF,
      _g = argb >> 8 & 0xFF,
      _b = argb & 0xFF,
      _a = (argb >> 24 & 0xFF) * opacity,
      _table = null,
      _radial = false,
      _spread = SpreadMethod.pad,
      _ia = 0,
      _ib = 0,
      _ic = 0,
      _id = 0,
      _ie = 0,
      _if = 0,
      _p = const [],
      _opacity = 1;

  _Shader._gradient(
    this._table,
    this._radial,
    this._spread,
    this._ia,
    this._ib,
    this._ic,
    this._id,
    this._ie,
    this._if,
    this._p,
    this._opacity,
  ) : _r = 0,
      _g = 0,
      _b = 0,
      _a = 0;

  static _Shader? of(VectorPaint paint, Matrix3 toDevice, double opacity) {
    if (!paint.isGradient) {
      return _Shader._solid(paint.argb, opacity.clamp(0.0, 1.0));
    }
    final inv = toDevice.multiply(paint.transform).invert();
    if (inv == null) {
      return null;
    }
    final table = _gradientTable(paint.stops);
    if (table == null) {
      return null;
    }
    final List<double> p;
    if (paint.isRadial) {
      var fx = paint.fx - paint.x1;
      var fy = paint.fy - paint.y1;
      final r = paint.radius;
      if (!(r > 0)) {
        return null;
      }
      final fl = math.sqrt(fx * fx + fy * fy);
      if (fl > r * 0.999) {
        fx *= r * 0.999 / fl;
        fy *= r * 0.999 / fl;
      }
      p = [paint.x1, paint.y1, r, paint.x1 + fx, paint.y1 + fy];
    } else {
      final dx = paint.x2 - paint.x1;
      final dy = paint.y2 - paint.y1;
      final len2 = dx * dx + dy * dy;
      if (!(len2 > 0)) {
        // a gradient of no length is its last colour
        return _Shader._solid(
          paint.stops.last.argb,
          opacity.clamp(0.0, 1.0),
        );
      }
      p = [paint.x1, paint.y1, dx, dy, len2];
    }
    return _Shader._gradient(
      table,
      paint.isRadial,
      paint.spread,
      inv.a,
      inv.b,
      inv.c,
      inv.d,
      inv.e,
      inv.f,
      p,
      opacity.clamp(0.0, 1.0),
    );
  }

  final int _r;
  final int _g;
  final int _b;
  final double _a;
  final Uint8List? _table;
  final bool _radial;
  final SpreadMethod _spread;
  final double _ia;
  final double _ib;
  final double _ic;
  final double _id;
  final double _ie;
  final double _if;
  final List<double> _p;
  final double _opacity;

  (int, int, int, double) at(int x, int y) {
    final table = _table;
    if (table == null) {
      return (_r, _g, _b, _a);
    }
    final px = x + 0.5;
    final py = y + 0.5;
    final gx = _ia * px + _ic * py + _ie;
    final gy = _ib * px + _id * py + _if;
    double t;
    if (_radial) {
      final cx = _p[0];
      final cy = _p[1];
      final r = _p[2];
      final fx = _p[3];
      final fy = _p[4];
      final dx = gx - fx;
      final dy = gy - fy;
      final a = dx * dx + dy * dy;
      if (a < 1e-18) {
        t = 0;
      } else {
        final ex = fx - cx;
        final ey = fy - cy;
        final b = dx * ex + dy * ey;
        final cc = ex * ex + ey * ey - r * r;
        final k = (-b + math.sqrt(math.max(0, b * b - a * cc))) / a;
        t = k > 1e-12 ? 1 / k : 1e12;
      }
    } else {
      t = ((gx - _p[0]) * _p[2] + (gy - _p[1]) * _p[3]) / _p[4];
    }
    switch (_spread) {
      case SpreadMethod.pad:
        t = t < 0 ? 0 : (t > 1 ? 1 : t);
      case SpreadMethod.repeat:
        t -= t.floorToDouble();
      case SpreadMethod.reflect:
        t -= 2 * (t / 2).floorToDouble();
        if (t > 1) {
          t = 2 - t;
        }
    }
    final i = (t * 255 + 0.5).toInt() * 4;
    return (table[i], table[i + 1], table[i + 2], table[i + 3] * _opacity);
  }
}

// the colours of [stops] at 256 points, red, green, blue and alpha each,
// from interpolating the colours as they are; null for no stops
Uint8List? _gradientTable(List<GradientStop> stops) {
  if (stops.isEmpty) {
    return null;
  }
  final sorted = [...stops]..sort((a, b) => a.offset.compareTo(b.offset));
  final table = Uint8List(256 * 4);
  var s = 0;
  for (var i = 0; i < 256; i++) {
    final t = i / 255;
    while (s + 1 < sorted.length && sorted[s + 1].offset <= t) {
      s++;
    }
    final lo = sorted[s];
    int a;
    int r;
    int g;
    int b;
    if (t <= lo.offset || s + 1 >= sorted.length) {
      a = lo.argb >> 24 & 0xFF;
      r = lo.argb >> 16 & 0xFF;
      g = lo.argb >> 8 & 0xFF;
      b = lo.argb & 0xFF;
    } else {
      final hi = sorted[s + 1];
      final span = hi.offset - lo.offset;
      final u = span <= 0 ? 1.0 : (t - lo.offset) / span;
      int mix(int shift) {
        final x = lo.argb >> shift & 0xFF;
        final y = hi.argb >> shift & 0xFF;
        return (x + (y - x) * u + 0.5).toInt();
      }

      a = mix(24);
      r = mix(16);
      g = mix(8);
      b = mix(0);
    }
    table[4 * i] = r;
    table[4 * i + 1] = g;
    table[4 * i + 2] = b;
    table[4 * i + 3] = a;
  }
  return table;
}
