/// Reading an image file on the VM; the web's is `files_web.dart`.
library;

import 'dart:io' show File;
import 'dart:typed_data';

/// The bytes of the file at [path], read without blocking the app.
Future<Uint8List> readImageFile(String path) => File(path).readAsBytes();

/// Where the file at [path] really is (links followed) and what it was
/// when looked at: its size and the time it was changed, in microseconds
/// since the epoch. The same file as before, unchanged, has the same.
Future<({String path, int size, int modified})> statImageFile(
  String path,
) async {
  final real = await File(path).resolveSymbolicLinks();
  // ignore: avoid_slow_async_io, not blocking the app is the point
  final stat = await File(real).stat();
  return (
    path: real,
    size: stat.size,
    modified: stat.modified.microsecondsSinceEpoch,
  );
}
