/// Where the bytes of a log file come from, for a `LogController` that
/// reads it by windows: [LogFileSource].
///
/// @docImport 'log_view.dart';
library;

import 'dart:async';
import 'dart:typed_data';

// Examples can assume:
// import 'dart:async';
// import 'dart:math';
// import 'dart:typed_data';

/// What happened to a file that is followed ([LogFileSource.changes]).
enum LogFileChange {
  /// Bytes were appended: [LogFileSource.length] is more than it was.
  grown,

  /// The file started over: it was cut shorter than it was read to, or it
  /// was replaced by another at the same path (a rotation). What was read of
  /// it before is of another file; the lines start from its first again.
  reset,
}

/// A file of bytes read at offsets, without holding it: the port a
/// [LogController] over a file ([LogController.fromSource]) reads through.
/// `dart:io`'s adapter answers every read at once; a source that can read
/// only asynchronously (a browser's `Blob.slice`) answers a [peekInto] with
/// null and fills a [fetchInto], and the controller shows the lines it has
/// fetched.
///
/// A source of a file as it is when it is given: its [length] is read as
/// the controller needs it, and a source whose file changes under it is
/// read as the file is, the controller told by [changes].
///
/// A source of one's own, over a byte list, for a log that is not a file:
///
/// ```dart
/// final class BytesSource implements LogFileSource {
///   BytesSource(this._bytes);
///
///   final Uint8List _bytes;
///
///   @override
///   int get length => _bytes.length;
///
///   @override
///   Stream<LogFileChange> get changes => const Stream.empty();
///
///   @override
///   int? peekInto(Uint8List into, int offset) {
///     final n = min(into.length, _bytes.length - offset);
///     into.setRange(0, n, _bytes, offset);
///     return n;
///   }
///
///   @override
///   Future<int> fetchInto(Uint8List into, int offset) async =>
///       peekInto(into, offset)!;
///
///   @override
///   void close() {}
/// }
/// ```
abstract interface class LogFileSource {
  /// The bytes of the file.
  int get length;

  /// Tells when the file grew or started over, for a controller that shows a
  /// file as it is written ([LogController.fromSource]); one that never
  /// changes gives an empty stream. A broadcast stream, listened to once for
  /// the life of the controller.
  Stream<LogFileChange> get changes;

  /// Copies the bytes at [offset] into [into], as many as it holds or the
  /// file has left, and returns how many (0 at or past the end); null when
  /// they are not at hand, to be had with [fetchInto].
  int? peekInto(Uint8List into, int offset);

  /// As [peekInto], once the bytes are at hand: the number of bytes
  /// copied. [into] is not touched by anyone else until it completes.
  Future<int> fetchInto(Uint8List into, int offset);

  /// Lets go of the file; nothing is read after it.
  void close();
}
