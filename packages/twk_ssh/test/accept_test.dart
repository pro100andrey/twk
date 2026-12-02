import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';
import 'package:twk_ssh/twk_ssh.dart';
import 'package:twk_test/twk_test.dart';

/// A listening socket that hands out the clients a test adds.
final class _Listener extends Stream<Socket> implements ServerSocket {
  _Listener(this.clients);

  final StreamController<Socket> clients;

  @override
  StreamSubscription<Socket> listen(
    void Function(Socket event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => clients.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  Future<ServerSocket> close() async => this;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A client that reset before it was accepted: its address is not there.
final class _Reset implements Socket {
  var destroyed = false;

  @override
  InternetAddress get remoteAddress =>
      throw const SocketException('Transport endpoint is not connected');

  @override
  void destroy() => destroyed = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('a client that fails to be accepted is destroyed, and the server '
      'goes on', () async {
    final clients = StreamController<Socket>();
    addTearDown(clients.close);
    final listener = _Listener(clients);
    final uncaught = <Object>[];
    final server = runZonedGuarded(
      () => SshServer.forSocket(
        listener,
        (_) => throw StateError('no'),
      ),
      (e, _) => uncaught.add(e),
    );
    final reset = _Reset();
    listener.clients
      ..add(reset)
      ..addError(const SocketException('accept failed'));
    await waitUntil(() => server!.acceptErrors == 2, 'both errors counted');
    expect(reset.destroyed, isTrue);
    expect(uncaught, isEmpty);
    await server!.close();
  });
}
