/// The browser's image decoders: files (PNG, JPEG, GIF, WebP) by
/// `createImageBitmap`, which the browser decodes with no code of ours and
/// often in hardware, and zlib (kitty's `o=z`) by `DecompressionStream`.
/// Sixel and kitty's raw pixels are Dart's, in `package:twk_term`.
library;

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:twk_term/emulator.dart';
import 'package:web/web.dart' as web;

/// A decoded image the browser holds as an `ImageBitmap`, which a renderer
/// draws or uploads as a texture without its pixels coming to Dart.
final class BitmapGraphic implements DecodedGraphic {
  /// A graphic over [bitmap], which it owns and [dispose] closes.
  BitmapGraphic(this.bitmap) : width = bitmap.width, height = bitmap.height;

  /// The browser's bitmap; no use after [dispose].
  final web.ImageBitmap bitmap;

  @override
  final int width;

  @override
  final int height;

  @override
  void dispose() => bitmap.close();

  @override
  String toString() => 'BitmapGraphic($width x $height)';
}

/// The decoder of a browser page: sixel and raw kitty pixels in Dart,
/// zlib by [inflateZlib] and files by [decodeImageFile], images of at most
/// [maxPixels] pixels.
CommandImageDecoder browserImageDecoder({
  int maxPixels = defaultMaxImagePixels,
  int? background,
}) => CommandImageDecoder(
  inflate: inflateZlib,
  file: (file) => decodeImageFile(file, maxPixels: maxPixels),
  maxPixels: maxPixels,
  background: background,
);

/// The image file [file] holds (any format the browser decodes), or `null`
/// where it is none or has more than [maxPixels] pixels.
Future<DecodedGraphic?> decodeImageFile(
  Uint8List file, {
  int maxPixels = defaultMaxImagePixels,
}) async {
  final blob = web.Blob(<JSAny>[file.toJS].toJS);
  final web.ImageBitmap bitmap;
  try {
    bitmap = await web.window.createImageBitmap(blob).toDart;
  } on Object {
    return null;
  }
  if (bitmap.width * bitmap.height > maxPixels) {
    bitmap.close();
    return null;
  }
  return BitmapGraphic(bitmap);
}

/// The zlib stream [compressed] inflated, when it holds exactly [length]
/// bytes; `null` when it holds another number (reading stops past
/// [length]: a few bytes may not become a gigabyte) or is not zlib.
Future<Uint8List?> inflateZlib(Uint8List compressed, int length) async {
  final stream = web.DecompressionStream('deflate');
  final reader =
      web.Blob(<JSAny>[compressed.toJS].toJS)
              .stream()
              .pipeThrough(
                web.ReadableWritablePair(
                  readable: stream.readable,
                  writable: stream.writable,
                ),
              )
              .getReader()
          as web.ReadableStreamDefaultReader;
  final out = Uint8List(length);
  var at = 0;
  try {
    while (true) {
      final r = await reader.read().toDart;
      if (r.done) {
        return at == length ? out : null;
      }
      final chunk = (r.value! as JSUint8Array).toDart;
      if (at + chunk.length > length) {
        await reader.cancel().toDart;
        return null;
      }
      out.setRange(at, at + chunk.length, chunk);
      at += chunk.length;
    }
  } on Object {
    return null;
  }
}
