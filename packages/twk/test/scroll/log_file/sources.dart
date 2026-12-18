// Sources of a log file for tests: bytes in memory, read at once, and bytes
// that come only when the test lets them.
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:twk/twk.dart';

/// A file of [bytes], read at once.
class BytesSource implements LogFileSource {
  BytesSource(this.bytes);

  /// A file of the lines of [text].
  BytesSource.text(String text) : this(Uint8List.fromList(utf8.encode(text)));

  Uint8List bytes;
  var closed = false;
  var reads = 0;
  final _changes = StreamController<LogFileChange>.broadcast(sync: true);

  @override
  Stream<LogFileChange> get changes => _changes.stream;

  /// Appends the bytes of [text] to the file, and tells it grew.
  void append(String text) {
    bytes = Uint8List.fromList([...bytes, ...utf8.encode(text)]);
    _changes.add(LogFileChange.grown);
  }

  /// Makes the file the bytes of [text], and tells it started over.
  void replace(String text) {
    bytes = Uint8List.fromList(utf8.encode(text));
    _changes.add(LogFileChange.reset);
  }

  @override
  int get length => bytes.length;

  @override
  int? peekInto(Uint8List into, int offset) {
    if (closed) {
      throw StateError('read after close');
    }
    reads++;
    final n = max(0, min(into.length, bytes.length - offset));
    into.setRange(0, n, bytes, offset);
    return n;
  }

  @override
  Future<int> fetchInto(Uint8List into, int offset) async =>
      peekInto(into, offset)!;

  @override
  void close() => closed = true;
}

/// A file that answers no read at once: each is a fetch, which completes
/// when the test says.
final class SlowSource extends BytesSource {
  SlowSource(super.bytes);

  SlowSource.text(super.text) : super.text();

  /// The fetches waiting: complete one with [release].
  final waiting = <Completer<void>>[];

  @override
  int? peekInto(Uint8List into, int offset) => null;

  @override
  Future<int> fetchInto(Uint8List into, int offset) async {
    final gate = Completer<void>();
    waiting.add(gate);
    await gate.future;
    return super.peekInto(into, offset)!;
  }

  /// Completes the oldest fetch waiting.
  void release() => waiting.removeAt(0).complete();

  /// Fails the oldest fetch waiting with [error].
  void fail(Object error) => waiting.removeAt(0).completeError(error);
}

/// A file whose scan stops after [pause], at the slice it is at, until
/// [resume]; the reads of a window go on.
final class PausedSource extends BytesSource {
  PausedSource(super.bytes);

  PausedSource.text(super.text) : super.text();

  var _paused = false;
  final _resumed = Completer<void>();

  /// Makes the reads of the scan wait: a window is a smaller read.
  void pause() => _paused = true;

  /// Lets the scan go on.
  void resume() {
    _paused = false;
    _resumed.complete();
  }

  @override
  int? peekInto(Uint8List into, int offset) =>
      _paused && into.length >= 256 * 1024
      ? null
      : super.peekInto(into, offset);

  @override
  Future<int> fetchInto(Uint8List into, int offset) async {
    await _resumed.future;
    return super.peekInto(into, offset)!;
  }
}
