// The core's own D-Bus client and the desktop's notification service over
// it, against a bus of the test's own: a Unix socket in a temporary
// directory that authenticates, answers Hello, AddMatch and the
// notification service's calls, and emits its signals, as a session bus
// with KDE's or GNOME's service on it would. No desktop needed. Not on
// Windows, which has no session bus (desktopNotificationsReachable is
// false there) and no Unix user id to authenticate by.
@TestOn('linux || mac-os')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/src/platform/dbus.dart';
import 'package:twk_core/src/platform/desktop_dbus.dart';
import 'package:twk_core/src/platform/platform.dart'
    show
        desktopNotificationsAnswer,
        desktopNotificationsReachable,
        openDesktopNotifications;
import 'package:twk_core/src/terminal/terminal.dart'
    show openTerminalForDesktopTest;
import 'package:twk_core/twk_core.dart';
import 'package:twk_test/twk_test.dart' show waitFor, waitUntil;

import '../terminal/fake_link.dart';

enum _BusMode { normal, rejectAuth, dropAuth, hangHello, errorNotify }

/// A bus with a notification service on it, or without one where not
/// [service]: what it was asked, each call's member and values.
final class _Bus {
  _Bus._(
    this._server,
    this.address, {
    required this.service,
    required this.activatable,
    required this.markup,
    required this.mode,
  }) {
    _server.listen(_accept);
  }

  /// A bus with a notification service running where [service], one it
  /// can start where [activatable], that takes markup where [markup].
  static Future<_Bus> start({
    bool service = true,
    bool activatable = false,
    bool markup = false,
    _BusMode mode = _BusMode.normal,
  }) async {
    final dir = Directory.systemTemp.createTempSync('twk_dbus');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/bus';
    final server = await ServerSocket.bind(
      InternetAddress(path, type: InternetAddressType.unix),
      0,
    );
    final bus = _Bus._(
      server,
      'unix:path=$path',
      service: service,
      activatable: activatable,
      markup: markup,
      mode: mode,
    );
    addTearDown(bus.close);
    return bus;
  }

  final ServerSocket _server;
  final String address;
  final bool service;
  final bool activatable;
  final bool markup;
  final _BusMode mode;
  final calls = <(String, List<Object?>)>[];

  /// Whether a notification shown is clicked at once, the signal sent
  /// with the reply.
  var clickOnNotify = false;

  /// Clicks of other apps' notifications, by the service's ids, sent as a
  /// Notify comes in, before its reply, then the click of the one it shows.
  List<int> othersClickedBeforeReply = const [];
  final _clients = <Socket>[];
  var _serial = 0;
  var _shown = 0;

  List<List<Object?>> get notified => [
    for (final (m, v) in calls)
      if (m == 'Notify') v,
  ];

  void _accept(Socket s) {
    _clients.add(s);
    if (mode == _BusMode.dropAuth) {
      s.destroy();
      return;
    }
    var authenticated = false;
    final pending = BytesBuilder();
    s.listen((bytes) {
      pending.add(bytes);
      if (!authenticated) {
        final text = latin1.decode(pending.toBytes());
        if (text.contains('BEGIN\r\n')) {
          authenticated = true;
          final rest = pending.toBytes().sublist(
            text.indexOf('BEGIN\r\n') + 7,
          );
          pending
            ..clear()
            ..add(rest);
        } else if (text.contains('AUTH EXTERNAL ') && text.endsWith('\r\n')) {
          if (mode == _BusMode.rejectAuth) {
            s.add(ascii.encode('REJECTED EXTERNAL\r\n'));
            return;
          }
          s.add(ascii.encode('OK 0123456789abcdef\r\n'));
          return;
        } else {
          return;
        }
      }
      while (true) {
        final all = pending.toBytes();
        final n = DbusMessage.lengthOf(all);
        if (n == null || all.length < n) {
          return;
        }
        pending
          ..clear()
          ..add(all.sublist(n));
        _handle(s, DbusMessage.decode(Uint8List.sublistView(all, 0, n)));
      }
    });
  }

  void _reply(
    Socket s,
    DbusMessage call, [
    String sig = '',
    List<Object> v = const [],
  ]) => s.add(
    DbusMessage.encode(
      type: 2,
      serial: ++_serial,
      replySerial: call.serial,
      signature: sig,
      values: v,
    ),
  );

  void _handle(Socket s, DbusMessage m) {
    calls.add((m.member ?? '', m.values));
    switch (m.member) {
      case 'Hello':
        if (mode == _BusMode.hangHello) {
          return;
        }
        _reply(s, m, 's', [':1.7']);
      case 'AddMatch':
        _reply(s, m);
      case 'NameHasOwner':
        _reply(s, m, 'b', [service]);
      case 'ListActivatableNames':
        _reply(s, m, 'as', [
          [
            'org.freedesktop.DBus',
            if (activatable) 'org.freedesktop.Notifications',
          ],
        ]);
      case 'GetCapabilities' when service || activatable:
        _reply(s, m, 'as', [
          ['body', 'actions', if (markup) 'body-markup'],
        ]);
      case 'Notify':
        if (mode == _BusMode.errorNotify) {
          s.add(
            DbusMessage.encode(
              type: 3,
              serial: ++_serial,
              replySerial: m.serial,
              errorName: 'org.freedesktop.Notifications.Failed',
              signature: 's',
              values: ['boom'],
            ),
          );
          return;
        }
        final replaces = m.values[1]! as int;
        final shown = replaces == 0 ? ++_shown : replaces;
        if (othersClickedBeforeReply.isNotEmpty) {
          for (final other in othersClickedBeforeReply) {
            signal('ActionInvoked', 'us', [other, 'default']);
          }
          signal('ActionInvoked', 'us', [shown, 'default']);
        }
        _reply(s, m, 'u', [shown]);
        if (clickOnNotify) {
          signal('ActionInvoked', 'us', [shown, 'default']);
        }
      case 'CloseNotification':
        _reply(s, m);
        signal('NotificationClosed', 'uu', [m.values[0]! as int, 3]);
      default:
        s.add(
          DbusMessage.encode(
            type: 3,
            serial: ++_serial,
            replySerial: m.serial,
            errorName: 'org.freedesktop.DBus.Error.ServiceUnknown',
            signature: 's',
            values: ['no ${m.member}'],
          ),
        );
    }
  }

  /// The service emits [member] with [values] of [signature].
  void signal(String member, String signature, List<Object> values) {
    for (final c in _clients) {
      c.add(
        DbusMessage.encode(
          type: 4,
          serial: ++_serial,
          path: '/org/freedesktop/Notifications',
          interface: 'org.freedesktop.Notifications',
          member: member,
          signature: signature,
          values: values,
        ),
      );
    }
  }

  Future<void> close() async {
    for (final c in _clients) {
      c.destroy();
    }
    await _server.close();
  }
}

void main() {
  test('a message written is read back: a header, and a body of a string, '
      'numbers, an array of strings, a dict of variants', () {
    final bytes = DbusMessage.encode(
      type: 1,
      serial: 9,
      path: '/org/freedesktop/Notifications',
      interface: 'org.freedesktop.Notifications',
      member: 'Notify',
      destination: 'org.freedesktop.Notifications',
      signature: 'susssasa{sv}i',
      values: [
        'tm',
        0,
        'dialog-information',
        'Тесты',
        'ok 🧪',
        ['default', 'Show'],
        <Object, Object>{
          'urgency': (signature: 'y', value: 2),
          'x-label': (signature: 's', value: 'v'),
        },
        -1,
      ],
    );
    expect(DbusMessage.lengthOf(bytes), bytes.length);
    final m = DbusMessage.decode(bytes);
    expect(m.type, 1);
    expect(m.serial, 9);
    expect(m.member, 'Notify');
    expect(m.destination, 'org.freedesktop.Notifications');
    expect(m.values, [
      'tm',
      0,
      'dialog-information',
      'Тесты',
      'ok 🧪',
      ['default', 'Show'],
      {'urgency': 2, 'x-label': 'v'},
      -1,
    ]);
  });

  test('a notification as Notify, the app named where it names none; one '
      'of the same id replaces it; closed by id', () async {
    final bus = await _Bus.start();
    final desktop = (await openDbusNotifications(bus.address, appName: 'tm'))!;
    addTearDown(desktop.close);
    desktop
      ..notify(
        const DesktopNotification(
          'Build',
          body: 'done',
          urgency: NotificationUrgency.critical,
          icon: 'dialog-information',
        ),
        id: 'b',
        report: false,
      )
      ..notify(
        const DesktopNotification('Build', body: 'again', appName: 'ci'),
        id: 'b',
        report: false,
      )
      ..closeNotification('b');
    await waitUntil(
      () => bus.calls.any((c) => c.$1 == 'CloseNotification'),
      'closed',
    );
    final [first, second] = bus.notified;
    expect(first, [
      'tm',
      0,
      'dialog-information',
      'Build',
      'done',
      <Object?>[],
      {'urgency': 2},
      -1,
    ]);
    expect(second[0], 'ci');
    expect(second[1], 1, reason: 'replaces the first');
    expect(
      bus.calls.lastWhere((c) => c.$1 == 'CloseNotification').$2,
      [1],
    );
  });

  test('a click is told for one that asked for it, once; one that comes '
      'with the reply that shows it too', () async {
    final bus = await _Bus.start();
    final desktop = (await openDbusNotifications(bus.address, appName: 'tm'))!;
    addTearDown(desktop.close);
    final clicks = <String>[];
    desktop.activated.listen(clicks.add);
    // the bus clicks it as it answers: the reply and the signal in one
    // read
    bus.clickOnNotify = true;
    desktop.notify(const DesktopNotification('a'), id: 'a', report: true);
    await waitUntil(() => clicks.isNotEmpty, 'the click');
    expect(clicks, ['a']);
  });

  test('a click is told for one that asked for it, once', () async {
    final bus = await _Bus.start();
    final desktop = (await openDbusNotifications(bus.address, appName: 'tm'))!;
    addTearDown(desktop.close);
    final clicks = <String>[];
    desktop.activated.listen(clicks.add);
    desktop
      ..notify(const DesktopNotification('a'), id: 'a', report: true)
      ..notify(const DesktopNotification('b'), id: 'b', report: false);
    await waitUntil(() => bus.notified.length == 2, 'both shown');
    expect(bus.notified[0][5], ['default', 'Show']);
    bus
      ..signal('ActionInvoked', 'us', [1, 'default'])
      ..signal('ActionInvoked', 'us', [1, 'default'])
      ..signal('ActionInvoked', 'us', [2, 'default']);
    await waitUntil(() => clicks.isNotEmpty, 'the click');
    // a call after the signals: the bus sends them before its reply
    desktop.notify(const DesktopNotification('c'), id: 'c', report: false);
    await waitUntil(() => bus.notified.length == 3, 'a later one shown');
    expect(clicks, ['a']);
  });

  test("a click that comes before its notification's reply is told after "
      "however many of other apps' came while it was waited for", () async {
    final bus = await _Bus.start();
    final desktop = (await openDbusNotifications(bus.address, appName: 'tm'))!;
    addTearDown(desktop.close);
    final clicks = <String>[];
    desktop.activated.listen(clicks.add);
    bus.othersClickedBeforeReply = [for (var i = 1000; i < 1100; i++) i];
    desktop.notify(const DesktopNotification('a'), id: 'a', report: true);
    await waitUntil(() => clicks.isNotEmpty, 'the click');
    expect(clicks, ['a']);
  });

  test("another app's click, while no notification is being shown, is not "
      'kept for a later one of the same id', () async {
    final bus = await _Bus.start();
    final desktop = (await openDbusNotifications(bus.address, appName: 'tm'))!;
    addTearDown(desktop.close);
    final clicks = <String>[];
    desktop.activated.listen(clicks.add);
    // the id the service gives the first notification below, clicked
    // before it is asked for: another app's
    bus.signal('ActionInvoked', 'us', [1, 'default']);
    desktop.notify(const DesktopNotification('a'), id: 'a', report: true);
    await waitUntil(() => bus.notified.length == 1, 'shown');
    desktop.notify(const DesktopNotification('b'), id: 'b', report: false);
    await waitUntil(() => bus.notified.length == 2, 'a later one shown');
    expect(clicks, isEmpty);
  });

  test('close is done once, however often asked; nothing is shown once it '
      'was asked', () async {
    final bus = await _Bus.start();
    final desktop = (await openDbusNotifications(bus.address, appName: 'tm'))!
      ..notify(const DesktopNotification('a'), id: 'a', report: false);
    final first = desktop.close();
    desktop.notify(const DesktopNotification('b'), id: 'b', report: false);
    expect(identical(desktop.close(), first), isTrue);
    await first;
    expect(bus.notified, hasLength(1), reason: 'the one asked before');
  });

  test('the text cleaned as for a terminal: no control characters, no '
      'notification of none; the body escaped where the service takes '
      'markup', () async {
    for (final markup in [false, true]) {
      final bus = await _Bus.start(markup: markup);
      final desktop = (await openDbusNotifications(
        bus.address,
        appName: 'tm',
      ))!;
      addTearDown(desktop.close);
      desktop
        ..notify(const DesktopNotification(' \t'), id: 'x', report: false)
        ..notify(
          const DesktopNotification('a\x00b\x1b', body: '1 < 2 & <b>x</b>'),
          id: 'y',
          report: false,
        );
      await waitUntil(() => bus.notified.isNotEmpty, 'shown');
      final [shown] = bus.notified;
      expect(shown[3], 'ab');
      expect(
        shown[4],
        markup ? '1 &lt; 2 &amp; &lt;b&gt;x&lt;/b&gt;' : '1 < 2 & <b>x</b>',
        reason: 'markup $markup',
      );
    }
  });

  test("a close told of the id's last one but one leaves the last one to "
      'be closed', () async {
    final bus = await _Bus.start();
    final desktop = (await openDbusNotifications(bus.address, appName: 'tm'))!;
    addTearDown(desktop.close);
    desktop.notify(const DesktopNotification('a'), id: 'a', report: false);
    await waitUntil(() => bus.notified.length == 1, 'the first shown');
    // the first expires as the second is asked for
    desktop.notify(const DesktopNotification('a2'), id: 'a', report: false);
    bus.signal('NotificationClosed', 'uu', [1, 1]);
    await waitUntil(() => bus.notified.length == 2, 'the second shown');
    desktop.closeNotification('a');
    await waitUntil(
      () => bus.calls.any((c) => c.$1 == 'CloseNotification'),
      'the second closed',
    );
  });

  test('a service the bus can start is taken without starting it', () async {
    final bus = await _Bus.start(service: false, activatable: true);
    final desktop = await openDbusNotifications(bus.address, appName: 'tm');
    expect(desktop, isNotNull);
    expect(bus.calls.map((c) => c.$1), isNot(contains('GetCapabilities')));
    await desktop!.close();
  });

  test('none without a notification service, nor where the bus is not '
      'there', () async {
    final bus = await _Bus.start(service: false);
    expect(await openDbusNotifications(bus.address, appName: 'tm'), isNull);
    expect(
      await openDbusNotifications(
        'unix:path=${Directory.systemTemp.path}/twk-no-bus-$pid',
        appName: 'tm',
      ),
      isNull,
    );
    expect(
      await openDbusNotifications('tcp:host=localhost,port=1', appName: 'tm'),
      isNull,
      reason: 'only Unix sockets',
    );
  });

  test('reachable by the environment alone: a Unix session bus, not over '
      'ssh', () {
    const bus = 'unix:path=/run/user/1000/bus';
    expect(
      desktopNotificationsReachable({'DBUS_SESSION_BUS_ADDRESS': bus}),
      isTrue,
    );
    for (final env in [
      <String, String>{},
      {'DBUS_SESSION_BUS_ADDRESS': ''},
      {'DBUS_SESSION_BUS_ADDRESS': 'tcp:host=localhost,port=1'},
      {'DBUS_SESSION_BUS_ADDRESS': bus, 'SSH_TTY': '/dev/pts/3'},
      {'DBUS_SESSION_BUS_ADDRESS': bus, 'SSH_CONNECTION': '1 2 3 4'},
    ]) {
      expect(desktopNotificationsReachable(env), isFalse, reason: '$env');
    }
  });

  test("none for a remote session, whose bus is not the user's desktop's, "
      'or without a session bus', () async {
    final bus = await _Bus.start();
    final remote = {
      'DBUS_SESSION_BUS_ADDRESS': bus.address,
      'SSH_CONNECTION': '10.0.0.1 22 10.0.0.2 41000',
    };
    expect(await openDesktopNotifications(remote), isNull);
    expect(await openDesktopNotifications(const {}), isNull);
    final local = await waitFor(
      openDesktopNotifications({'DBUS_SESSION_BUS_ADDRESS': bus.address}),
      'the local one',
    );
    expect(local, isNotNull);
    await local!.close();
  });

  test('skips malformed %-escape and unreachable entry, falling back to next '
      'unix address', () async {
    final bus = await _Bus.start();
    final combined =
        'unix:path=%ZZ;'
        'unix:path=${Directory.systemTemp.path}/twk-no-bus-$pid;'
        '${bus.address}';
    final connection = await waitFor(
      DbusConnection.connect(combined),
      'fallback connect',
    );
    expect(connection, isNotNull);
    await connection!.close();
  });

  test('returns null cleanly on immediate disconnect, auth reject, and Hello '
      'timeout; propagates DbusError on failed call', () async {
    final drop = await _Bus.start(mode: _BusMode.dropAuth);
    expect(await DbusConnection.connect(drop.address), isNull);

    final reject = await _Bus.start(mode: _BusMode.rejectAuth);
    expect(await DbusConnection.connect(reject.address), isNull);

    final hang = await _Bus.start(mode: _BusMode.hangHello);
    expect(
      await DbusConnection.connect(
        hang.address,
        within: const Duration(milliseconds: 50),
      ),
      isNull,
    );

    final error = await _Bus.start(mode: _BusMode.errorNotify);
    final connection = (await DbusConnection.connect(error.address))!;
    addTearDown(connection.close);
    await expectLater(
      connection.call(
        destination: 'org.freedesktop.Notifications',
        path: '/org/freedesktop/Notifications',
        interface: 'org.freedesktop.Notifications',
        member: 'Notify',
      ),
      throwsA(
        isA<DbusError>()
            .having(
              (e) => e.name,
              'name',
              'org.freedesktop.Notifications.Failed',
            )
            .having((e) => e.message, 'message', 'boom'),
      ),
    );
  });

  test('rejects non-little-endian, oversized, truncated, and unclosed wire '
      'messages with FormatException', () {
    final bigEndian = Uint8List.fromList([0x42, ...List.filled(15, 0)]);
    expect(() => DbusMessage.lengthOf(bigEndian), throwsFormatException);
    expect(() => DbusMessage.decode(bigEndian), throwsFormatException);

    final oversized = Uint8List(16);
    oversized[0] = 0x6C;
    ByteData.sublistView(oversized)
        .setUint32(4, DbusMessage.maxLength + 1, Endian.little);
    expect(() => DbusMessage.lengthOf(oversized), throwsFormatException);

    expect(
      () => DbusMessage.decode(Uint8List.fromList([0x6C, 1, 0, 1])),
      throwsFormatException,
    );

    final valid = DbusMessage.encode(
      type: 1,
      serial: 1,
      signature: 's',
      values: ['hello'],
    );
    expect(
      () =>
          DbusMessage.decode(Uint8List.sublistView(valid, 0, valid.length - 2)),
      throwsFormatException,
    );

    // Unclosed struct signature in body variant: encode valid `(s)` then
    // replace `)` (0x29) with `(` (0x28) in the wire bytes.
    final unclosedSig = DbusMessage.encode(
      type: 1,
      serial: 2,
      signature: 'v',
      values: [
        (signature: '(s)', value: ['a']),
      ],
    );
    final closeIdx = unclosedSig.indexOf(0x29);
    expect(closeIdx, isNonNegative);
    unclosedSig[closeIdx] = 0x28;
    expect(() => DbusMessage.decode(unclosedSig), throwsFormatException);
  });

  test('desktopNotificationsAnswer reflects service availability', () async {
    final up = await _Bus.start();
    final down = await _Bus.start(service: false);
    expect(
      await desktopNotificationsAnswer({
        'DBUS_SESSION_BUS_ADDRESS': up.address,
      }),
      isTrue,
    );
    expect(
      await desktopNotificationsAnswer({
        'DBUS_SESSION_BUS_ADDRESS': down.address,
      }),
      isFalse,
    );
  });

  group('Terminal with D-Bus', () {
    Future<(Terminal, FakeLink)> openedTerm(
      String busAddress,
    ) async {
      final link = FakeLink(
        environment: {
          'TERM': 'xterm-256color',
          'DBUS_SESSION_BUS_ADDRESS': busAddress,
        },
      )..type('\x1b[?1004;1\$y\x1b[?62;22c');
      const opts = TerminalOptions(probeTimeout: Duration(seconds: 5));
      final term = await openTerminalForDesktopTest(link, opts);
      addTearDown(term.close);
      return (term, link);
    }

    test('closeNotification before notify does not open D-Bus; notify and '
        'closeNotification send calls and forward click activations', () async {
      final bus = await _Bus.start()
        ..clickOnNotify = true;
      final (term, _) = await openedTerm(bus.address);
      final events = <InputEvent>[];
      final sub = term.events.listen(events.add);

      term.closeNotification('missing');
      await pumpEventQueue();
      expect(bus.calls, isEmpty);

      expect(
        term.notify(
          const DesktopNotification('Build', id: 'b'),
          reportActivation: true,
        ),
        'b',
      );
      await waitUntil(() => bus.notified.length == 1, 'Notify sent');
      await waitUntil(
        () => events.whereType<NotificationActivated>().isNotEmpty,
        'click received',
      );
      expect(events.whereType<NotificationActivated>(), [
        const NotificationActivated('b'),
      ]);

      term.closeNotification('b');
      await waitUntil(
        () => bus.calls.any((c) => c.$1 == 'CloseNotification'),
        'CloseNotification sent',
      );
      await sub.cancel();
    });

    test('falls back to BEL when unfocused and D-Bus service is absent; close '
        'while connecting does not hang or throw', () async {
      final down = await _Bus.start(service: false);
      final (term, link) = await openedTerm(down.address);
      link.type('\x1b[O');
      await pumpEventQueue();
      final before = link.text.length;
      term.notify(const DesktopNotification('Build'));
      await waitUntil(
        () => link.text.substring(before).contains('\x07'),
        'bell fallback',
      );

      final hang = await _Bus.start(mode: _BusMode.hangHello);
      final (term2, _) = await openedTerm(hang.address);
      term2.notify(const DesktopNotification('Race'));
      await waitFor(term2.close(), 'close completes cleanly');
    });
  });
}
