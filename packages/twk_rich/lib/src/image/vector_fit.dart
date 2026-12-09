import 'bitmap.dart';
import 'scale.dart';
import 'vector_picture.dart';

/// The pixels a [renderer] takes where nothing says otherwise: its size in
/// its units, rounded up, at least 1 across and 1 down, at most
/// `VectorPicture.maxSide` across or down.
(int, int) vectorPixelSize(VectorRenderer renderer) {
  int side(double units) {
    final n = units.isFinite ? units.ceil() : 1;
    return n < 1 ? 1 : (n > VectorPicture.maxSide ? VectorPicture.maxSide : n);
  }

  return (side(renderer.width), side(renderer.height));
}

/// What [fit], made for the picture's pixel size ([vectorPixelSize]), takes
/// of [renderer], drawn on [width] × [height] pixels (those of the fit
/// where left out): drawn at the size it is shown at, not scaled.
Bitmap rasterVector(
  VectorRenderer renderer,
  CellFit fit, [
  int? width,
  int? height,
]) {
  final (pixelWidth, pixelHeight) = vectorPixelSize(renderer);
  final ux = renderer.width / pixelWidth;
  final uy = renderer.height / pixelHeight;
  return renderer.render(
    width ?? fit.width,
    height ?? fit.height,
    x: fit.cropX * ux,
    y: fit.cropY * uy,
    sourceWidth: fit.cropWidth * ux,
    sourceHeight: fit.cropHeight * uy,
  );
}
