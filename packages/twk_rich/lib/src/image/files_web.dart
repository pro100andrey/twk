/// Reading an image file where there are no files (the web): an
/// [UnsupportedError]; there `Image.memory` takes the bytes, fetched as
/// the page fetches them.
library;

import 'dart:typed_data';

/// Fails with an [UnsupportedError]: a browser reads no files.
Future<Uint8List> readImageFile(String path) => Future.error(
  UnsupportedError('no files to read $path from on the web'),
);

/// Fails with an [UnsupportedError]: a browser has no files to look at.
Future<({String path, int size, int modified})> statImageFile(String path) =>
    Future.error(UnsupportedError('no files to look at $path on the web'));
