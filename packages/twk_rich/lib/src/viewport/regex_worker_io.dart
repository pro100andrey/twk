import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

/// What a worker answers a chunk with: the matches as `[item, pane, start,
/// length]` words, or an error.
typedef RegexReply = void Function(int id, Uint32List? matches, String? error);

/// An isolate that scans the texts it is sent for a regular expression, a
/// chunk at a time, so that a pattern that never ends costs the isolate and
/// not the app: `kill` ends it at once.
///
/// It is started when made and told its pattern by [setPattern]; a chunk is
/// the texts of some panes ([send]), answered in order by the reply given
/// at the start. Its texts and its answers travel as
/// `TransferableTypedData`, moved and not copied.
final class RegexWorker {
  /// Starts a worker; `onReply` gets what it answers, in the isolate that
  /// calls this.
  RegexWorker.spawn(this._onReply) {
    // in the root zone: an app on a fake clock holds the microtasks of its
    // own, and the isolate is to be known (to be killed) as soon as it is made
    Zone.root.run(_start);
  }

  void _start() {
    _rx = ReceivePort()..listen(_onMessage);
    _exitRx = ReceivePort()
      ..listen((_) {
        _exitRx.close();
        if (!_exited.isCompleted) {
          _exited.complete();
        }
      });
    unawaited(
      Isolate.spawn(_main, _rx.sendPort, onExit: _exitRx.sendPort).then(
        (isolate) {
          _isolate = isolate;
          if (_killed) {
            isolate.kill(priority: Isolate.immediate);
          }
        },
        onError: (Object e) {
          _exitRx.close();
          _rx.close();
          if (!_exited.isCompleted) {
            _exited.complete();
          }
          if (!_killed) {
            _onReply(-1, null, '$e');
          }
        },
      ),
    );
  }

  /// Whether workers can be started.
  static const supported = true;

  final RegexReply _onReply;
  late final ReceivePort _rx;
  late final ReceivePort _exitRx;
  final _exited = Completer<void>();
  Isolate? _isolate;
  SendPort? _tx;
  final _pending = <List<Object>>[];
  var _killed = false;

  /// Completes when the isolate has ended.
  Future<void> get exited => _exited.future;

  /// Sets the expression of the chunks after it, compiled in unicode mode
  /// when [unicode] (a dot a character, not a code unit; `\p{L}`; and the
  /// stricter escapes of the mode).
  void setPattern(String pattern, {bool unicode = false}) =>
      _post(['p', pattern, unicode]);

  /// Sends the texts of a chunk: [meta] four words to a text, `[item, pane,
  /// offset, length]`, with the offset and the length in [text], which
  /// holds the texts one after the other. Both are moved: not to be used
  /// after.
  void send(int id, Int32List meta, Uint16List text) => _post([
    id,
    TransferableTypedData.fromList([meta]),
    TransferableTypedData.fromList([text]),
  ]);

  void _post(List<Object> message) {
    if (_killed) {
      return;
    }
    final tx = _tx;
    if (tx == null) {
      _pending.add(message);
    } else {
      tx.send(message);
    }
  }

  void _onMessage(Object? m) {
    if (_killed) {
      return;
    }
    if (m is SendPort) {
      _tx = m;
      for (final p in _pending) {
        m.send(p);
      }
      _pending.clear();
    } else if (m is List) {
      final id = m[0] as int;
      final body = m[1];
      if (body is TransferableTypedData) {
        _onReply(id, body.materialize().asUint32List(), null);
      } else {
        _onReply(id, null, body as String);
      }
    }
  }

  /// Ends the isolate at once, whatever it is doing, and lets go of its
  /// ports. What it had answered and the app had not read is dropped.
  void kill() {
    if (_killed) {
      return;
    }
    _killed = true;
    _pending.clear();
    _isolate?.kill(priority: Isolate.immediate);
    _rx.close();
  }
}

void _main(SendPort host) {
  final rx = ReceivePort();
  host.send(rx.sendPort);
  RegExp? regex;
  String? bad;
  rx.listen((m) {
    final message = m! as List;
    if (message[0] == 'p') {
      try {
        regex = RegExp(
          message[1] as String,
          multiLine: true,
          unicode: message[2] as bool,
        );
        bad = null;
      } on FormatException catch (e) {
        regex = null;
        bad = e.message;
      }
      return;
    }
    final id = message[0] as int;
    final re = regex;
    if (re == null) {
      host.send([id, bad ?? 'no pattern']);
      return;
    }
    final meta = (message[1] as TransferableTypedData)
        .materialize()
        .asInt32List();
    final text = (message[2] as TransferableTypedData)
        .materialize()
        .asUint16List();
    final out = <int>[];
    for (var i = 0; i + 3 < meta.length; i += 4) {
      final offset = meta[i + 2];
      final s = String.fromCharCodes(text, offset, offset + meta[i + 3]);
      for (final match in re.allMatches(s)) {
        if (match.end > match.start) {
          out
            ..add(meta[i])
            ..add(meta[i + 1])
            ..add(match.start)
            ..add(match.end - match.start);
        }
      }
    }
    host.send([
      id,
      TransferableTypedData.fromList([Uint32List.fromList(out)]),
    ]);
  });
}
