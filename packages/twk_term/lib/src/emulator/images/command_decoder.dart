import 'dart:typed_data';

import '../events.dart';
import 'decoded_image.dart';
import 'image_strings.dart';
import 'sixel_decoder.dart';

/// Inflates a zlib stream ([compressed]) holding [length] bytes, or `null`
/// where it holds another number or is not zlib. Past [length] it stops
/// reading: a few bytes may not become a gigabyte.
typedef Inflater = Future<Uint8List?> Function(
  Uint8List compressed,
  int length,
);

/// Decodes an image file (PNG, JPEG, GIF, WebP: [file]'s bytes), or `null`.
typedef FileDecoder = Future<DecodedGraphic?> Function(Uint8List file);

/// The [ImageDecoder] of the three protocols' strings, made of what a host
/// has: sixel and kitty's raw pixels (`f=24`, `f=32`) are decoded here, in
/// Dart; zlib (kitty's `o=z`) by [inflate] and the files (kitty's `f=100`,
/// iTerm2's) by [file], which a browser gives as `DecompressionStream` and
/// `createImageBitmap`. Without them those images are `null`.
///
/// Refused, as `null`: kitty chunks (`m=1`), media other than direct
/// (`t=d`: no files, no shared memory), a size past [maxPixels], and
/// a kitty action that carries no image (`a=p`, `a=d`, ...).
final class CommandImageDecoder implements ImageDecoder {
  /// A decoder over [inflate] and [file], with images of at most [maxPixels]
  /// pixels; [background] (`0xRRGGBB`) is what a sixel's undrawn pixels are
  /// where its `P2` asks for one.
  const CommandImageDecoder({
    this.inflate,
    this.file,
    this.background,
    this.maxPixels = defaultMaxImagePixels,
  });

  /// What inflates zlib, or `null`.
  final Inflater? inflate;

  /// What decodes image files, or `null`.
  final FileDecoder? file;

  /// The colour of undrawn sixel pixels, or `null` for transparent ones.
  final int? background;

  /// The most pixels an image may have.
  final int maxPixels;

  @override
  Future<DecodedGraphic?> decode(ImageCommand command) async {
    if (command.refused) {
      return null;
    }
    try {
      switch (command.protocol) {
        case ImageProtocol.sixel:
          return decodeSixel(
            command.payload,
            params: command.params,
            background: background,
            maxPixels: maxPixels,
          );
        case ImageProtocol.kitty:
          return await _kitty(command.payload);
        case ImageProtocol.iterm2:
          final f = ITerm2File.parse(command.payload);
          final bytes = f != null && f.inline ? f.data : null;
          return bytes == null || bytes.isEmpty
              ? null
              : await file?.call(bytes);
      }
    } on Object {
      // a decoder of the host's failing is an image it cannot show
      return null;
    }
  }

  Future<DecodedGraphic?> _kitty(Uint8List string) async {
    final g = KittyGraphics.parse(string);
    if (!_carriesImage(g)) {
      return null;
    }
    final format = g.number('f', 32);
    final o = g.keys['o'];
    if (o == null && format != 100) {
      return decodeKittyRaw(g, maxPixels: maxPixels);
    }
    final data = g.data;
    if (data == null || data.isEmpty) {
      return null;
    }
    if (format == 100) {
      return o == null ? file?.call(data) : null;
    }
    if (o != 'z') {
      return null;
    }
    final size = _rawSize(g, maxPixels);
    if (size == null) {
      return null;
    }
    final raw = await inflate?.call(data, size.length);
    if (raw == null || raw.length != size.length) {
      return null;
    }
    return _rgba(raw, size.width, size.height, format == 24 ? 3 : 4);
  }
}

/// Whether [g] is a transmission of one whole image by value: not another
/// action, a chunk (`m=1`) or a medium other than direct.
bool _carriesImage(KittyGraphics g) {
  final action = g.action;
  return (action == 't' || action == 'T' || action == 'q') &&
      g.number('m') != 1 &&
      (g.keys['t'] ?? 'd') == 'd';
}

({int width, int height, int length})? _rawSize(KittyGraphics g, int max) {
  final format = g.number('f', 32);
  final width = g.number('s');
  final height = g.number('v');
  if ((format != 24 && format != 32) ||
      width <= 0 ||
      height <= 0 ||
      width > max ~/ height) {
    return null;
  }
  return (
    width: width,
    height: height,
    length: width * height * (format == 24 ? 3 : 4),
  );
}

/// The image of a kitty command that sends raw pixels (`f=24` or `f=32`,
/// not compressed, direct, whole), decoded at once; `null` for any other
/// (which [CommandImageDecoder] decodes) and for one that is malformed.
RgbaImage? decodeKittyRaw(
  KittyGraphics g, {
  int maxPixels = defaultMaxImagePixels,
}) {
  if (!_carriesImage(g) || g.keys.containsKey('o')) {
    return null;
  }
  final size = _rawSize(g, maxPixels);
  final raw = size == null ? null : g.data;
  if (size == null || raw == null || raw.length != size.length) {
    return null;
  }
  return _rgba(raw, size.width, size.height, g.number('f', 32) == 24 ? 3 : 4);
}

RgbaImage _rgba(Uint8List raw, int width, int height, int bytesPer) {
  if (bytesPer == 4) {
    return RgbaImage(width, height, raw);
  }
  final rgba = Uint8List(width * height * 4);
  var s = 0;
  for (var o = 0; o < rgba.length; o += 4) {
    rgba[o] = raw[s];
    rgba[o + 1] = raw[s + 1];
    rgba[o + 2] = raw[s + 2];
    rgba[o + 3] = 255;
    s += 3;
  }
  return RgbaImage(width, height, rgba);
}
