// Tests whose end disposables_test.dart checks from outside: run by
// `dart test` in a process of their own.
import 'dart:async';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_test/twk_test.dart';

/// Makes a controller, and disposes it unless [leak].
final class Owner extends StatefulWidget {
  const Owner({required this.leak, super.key});

  final bool leak;

  @override
  State<Owner> createState() => _OwnerState();
}

final class _OwnerState extends State<Owner> {
  final controller = ScrollController();
  final text = TextEditingController();

  @override
  void dispose() {
    if (!widget.leak) {
      controller.dispose();
    }
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Text('x');
}

void main() {
  testTwk('a controller left undisposed', (t) async {
    await t.pumpWidget(const Owner(leak: true));
  });

  testTwk(
    'a controller left undisposed, tracking off',
    trackDisposables: false,
    (t) async {
      await t.pumpWidget(const Owner(leak: true));
    },
  );

  testTwk('every controller disposed', (t) async {
    await t.pumpWidget(const Owner(leak: false));
  });

  testTwk('disposed by a tear-down', (t) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await t.pumpWidget(const Owner(leak: false));
  });

  testTwk('a test that fails', (t) async {
    await t.pumpWidget(const Owner(leak: true));
    fail('its own');
  });

  group('a group whose tearDown disposes', () {
    late ScrollController controller;
    tearDown(() => controller.dispose());

    testTwk('disposed by the group tearDown', (t) async {
      controller = ScrollController();
      await t.pumpWidget(const Owner(leak: false));
    });
  });

  testTwk(
    'a test that times out',
    timeout: const Timeout(Duration(milliseconds: 200)),
    (t) async {
      await t.pumpWidget(const Owner(leak: true));
      await Completer<void>().future;
    },
  );

  timerTests();
  overflowTests();
}

/// Starts a periodic timer, and cancels it unless [leak].
final class Ticker extends StatefulWidget {
  const Ticker({required this.leak, super.key});

  final bool leak;

  @override
  State<Ticker> createState() => _TickerState();
}

final class _TickerState extends State<Ticker> {
  late final Timer timer;

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 1), (_) {});
  }

  @override
  void dispose() {
    if (!widget.leak) {
      timer.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Text('x');
}

void timerTests() {
  testTwk('a timer left running', (t) async {
    await t.pumpWidget(const Ticker(leak: true));
  });

  testTwk('a timer left running, checking off', failOnPendingTimers: false, (
    t,
  ) async {
    await t.pumpWidget(const Ticker(leak: true));
  });

  testTwk('the timer cancelled', (t) async {
    await t.pumpWidget(const Ticker(leak: false));
  });

  testTwk('a plain app', (t) async {
    await t.pumpWidget(const Text('x'));
  });
}

void overflowTests() {
  // a row of six cells on a screen of four
  const row = Row(children: [Text('ab'), Text('cd'), Text('ef')]);

  testTwk('a row overflowed', (t) async {
    await t.pumpWidget(row, size: (4, 1));
  });

  testTwk('a row overflowed, checking off', failOnOverflow: false, (t) async {
    await t.pumpWidget(row, size: (4, 1));
  });

  testTwk('a row overflowed on purpose', (t) async {
    await t.pumpWidget(
      const Row(
        overflowIntended: true,
        children: [Text('ab'), Text('cd'), Text('ef')],
      ),
      size: (4, 1),
    );
  });

  testTwk('a row that fits', (t) async {
    await t.pumpWidget(row, size: (6, 1));
  });
}
