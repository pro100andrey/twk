/// Where an image placement lands on the canvas, in pixels, cropped to the
/// viewport: the geometry both renderers draw an image with.
library;

import 'package:twk_term/emulator.dart' show ImagePlacement;

/// A rectangle of an image drawn into a rectangle of the canvas.
final class ImageQuad {
  /// A quad drawing the source rectangle ([sx], [sy], [sw], [sh]) of an image
  /// into the canvas's ([dx], [dy], [dw], [dh]).
  const ImageQuad(
    this.sx,
    this.sy,
    this.sw,
    this.sh,
    this.dx,
    this.dy,
    this.dw,
    this.dh,
  );

  /// Left edge of the part of the image drawn, in the image's pixels.
  final double sx;

  /// Top edge of it.
  final double sy;

  /// Width of it.
  final double sw;

  /// Height of it.
  final double sh;

  /// Left edge on the canvas, in canvas pixels.
  final double dx;

  /// Top edge on the canvas.
  final double dy;

  /// Width on the canvas.
  final double dw;

  /// Height on the canvas.
  final double dh;

  @override
  String toString() => 'ImageQuad($sx,$sy ${sw}x$sh -> $dx,$dy ${dw}x$dh)';
}

/// The quad of [p], an image of [imageWidth] by [imageHeight] pixels, on a
/// canvas of [columns] by [rows] cells of [cellWidth] by [cellHeight] pixels
/// whose top row is the absolute row [top]; null where nothing of it is
/// inside.
///
/// The part of the image shown is the placement's source rectangle. It is
/// drawn at its own size where that is what the placement's cells were
/// counted from (their number is that size rounded up, as the store makes it
/// from a sixel's or a kitty image's pixels), and stretched to the cells the
/// placement covers otherwise (a program that asked for a size). What falls
/// outside the canvas is cut away, the source rectangle with it.
ImageQuad? layoutImage(
  ImagePlacement p, {
  required int imageWidth,
  required int imageHeight,
  required int cellWidth,
  required int cellHeight,
  required int columns,
  required int rows,
  required int top,
}) {
  final sx = p.sourceX < 0 ? 0 : p.sourceX;
  final sy = p.sourceY < 0 ? 0 : p.sourceY;
  var sw = imageWidth - sx;
  if (p.sourceWidth > 0 && p.sourceWidth < sw) {
    sw = p.sourceWidth;
  }
  var sh = imageHeight - sy;
  if (p.sourceHeight > 0 && p.sourceHeight < sh) {
    sh = p.sourceHeight;
  }
  if (sw <= 0 || sh <= 0 || cellWidth <= 0 || cellHeight <= 0) {
    return null;
  }
  final ox = p.offsetX < 0 ? 0 : p.offsetX;
  final oy = p.offsetY < 0 ? 0 : p.offsetY;
  final natural =
      (sw + ox + cellWidth - 1) ~/ cellWidth == p.columns &&
      (sh + oy + cellHeight - 1) ~/ cellHeight == p.rows;
  final dw = (natural ? sw : p.columns * cellWidth - ox).toDouble();
  final dh = (natural ? sh : p.rows * cellHeight - oy).toDouble();
  if (dw <= 0 || dh <= 0) {
    return null;
  }
  final dx = (p.column * cellWidth + ox).toDouble();
  final dy = ((p.row - top) * cellHeight + oy).toDouble();
  final width = (columns * cellWidth).toDouble();
  final height = (rows * cellHeight).toDouble();
  final x0 = dx < 0 ? 0.0 : dx;
  final y0 = dy < 0 ? 0.0 : dy;
  final x1 = dx + dw > width ? width : dx + dw;
  final y1 = dy + dh > height ? height : dy + dh;
  if (x1 <= x0 || y1 <= y0) {
    return null;
  }
  final kx = sw / dw;
  final ky = sh / dh;
  final qsx = sx + (x0 - dx) * kx;
  final qsy = sy + (y0 - dy) * ky;
  final qsw = (x1 - x0) * kx;
  final qsh = (y1 - y0) * ky;
  return ImageQuad(qsx, qsy, qsw, qsh, x0, y0, x1 - x0, y1 - y0);
}

/// The z below which an image is drawn under the cells' backgrounds that are
/// not the default one (kitty's rule); from it up to 0 it is above the
/// backgrounds and below the text.
const underBackgrounds = -1073741824;
