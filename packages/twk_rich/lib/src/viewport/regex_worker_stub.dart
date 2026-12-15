import 'dart:typed_data';

/// What a worker answers a chunk with: the matches as `[item, pane, start,
/// length]` words, or an error.
typedef RegexReply = void Function(int id, Uint32List? matches, String? error);

/// There is no isolate here: see `regex_worker_io.dart`.
final class RegexWorker {
  /// Throws: there is no worker.
  RegexWorker.spawn(RegexReply _) {
    throw UnsupportedError('no isolates on this platform');
  }

  /// Whether workers can be started.
  static const supported = false;

  /// Completed: there is no worker.
  Future<void> get exited => Future<void>.value();

  /// Nothing.
  void setPattern(String pattern, {bool unicode = false}) {}

  /// Nothing.
  void send(int id, Int32List meta, Uint16List text) {}

  /// Nothing.
  void kill() {}
}
