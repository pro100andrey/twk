import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:twk_rich/image.dart';

// the area of the polygon (x, y, x, y, ...) inside the pixel (px, py), by
// clipping it to the pixel's square one side at a time
double exactCoverage(List<double> poly, int px, int py) {
  var pts = [
    for (var i = 0; i < poly.length; i += 2) (poly[i], poly[i + 1]),
  ];
  (double, double) cut((double, double) a, (double, double) b, double t) =>
      (a.$1 + (b.$1 - a.$1) * t, a.$2 + (b.$2 - a.$2) * t);
  List<(double, double)> clip(
    List<(double, double)> input,
    double Function((double, double)) side,
  ) {
    final out = <(double, double)>[];
    for (var i = 0; i < input.length; i++) {
      final a = input[i];
      final b = input[(i + 1) % input.length];
      final sa = side(a);
      final sb = side(b);
      if (sa >= 0) {
        out.add(a);
      }
      if ((sa >= 0) != (sb >= 0)) {
        out.add(cut(a, b, sa / (sa - sb)));
      }
    }
    return out;
  }

  pts = clip(pts, (p) => p.$1 - px);
  if (pts.isEmpty) {
    return 0;
  }
  pts = clip(pts, (p) => px + 1 - p.$1);
  if (pts.isEmpty) {
    return 0;
  }
  pts = clip(pts, (p) => p.$2 - py);
  if (pts.isEmpty) {
    return 0;
  }
  pts = clip(pts, (p) => py + 1 - p.$2);
  var area = 0.0;
  for (var i = 0; i < pts.length; i++) {
    final a = pts[i];
    final b = pts[(i + 1) % pts.length];
    area += a.$1 * b.$2 - b.$1 * a.$2;
  }
  return area.abs() / 2;
}

// a polygon with every vertex seen from the centre: simple, not convex
List<double> starPolygon(math.Random random, double size) {
  final n = 3 + random.nextInt(14);
  final angles = [for (var i = 0; i < n; i++) random.nextDouble() * 2 * math.pi]
    ..sort();
  final cx = size / 2 + random.nextDouble() - 0.5;
  final cy = size / 2 + random.nextDouble() - 0.5;
  final points = <double>[];
  for (final a in angles) {
    final radius = (0.1 + 0.9 * random.nextDouble()) * size * 0.48;
    points
      ..add(cx + math.cos(a) * radius)
      ..add(cy + math.sin(a) * radius);
  }
  return points;
}

Bitmap draw(
  int size,
  void Function(PixelCanvas canvas) paint, {
  double scale = 1,
}) {
  final canvas = PixelCanvas(size / scale, size / scale);
  paint(canvas);
  return canvas.finish().render(size, size);
}

int alphaAt(Bitmap b, int x, int y) => b.pixel(x, y) >> 24;

void main() {
  const white = VectorPaint.solid(0xFFFFFFFF);

  group('coverage against the exact area', () {
    for (final rule in FillRule.values) {
      test('a seeded random polygon, $rule, within 1/256 of each pixel', () {
        final random = math.Random(20260);
        var worst = 0.0;
        for (var round = 0; round < 60; round++) {
          const size = 32;
          final poly = starPolygon(random, size.toDouble());
          // either way round
          final wound = round.isEven
              ? poly
              : [
                  for (var i = poly.length - 2; i >= 0; i -= 2) ...[
                    poly[i],
                    poly[i + 1],
                  ],
                ];
          final bitmap = draw(
            size,
            (c) => c.fillPath(
              VectorPath()..addPolygon(wound),
              white,
              rule: rule,
            ),
          );
          var sum = 0.0;
          var exactSum = 0.0;
          for (var y = 0; y < size; y++) {
            for (var x = 0; x < size; x++) {
              final exact = exactCoverage(poly, x, y);
              final got = alphaAt(bitmap, x, y) / 255;
              worst = math.max(worst, (got - exact).abs());
              sum += got;
              exactSum += exact;
            }
          }
          expect(
            (sum - exactSum).abs(),
            lessThan(exactSum / 256 + 0.5),
            reason: 'round $round: total area',
          );
        }
        expect(worst, lessThan(1 / 256));
      });
    }

    test('under a scale and a turn, the polygon of the mapped points', () {
      final random = math.Random(7);
      final m = const Matrix3.translation(
        14,
        9,
      ).multiply(Matrix3.rotation(0.6)).multiply(const Matrix3.scale(1.7, 0.8));
      for (var round = 0; round < 20; round++) {
        final poly = starPolygon(random, 16);
        final mapped = [
          for (var i = 0; i < poly.length; i += 2) ...[
            m.mapX(poly[i], poly[i + 1]),
            m.mapY(poly[i], poly[i + 1]),
          ],
        ];
        final bitmap = draw(48, (c) {
          c
            ..transform(m)
            ..fillPath(VectorPath()..addPolygon(poly), white);
        });
        for (var y = 0; y < 48; y++) {
          for (var x = 0; x < 48; x++) {
            expect(
              alphaAt(bitmap, x, y) / 255,
              closeTo(exactCoverage(mapped, x, y), 1 / 256),
              reason: 'pixel $x, $y of round $round',
            );
          }
        }
      }
    });

    test('a polygon past the edges keeps what is inside', () {
      final poly = [-10.5, -3.25, 40.0, 2.5, 20.0, 50.75, -6.0, 20.0];
      final bitmap = draw(
        24,
        (c) => c.fillPath(VectorPath()..addPolygon(poly), white),
      );
      for (var y = 0; y < 24; y++) {
        for (var x = 0; x < 24; x++) {
          expect(
            alphaAt(bitmap, x, y) / 255,
            closeTo(exactCoverage(poly, x, y), 1 / 256),
            reason: 'pixel $x, $y',
          );
        }
      }
    });
  });

  group('fill rules', () {
    VectorPath nested(bool innerReversed) {
      final p = VectorPath()..addRect(2, 2, 12, 12);
      if (innerReversed) {
        p
          ..moveTo(5, 5)
          ..lineTo(5, 11)
          ..lineTo(11, 11)
          ..lineTo(11, 5)
          ..close();
      } else {
        p.addRect(5, 5, 6, 6);
      }
      return p;
    }

    test('even-odd leaves the inner square a hole, whichever way it winds', () {
      for (final reversed in [false, true]) {
        final b = draw(
          16,
          (c) => c.fillPath(nested(reversed), white, rule: FillRule.evenOdd),
        );
        expect(alphaAt(b, 3, 3), 255);
        expect(alphaAt(b, 8, 8), 0, reason: 'reversed: $reversed');
      }
    });

    test('non-zero fills the inner square wound the same way only', () {
      final same = draw(16, (c) => c.fillPath(nested(false), white));
      final opposite = draw(16, (c) => c.fillPath(nested(true), white));
      expect(alphaAt(same, 8, 8), 255);
      expect(alphaAt(opposite, 8, 8), 0);
    });

    test('a pentagram: the star is filled by non-zero, its middle not by '
        'even-odd', () {
      final points = [
        for (var i = 0; i < 5; i++) ...[
          16 + 14 * math.cos(-math.pi / 2 + i * 4 * math.pi / 5),
          16 + 14 * math.sin(-math.pi / 2 + i * 4 * math.pi / 5),
        ],
      ];
      final nz = draw(
        32,
        (c) => c.fillPath(VectorPath()..addPolygon(points), white),
      );
      final eo = draw(
        32,
        (c) => c.fillPath(
          VectorPath()..addPolygon(points),
          white,
          rule: FillRule.evenOdd,
        ),
      );
      expect(alphaAt(nz, 16, 16), 255);
      expect(alphaAt(eo, 16, 16), 0);
    });
  });

  group('paths', () {
    test('an ellipse has the area of an ellipse', () {
      final b = draw(
        64,
        (c) => c.fillPath(VectorPath()..addEllipse(32, 32, 28, 17), white),
      );
      var area = 0.0;
      for (var y = 0; y < 64; y++) {
        for (var x = 0; x < 64; x++) {
          area += alphaAt(b, x, y) / 255;
        }
      }
      expect(area, closeTo(math.pi * 28 * 17, 1.0));
    });

    test('an arc of each flag ends where it is told to', () {
      for (final large in [false, true]) {
        for (final sweep in [false, true]) {
          final p = VectorPath()
            ..moveTo(10, 20)
            ..arcTo(12, 8, 30, large, sweep, 40, 25);
          expect(p.coords[p.coords.length - 2], closeTo(40, 1e-9));
          expect(p.coords.last, closeTo(25, 1e-9));
        }
      }
    });

    test('a path with a segment past the limit is refused', () {
      final p = VectorPath();
      expect(() {
        for (var i = 0; i <= VectorPath.segmentLimit; i++) {
          p.lineTo(i.toDouble(), 0);
        }
      }, throwsStateError);
    });
  });

  group('strokes', () {
    test('a line of a whole width on pixel edges is solid, and no more', () {
      final b = draw(
        16,
        (c) => c.strokePath(
          VectorPath()
            ..moveTo(2, 8)
            ..lineTo(14, 8),
          white,
          width: 4,
        ),
      );
      expect(alphaAt(b, 5, 6), 255);
      expect(alphaAt(b, 5, 9), 255);
      expect(alphaAt(b, 5, 5), 0);
      expect(alphaAt(b, 5, 10), 0);
      expect(alphaAt(b, 1, 8), 0, reason: 'a butt cap stops at the end');
      expect(alphaAt(b, 2, 8), 255);
    });

    test('caps add what they say', () {
      double area(StrokeCap cap) {
        final b = draw(
          32,
          (c) => c.strokePath(
            VectorPath()
              ..moveTo(8, 16)
              ..lineTo(24, 16),
            white,
            width: 6,
            cap: cap,
          ),
        );
        var sum = 0.0;
        for (var y = 0; y < 32; y++) {
          for (var x = 0; x < 32; x++) {
            sum += alphaAt(b, x, y) / 255;
          }
        }
        return sum;
      }

      expect(area(StrokeCap.butt), closeTo(16 * 6, 0.2));
      expect(area(StrokeCap.square), closeTo(22 * 6, 0.2));
      expect(area(StrokeCap.round), closeTo(16 * 6 + math.pi * 9, 0.3));
    });

    test(
      'joins of a corner: miter fills it, bevel cuts it, round curves it',
      () {
        double corner(StrokeJoin join) {
          final b = draw(
            32,
            (c) => c.strokePath(
              VectorPath()
                ..moveTo(4, 28)
                ..lineTo(4, 4)
                ..lineTo(28, 4),
              white,
              width: 8,
              join: join,
            ),
          );
          // the pixel at the outer corner of the stroke's outline
          return alphaAt(b, 0, 0) / 255;
        }

        expect(corner(StrokeJoin.miter), 1);
        expect(corner(StrokeJoin.bevel), 0);
        expect(corner(StrokeJoin.round), 0);
      },
    );

    test('a miter past the limit is a bevel', () {
      // a sharp turn: ratio 1 / sin(10 deg) is well over 4
      final b = draw(
        64,
        (c) => c.strokePath(
          VectorPath()
            ..moveTo(4, 30)
            ..lineTo(56, 32)
            ..lineTo(4, 34),
          white,
          width: 4,
        ),
      );
      var farthest = 0;
      for (var x = 0; x < 64; x++) {
        if (alphaAt(b, x, 32) > 0) {
          farthest = x;
        }
      }
      expect(farthest, lessThan(60));
    });

    test('a closed path has a join at its start too', () {
      final b = draw(
        24,
        (c) => c.strokePath(
          VectorPath()..addRect(6, 6, 12, 12),
          white,
          width: 4,
        ),
      );
      expect(alphaAt(b, 4, 4), 255, reason: 'the corner where it began');
      expect(alphaAt(b, 12, 12), 0);
    });
  });

  group('paints', () {
    test('a linear gradient runs between its stops and pads past them', () {
      final b = draw(
        32,
        (c) => c.fillPath(
          VectorPath()..addRect(0, 0, 32, 32),
          const VectorPaint.linear(8, 0, 24, 0, [
            GradientStop(0, 0xFFFF0000),
            GradientStop(1, 0xFF0000FF),
          ]),
        ),
      );
      expect(b.pixel(2, 5), 0xFFFF0000);
      expect(b.pixel(30, 5), 0xFF0000FF);
      final mid = b.pixel(16, 5);
      expect((mid >> 16) & 0xFF, closeTo(128, 8));
      expect(mid & 0xFF, closeTo(128, 8));
    });

    test('a radial gradient: the centre is the first stop, the rim the '
        'last', () {
      final b = draw(
        32,
        (c) => c.fillPath(
          VectorPath()..addRect(0, 0, 32, 32),
          const VectorPaint.radial(16, 16, 12, [
            GradientStop(0, 0xFFFFFFFF),
            GradientStop(1, 0xFF000000),
          ]),
        ),
      );
      expect(b.pixel(16, 16) & 0xFF, greaterThan(235));
      expect(b.pixel(31, 16) & 0xFF, 0);
    });

    test('reflect and repeat spread a gradient past its stops', () {
      for (final spread in [SpreadMethod.reflect, SpreadMethod.repeat]) {
        final b = draw(
          32,
          (c) => c.fillPath(
            VectorPath()..addRect(0, 0, 32, 32),
            VectorPaint.linear(0, 0, 8, 0, const [
              GradientStop(0, 0xFF000000),
              GradientStop(1, 0xFFFFFFFF),
            ], spread: spread),
          ),
        );
        final inside = b.pixel(6, 0) & 0xFF;
        final next = b.pixel(14, 0) & 0xFF;
        // 6 and 14 are the same distance in from the first and second
        // stop's side of the second tile (reflect) or the start (repeat)
        expect(
          next,
          spread == SpreadMethod.repeat
              ? closeTo(inside, 6)
              : closeTo(255 - inside + 0, 40),
        );
      }
    });

    test('a translucent fill goes over what is under it', () {
      final b = draw(8, (c) {
        c
          ..fillPath(
            VectorPath()..addRect(0, 0, 8, 8),
            const VectorPaint.solid(0xFFFF0000),
          )
          ..fillPath(
            VectorPath()..addRect(0, 0, 8, 8),
            const VectorPaint.solid(0x800000FF),
          );
      });
      final p = b.pixel(4, 4);
      expect(p >> 24, 255);
      expect((p >> 16) & 0xFF, closeTo(127, 2));
      expect(p & 0xFF, closeTo(128, 2));
    });

    test('opacity weighs a command', () {
      final b = draw(
        8,
        (c) => c.fillPath(
          VectorPath()..addRect(0, 0, 8, 8),
          white,
          opacity: 0.5,
        ),
      );
      expect(alphaAt(b, 4, 4), closeTo(128, 1));
    });
  });

  group('a picture', () {
    VectorPicture sample() {
      final c = PixelCanvas(40, 30)
        ..fillPath(
          VectorPath()..addEllipse(20, 15, 18, 12),
          const VectorPaint.radial(20, 15, 18, [
            GradientStop(0, 0xFFFFCC00),
            GradientStop(1, 0xFF3300CC),
          ]),
        )
        ..save()
        ..rotate(0.4)
        ..strokePath(
          VectorPath()
            ..moveTo(4, 4)
            ..cubicTo(30, 0, 10, 30, 36, 26),
          const VectorPaint.solid(0xFF00AA44),
          width: 3,
          cap: StrokeCap.round,
          join: StrokeJoin.round,
        )
        ..restore();
      return c.finish();
    }

    test('sent as what a port takes and made again, it draws the same', () {
      final picture = sample();
      final again = VectorPicture.fromTransfer(picture.toTransfer());
      expect(again.width, picture.width);
      expect(again.render(80, 60).pixels, picture.render(80, 60).pixels);
    });

    test('a part of it drawn on the pixels is the picture cropped', () {
      final picture = sample();
      final whole = picture.render(80, 60);
      final part = picture.render(
        40,
        30,
        x: 20,
        y: 15,
        sourceWidth: 20,
        sourceHeight: 15,
      );
      // the lower right quarter, as the whole draws it, to the pixel
      for (var y = 0; y < 30; y++) {
        for (var x = 0; x < 40; x++) {
          final a = whole.pixel(40 + x, 30 + y);
          final b = part.pixel(x, y);
          for (final shift in [0, 8, 16, 24]) {
            expect(
              ((a >> shift) & 0xFF) - ((b >> shift) & 0xFF),
              inInclusiveRange(-3, 3),
            );
          }
        }
      }
    });

    test('drawn larger it has more detail, not the same pixels scaled', () {
      final picture = sample();
      final small = picture.render(20, 15);
      final large = picture.render(160, 120);
      expect(large.width, 160);
      // an edge of the ellipse is crisp at 160: some pixels are fully
      // clear next to fully drawn ones, within two pixels of each other
      var crisp = 0;
      for (var x = 1; x < 159; x++) {
        final a = large.pixel(x, 60) >> 24;
        final b = large.pixel(x + 1, 60) >> 24;
        if ((a - b).abs() > 200) {
          crisp++;
        }
      }
      expect(crisp, greaterThan(0));
      expect(small.width, 20);
    });

    test('too many pixels are refused', () {
      expect(
        () => sample().render(VectorPicture.maxSide + 1, 1),
        throwsRangeError,
      );
    });
  });
}
