/// What a renderer needs to draw the emulator's images.
library;

import 'package:twk_term/emulator.dart' show ImageDecoder;

/// What a renderer draws images with and how: shared by the port's
/// adapters, set by the host.
final class ImageSettings {
  /// The decoder of the images the emulator keeps, or null for none drawn.
  ImageDecoder? decoder;

  /// The most bytes of decoded pixels (4 for each) the renderer keeps; the
  /// least recently drawn go first. Images drawn in the frame in hand are
  /// kept past it.
  int budgetBytes = defaultImageBudget;

  /// Called when an image has been decoded, so that the host draws a frame:
  /// the placement exists before its pixels do.
  void Function()? onReady;
}

/// The default of [ImageSettings.budgetBytes]: 256 MB.
const int defaultImageBudget = 256 << 20;
