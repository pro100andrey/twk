import 'dart:math' as math;
import 'dart:typed_data';

import 'bitmap.dart';
import 'vector_paint.dart';
import 'vector_path.dart';
import 'vector_raster.dart';

/// A picture that is drawn at the size it is asked for, not scaled from
/// pixels: what `ImageSource.vector` shows, re-made for each box and
/// density of cell that it is shown in.
abstract interface class VectorRenderer {
  /// The picture's own width, in its units; its aspect, and with [height]
  /// the pixels it takes where its box does not say.
  double get width;

  /// The picture's own height.
  double get height;

  /// The part of the picture that starts at ([x], [y]) and is
  /// [sourceWidth] × [sourceHeight] (the whole where left out), drawn on
  /// [pixelWidth] × [pixelHeight] pixels, transparent where it draws
  /// nothing.
  Bitmap render(
    int pixelWidth,
    int pixelHeight, {
    double x = 0,
    double y = 0,
    double? sourceWidth,
    double? sourceHeight,
  });
}

/// One thing a [VectorPicture] draws.
final class VectorCommand {
  /// [path] filled, or stroked where [strokeWidth] is given, with [paint].
  const VectorCommand(
    this.path,
    this.paint, {
    this.matrix = Matrix3.identity,
    this.rule = FillRule.nonZero,
    this.strokeWidth,
    this.cap = StrokeCap.butt,
    this.join = StrokeJoin.miter,
    this.miterLimit = 4,
    this.opacity = 1,
  });

  /// The outline, in the picture's coordinates mapped by [matrix].
  final VectorPath path;

  /// The colours.
  final VectorPaint paint;

  /// Where the path is in the picture.
  final Matrix3 matrix;

  /// What a path that crosses itself encloses (a fill).
  final FillRule rule;

  /// The width of the line, in the path's own units; null for a fill.
  final double? strokeWidth;

  /// How the ends of a stroke are drawn.
  final StrokeCap cap;

  /// How the corners of a stroke are drawn.
  final StrokeJoin join;

  /// How far a mitered corner goes, in widths of the stroke.
  final double miterLimit;

  /// How opaque it is, 0 to 1, on top of the paint's own alpha.
  final double opacity;
}

/// A retained picture: the list of what is drawn ([commands]), kept as it
/// is so that it can be drawn again at any size: a [VectorRenderer] whose
/// pixels are made by an analytic scanline rasteriser, crisp at every
/// density, from a cell of 1 × 2 pixels (`BlockMode.half`) to one of
/// 10 × 20 (kitty and sixel).
///
/// Made by a [PixelCanvas], or by the SVG reader of
/// `package:twk_rich/svg.dart`.
///
/// ```dart
/// final canvas = PixelCanvas(100, 100)
///   ..fillPath(
///     VectorPath()..addEllipse(50, 50, 40, 30),
///     const VectorPaint.solid(0xFFCC3300),
///   );
/// final bitmap = canvas.finish().render(200, 200);
/// ```
final class VectorPicture implements VectorRenderer {
  /// A picture of [commands], [width] × [height] in its units.
  VectorPicture(this.width, this.height, List<VectorCommand> commands)
    : assert(width > 0 && height > 0, 'a picture has a size'),
      commands = List.unmodifiable(commands);

  /// The picture [toTransfer] made.
  factory VectorPicture.fromTransfer(Object transfer) {
    final t = transfer as List<Object?>;
    final paints = <VectorPaint>[
      for (final raw in t[2]! as List<Object?>) _paintOf(raw! as List<Object?>),
    ];
    final commands = <VectorCommand>[
      for (final raw in t[3]! as List<Object?>)
        _commandOf(raw! as List<Object?>, paints),
    ];
    return VectorPicture(t[0]! as double, t[1]! as double, commands);
  }

  @override
  final double width;

  @override
  final double height;

  /// What it draws, the first at the bottom.
  final List<VectorCommand> commands;

  /// The largest side [render] makes, in pixels: a larger picture is
  /// refused (a `RangeError`).
  static const maxSide = 16384;

  /// The most pixels [render] makes.
  static const int maxPixels = 64 << 20;

  @override
  Bitmap render(
    int pixelWidth,
    int pixelHeight, {
    double x = 0,
    double y = 0,
    double? sourceWidth,
    double? sourceHeight,
  }) {
    if (pixelWidth < 1 ||
        pixelHeight < 1 ||
        pixelWidth > maxSide ||
        pixelHeight > maxSide ||
        pixelWidth * pixelHeight > maxPixels) {
      throw RangeError('A picture of $pixelWidth × $pixelHeight pixels');
    }
    final bitmap = Bitmap(pixelWidth, pixelHeight);
    final sw = sourceWidth ?? width - x;
    final sh = sourceHeight ?? height - y;
    final base = Matrix3.scale(
      pixelWidth / sw,
      pixelHeight / sh,
    ).multiply(Matrix3.translation(-x, -y));
    final raster = Rasterizer(bitmap);
    for (final command in commands) {
      final m = base.multiply(command.matrix);
      final edges = EdgeBuffer();
      final width = command.strokeWidth;
      if (width == null) {
        for (final line in flatten(command.path, m, 0.01)) {
          edges.polygon(line.points);
        }
      } else {
        final scale = m.maxScale;
        if (!(scale > 0) || !scale.isFinite) {
          continue;
        }
        strokeLines(
          flatten(command.path, Matrix3.identity, 0.01 / scale),
          width,
          command.cap,
          command.join,
          command.miterLimit,
          m,
          edges,
        );
      }
      raster.fill(
        edges,
        width == null ? command.rule : FillRule.nonZero,
        command.paint,
        m,
        command.opacity,
      );
    }
    return bitmap;
  }

  /// The picture as what an isolate's port takes (lists of numbers, typed
  /// lists), for [VectorPicture.fromTransfer].
  Object toTransfer() {
    final paints = <VectorPaint>[];
    final cmds = <Object?>[];
    for (final c in commands) {
      final p = c.paint;
      var index = paints.indexOf(p);
      if (index < 0) {
        index = paints.length;
        paints.add(p);
      }
      final (verbs, coords) = c.path.toTyped();
      cmds.add([
        verbs,
        coords,
        index,
        c.matrix.toList(),
        c.rule.index,
        c.strokeWidth,
        c.cap.index,
        c.join.index,
        c.miterLimit,
        c.opacity,
      ]);
    }
    return [
      width,
      height,
      [
        for (final p in paints)
          [
            p.isGradient,
            p.isRadial,
            p.argb,
            p.x1,
            p.y1,
            p.x2,
            p.y2,
            p.radius,
            p.fx,
            p.fy,
            p.spread.index,
            p.transform.toList(),
            [
              for (final s in p.stops) ...[s.offset, s.argb.toDouble()],
            ],
          ],
      ],
      cmds,
    ];
  }

  static Matrix3 _matrixOf(Object? o) {
    final m = (o! as List<Object?>).cast<double>();
    return Matrix3(m[0], m[1], m[2], m[3], m[4], m[5]);
  }

  static VectorPaint _paintOf(List<Object?> p) {
    if (!(p[0]! as bool)) {
      return VectorPaint.solid(p[2]! as int);
    }
    final raw = (p[12]! as List<Object?>).cast<double>();
    final stops = [
      for (var i = 0; i < raw.length; i += 2)
        GradientStop(raw[i], raw[i + 1].toInt()),
    ];
    final spread = SpreadMethod.values[p[10]! as int];
    final transform = _matrixOf(p[11]);
    return (p[1]! as bool)
        ? VectorPaint.radial(
            p[3]! as double,
            p[4]! as double,
            p[7]! as double,
            stops,
            fx: p[8]! as double,
            fy: p[9]! as double,
            spread: spread,
            transform: transform,
          )
        : VectorPaint.linear(
            p[3]! as double,
            p[4]! as double,
            p[5]! as double,
            p[6]! as double,
            stops,
            spread: spread,
            transform: transform,
          );
  }

  static VectorCommand _commandOf(List<Object?> c, List<VectorPaint> paints) {
    final verbs = c[0]! as Uint8List;
    final coords = c[1]! as Float64List;
    return VectorCommand(
      VectorPath.fromData(verbs, coords),
      paints[c[2]! as int],
      matrix: _matrixOf(c[3]),
      rule: FillRule.values[c[4]! as int],
      strokeWidth: c[5] as double?,
      cap: StrokeCap.values[c[6]! as int],
      join: StrokeJoin.values[c[7]! as int],
      miterLimit: c[8]! as double,
      opacity: c[9]! as double,
    );
  }

  @override
  String toString() =>
      'VectorPicture($width × $height, '
      '${commands.length} commands)';
}

/// Records what is drawn into a [VectorPicture]: paths filled and stroked
/// with colours and gradients, under a transform that [save] and [restore]
/// keep.
class PixelCanvas {
  /// A canvas for a picture of [width] × [height] units.
  PixelCanvas(this.width, this.height)
    : assert(width > 0 && height > 0, 'a picture has a size');

  /// The most commands a canvas takes: one more is a [StateError].
  static const int commandLimit = 1 << 20;

  /// The picture's width.
  final double width;

  /// The picture's height.
  final double height;

  final List<VectorCommand> _commands = [];
  final List<Matrix3> _saved = [];
  Matrix3 _matrix = Matrix3.identity;

  /// The transform what is drawn next goes through.
  Matrix3 get matrix => _matrix;

  /// How many commands were recorded.
  int get length => _commands.length;

  /// Keeps the transform to [restore] it.
  void save() => _saved.add(_matrix);

  /// Goes back to the transform of the last [save]; nothing where there is
  /// none.
  void restore() {
    if (_saved.isNotEmpty) {
      _matrix = _saved.removeLast();
    }
  }

  /// Makes what is drawn next go through [m] first.
  void transform(Matrix3 m) => _matrix = _matrix.multiply(m);

  /// Shifts what is drawn next by ([dx], [dy]).
  void translate(double dx, double dy) =>
      transform(Matrix3.translation(dx, dy));

  /// Scales what is drawn next.
  void scale(double sx, [double? sy]) => transform(Matrix3.scale(sx, sy));

  /// Turns what is drawn next by [radians].
  void rotate(double radians) => transform(Matrix3.rotation(radians));

  void _record(VectorCommand c) {
    if (_commands.length >= commandLimit) {
      throw StateError('A picture has at most $commandLimit commands');
    }
    _commands.add(c);
  }

  /// Fills [path] with [paint]; [opacity] is on top of the paint's alpha.
  void fillPath(
    VectorPath path,
    VectorPaint paint, {
    FillRule rule = FillRule.nonZero,
    double opacity = 1,
  }) => _record(
    VectorCommand(
      path,
      paint,
      matrix: _matrix,
      rule: rule,
      opacity: opacity,
    ),
  );

  /// Draws a line [width] wide along [path].
  void strokePath(
    VectorPath path,
    VectorPaint paint, {
    double width = 1,
    StrokeCap cap = StrokeCap.butt,
    StrokeJoin join = StrokeJoin.miter,
    double miterLimit = 4,
    double opacity = 1,
  }) => _record(
    VectorCommand(
      path,
      paint,
      matrix: _matrix,
      strokeWidth: math.max(0, width),
      cap: cap,
      join: join,
      miterLimit: miterLimit,
      opacity: opacity,
    ),
  );

  /// What was drawn, as a picture; the canvas goes on to record for
  /// another.
  VectorPicture finish() => VectorPicture(width, height, _commands);
}
