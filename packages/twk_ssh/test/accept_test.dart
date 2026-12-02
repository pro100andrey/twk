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
  _Reset({this.resets = true});

  /// Whether the address is gone; else the client is whole, and it is the
  /// server's accept that fails.
  final bool resets;
  var destroyed = false;

  @override
  bool setOption(SocketOption option, bool enabled) => true;

  @override
  InternetAddress get remoteAddress => resets
      ? throw const SocketException('Transport endpoint is not connected')
      : InternetAddress.loopbackIPv4;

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
    final reported = <Object>[];
    final server = runZonedGuarded(
      () => SshServer.forSocket(
        listener,
        (_) => throw StateError('no'),
        onError: (e, _) => reported.add(e),
      ),
      (e, _) => uncaught.add(e),
    );
    final reset = _Reset();
    final whole = _Reset(resets: false);
    listener.clients
      ..add(reset)
      ..add(whole)
      ..addError(const SocketException('accept failed'));
    await waitUntil(() => server!.acceptErrors == 3, 'both errors counted');
    expect(reset.destroyed, isTrue);
    expect(whole.destroyed, isTrue);
    expect(uncaught, isEmpty);
    expect(reported, [
      isA<SocketException>(),
      isA<StateError>(),
      isA<SocketException>(),
    ]);
    await server!.close();
  });
}
