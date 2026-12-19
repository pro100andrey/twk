/// The decoded images a renderer draws, kept as what the renderer draws
/// them from (a texture, a bitmap) in a cache bounded by bytes.
library;

import 'dart:async';

import 'package:twk_term/emulator.dart';

import '../model/image_settings.dart';
import '../model/screen_view.dart';
import 'image_layout.dart';

/// An image ready to draw.
final class CachedImage<T> {
  CachedImage._(this.handle, this.width, this.height);

  /// What the renderer made of it.
  final T handle;

  /// Pixels across.
  final int width;

  /// Pixels down.
  final int height;
}

final class _Entry<T> {
  _Entry(this.image);

  final KeptImage image;
  CachedImage<T>? ready;
  var failed = false;
  var dead = false;
  var bytes = 0;
  var frame = -1;
}

/// An image to draw and where.
final class DrawnImage<T> {
  /// [image] drawn as [quad] says.
  const DrawnImage(this.image, this.quad);

  /// What to draw.
  final CachedImage<T> image;

  /// Where.
  final ImageQuad quad;
}

/// The images of a frame that are ready, in the three layers z gives them.
final class ImageLayers<T> {
  /// Under the cells' backgrounds that are not the default one.
  final below = <DrawnImage<T>>[];

  /// Over those and under the text.
  final middle = <DrawnImage<T>>[];

  /// Over the text.
  final above = <DrawnImage<T>>[];

  /// Whether some placement is under the text, ready or not: then the cells
  /// are drawn in two passes around the images.
  var underText = false;
}

/// A cache of the images of an emulator's [ImageStore], by [KeptImage]:
/// decoded when first asked for, kept until the store lets the image go or
/// the byte budget makes room, the least recently drawn first.
///
/// The renderer makes a frame of [beginFrame], a [lookup] for each placement
/// shown, and [endFrame].
final class ImageTextureCache<T> {
  /// A cache over [settings], making a drawable of a decoded graphic with
  /// [realize], which takes it over (and [DecodedGraphic.dispose]s it when
  /// it no longer needs it); null where it cannot be drawn. [free] releases
  /// what [realize] made.
  ImageTextureCache({
    required this.settings,
    required this.realize,
    required this.free,
  });

  /// The decoder, budget and callback.
  final ImageSettings settings;

  /// Makes a drawable of a decoded graphic, or null.
  final T? Function(DecodedGraphic graphic) realize;

  /// Releases a drawable.
  // ignore: unsafe_variance, a field of a final class, read by it alone
  final void Function(T handle) free;

  // in least recently drawn first order: a drawn entry moves to the end
  final _entries = <int, _Entry<T>>{};
  var _bytes = 0;
  var _frame = 0;

  /// How many images are held, decoded, being decoded or refused.
  int get length => _entries.length;

  /// How many bytes of pixels the decoded ones are.
  int get bytes => _bytes;

  /// Whether [image] is held in any state.
  bool contains(KeptImage image) => _entries.containsKey(image.serial);

  /// Starts a frame.
  void beginFrame() => _frame++;

  /// The drawable of [image] for this frame, or null while it is being
  /// decoded (the first call starts that) or where it could not be.
  CachedImage<T>? lookup(KeptImage image) {
    var entry = _entries.remove(image.serial);
    if (entry == null) {
      final decoder = settings.decoder;
      if (decoder == null) {
        return null;
      }
      entry = _Entry<T>(image);
      _decode(entry, decoder);
    }
    _entries[image.serial] = entry;
    entry.frame = _frame;
    return entry.ready;
  }

  void _decode(_Entry<T> entry, ImageDecoder decoder) {
    final image = entry.image;
    final command = ImageCommand(
      protocol: image.protocol,
      payload: image.payload,
      params: image.params,
      row: 0,
      column: 0,
    );
    unawaited(
      decoder
          .decode(command)
          .then<void>(
            (graphic) => _decoded(entry, graphic),
            onError: (Object _) => _decoded(entry, null),
          ),
    );
  }

  void _decoded(_Entry<T> entry, DecodedGraphic? graphic) {
    if (graphic == null) {
      entry.failed = true;
      return;
    }
    if (entry.dead) {
      graphic.dispose();
      return;
    }
    final width = graphic.width;
    final height = graphic.height;
    final handle = realize(graphic);
    if (handle == null) {
      entry.failed = true;
      return;
    }
    entry
      ..ready = CachedImage<T>._(handle, width, height)
      ..bytes = width * height * 4;
    _bytes += entry.bytes;
    settings.onReady?.call();
  }

  /// Starts a frame and sorts the placements of [view] into layers, those
  /// whose image is decoded with the quad each is drawn as on a canvas of
  /// [columns] by [rows] cells of [cellWidth] by [cellHeight] pixels (the
  /// others start decoding, and are drawn when [ImageSettings.onReady] says
  /// so). The frame is ended with [endFrame].
  ImageLayers<T> layers(
    ScreenView view, {
    required int cellWidth,
    required int cellHeight,
    required int columns,
    required int rows,
  }) {
    beginFrame();
    final layers = ImageLayers<T>();
    for (final p in view.images) {
      if (p.z < 0) {
        layers.underText = true;
      }
      final image = lookup(p.image);
      if (image == null) {
        continue;
      }
      final q = layoutImage(
        p,
        imageWidth: image.width,
        imageHeight: image.height,
        cellWidth: cellWidth,
        cellHeight: cellHeight,
        columns: columns,
        rows: rows,
        top: view.imagesTop,
      );
      if (q == null) {
        continue;
      }
      (p.z < underBackgrounds
              ? layers.below
              : p.z < 0
              ? layers.middle
              : layers.above)
          .add(DrawnImage<T>(image, q));
    }
    return layers;
  }

  /// Ends a frame: drops the least recently drawn images past the budget.
  void endFrame() {
    if (_bytes <= settings.budgetBytes) {
      return;
    }
    final drop = <int>[];
    var bytes = _bytes;
    for (final e in _entries.entries) {
      if (bytes <= settings.budgetBytes) {
        break;
      }
      final entry = e.value;
      if (entry.ready != null && entry.frame != _frame) {
        drop.add(e.key);
        bytes -= entry.bytes;
      }
    }
    drop.forEach(_remove);
  }

  /// Drops every image the emulator no longer keeps: those not in [live].
  void retain(Iterable<KeptImage> live) {
    if (_entries.isEmpty) {
      return;
    }
    final keep = <int>{for (final image in live) image.serial};
    [
      for (final serial in _entries.keys)
        if (!keep.contains(serial)) serial,
    ].forEach(_remove);
  }

  void _remove(int serial) {
    final entry = _entries.remove(serial);
    if (entry == null) {
      return;
    }
    entry.dead = true;
    final ready = entry.ready;
    if (ready != null) {
      _bytes -= entry.bytes;
      free(ready.handle);
    }
  }

  /// Drops everything, as the context it was made in is gone or going.
  void dispose() {
    for (final serial in _entries.keys.toList()) {
      _remove(serial);
    }
  }
}
