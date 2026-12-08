import 'vector_path.dart';

/// Which points a path's outline encloses where it crosses itself.
enum FillRule {
  /// A point is inside where the outline winds round it at all.
  nonZero,

  /// A point is inside where the outline winds round it an odd number of
  /// times.
  evenOdd,
}

/// What a gradient does past its first and last stop.
enum SpreadMethod {
  /// Keeps the colour of the stop.
  pad,

  /// Goes back and forth between the stops.
  reflect,

  /// Starts again from the first stop.
  repeat,
}

/// How the end of an open line is drawn.
enum StrokeCap {
  /// Square at the end point.
  butt,

  /// A half disc round the end point.
  round,

  /// Square, past the end point by half the width.
  square,
}

/// How two lines of a stroke meet.
enum StrokeJoin {
  /// Prolonged to a point, where it is not longer than the miter limit.
  miter,

  /// A disc's arc round the corner.
  round,

  /// Cut across.
  bevel,
}

/// A colour of a gradient at [offset] (0 to 1 along it).
final class GradientStop {
  /// The colour [argb] (`0xAARRGGBB`, not premultiplied) at [offset].
  const GradientStop(this.offset, this.argb);

  /// Where along the gradient, 0 to 1.
  final double offset;

  /// The colour, `0xAARRGGBB`.
  final int argb;

  @override
  bool operator ==(Object other) =>
      other is GradientStop && other.offset == offset && other.argb == argb;

  @override
  int get hashCode => Object.hash(offset, argb);
}

/// Where the colours of a shape come from: one colour, or a linear or
/// radial gradient.
final class VectorPaint {
  /// One colour, [argb] as `0xAARRGGBB` and not premultiplied.
  const VectorPaint.solid(this.argb)
    : isRadial = false,
      isGradient = false,
      x1 = 0,
      y1 = 0,
      x2 = 0,
      y2 = 0,
      radius = 0,
      fx = 0,
      fy = 0,
      stops = const [],
      spread = SpreadMethod.pad,
      transform = Matrix3.identity;

  /// A gradient along the line from ([x1], [y1]) to ([x2], [y2]), in the
  /// coordinates [transform] maps to those of the shape (the identity: the
  /// shape's own).
  const VectorPaint.linear(
    this.x1,
    this.y1,
    this.x2,
    this.y2,
    this.stops, {
    this.spread = SpreadMethod.pad,
    this.transform = Matrix3.identity,
  }) : argb = 0,
       isRadial = false,
       isGradient = true,
       radius = 0,
       fx = 0,
       fy = 0;

  /// A gradient from the focus ([fx], [fy]) out to the circle of [radius]
  /// round ([cx], [cy]), the coordinates as for [VectorPaint.linear]. A
  /// focus outside the circle is taken to its edge.
  const VectorPaint.radial(
    double cx,
    double cy,
    this.radius,
    this.stops, {
    double? fx,
    double? fy,
    this.spread = SpreadMethod.pad,
    this.transform = Matrix3.identity,
  }) : argb = 0,
       isRadial = true,
       isGradient = true,
       x1 = cx,
       y1 = cy,
       x2 = 0,
       y2 = 0,
       fx = fx ?? cx,
       fy = fy ?? cy;

  /// The colour of a solid paint.
  final int argb;

  /// Whether it is a gradient.
  final bool isGradient;

  /// Whether it is a radial gradient.
  final bool isRadial;

  /// A linear gradient's start, or a radial one's centre.
  final double x1;

  /// A linear gradient's start, or a radial one's centre.
  final double y1;

  /// A linear gradient's end.
  final double x2;

  /// A linear gradient's end.
  final double y2;

  /// A radial gradient's radius.
  final double radius;

  /// A radial gradient's focus.
  final double fx;

  /// A radial gradient's focus.
  final double fy;

  /// The colours of a gradient, by offset.
  final List<GradientStop> stops;

  /// What the gradient does outside its stops.
  final SpreadMethod spread;

  /// The map from the gradient's coordinates to the shape's.
  final Matrix3 transform;
}
