// runWebApp's path through the widget in a real page: the app is shown on
// the emulator, a key reaches it, it quits and the terminal is taken out.
//
//   CHROME_EXECUTABLE=google-chrome-stable \
//       dart test -p chrome --compiler dart2wasm test/browser/run_web_app_test.dart
@TestOn('browser')
library;

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart' show SystemClock;
import 'package:twk_test/twk_test.dart' show waitUntil;
import 'package:twk_web/src/run.dart';
import 'package:twk_web/src/terminal/facade.dart';
import 'package:web/web.dart' as web;

void main() {
  test('shows the app on the widget, takes keys and quits', () async {
    final host = web.HTMLDivElement()
      ..style.width = '600px'
      ..style.height = '300px';
    web.document.body!.append(host);
    // ignore: unnecessary_lambdas, dart2wasm tears off no interop member
    addTearDown(() => host.remove());
    final facade = TwkTerminalFacade(host: host, clock: SystemClock());
    addTearDown(facade.dispose);
    AppBinding? binding;
    final ran = runOnFacade(
      facade,
      _App((b) => binding = b),
    );
    final emulator = facade.widget.emulator;
    await waitUntil(
      () => emulator.text.contains('hello from twk_web'),
      'the app shown',
    );
    expect(binding, isNotNull);
    expect(emulator.text, contains('typed: -'));
    // a key through the widget's own input path
    facade.widget.emulator.sendPaste('x');
    await waitUntil(
      () => emulator.text.contains('typed: x'),
      'the paste shown',
    );
    binding!.quit();
    await ran;
  });

  test('runWebApp fits the app to its element as it changes', () async {
    final host = web.HTMLDivElement()
      ..style.width = '800px'
      ..style.height = '400px';
    web.document.body!.append(host);
    // ignore: unnecessary_lambdas, dart2wasm tears off no interop member
    addTearDown(() => host.remove());
    final sizes = <int>[];
    AppBinding? binding;
    final ran = runWebApp(
      host,
      LayoutBuilder(
        builder: (context, constraints) {
          binding = AppBinding.of(context);
          sizes.add(constraints.maxWidth);
          return const Text('fitted');
        },
      ),
    );
    await waitUntil(() => sizes.isNotEmpty, 'the app laid out');
    expect(sizes.last, greaterThan(80), reason: 'the element, not 80x24');
    final wide = sizes.last;
    host.style.width = '400px';
    await waitUntil(() => sizes.last < wide, 'the app laid out again');
    binding!.quit();
    await ran;
  });

  test('runWebApp makes, fits and removes the terminal', () async {
    final host = web.HTMLDivElement()
      ..style.width = '400px'
      ..style.height = '200px';
    web.document.body!.append(host);
    // ignore: unnecessary_lambdas, dart2wasm tears off no interop member
    addTearDown(() => host.remove());
    AppBinding? binding;
    final ran = runWebApp(host, _App((b) => binding = b));
    await waitUntil(() => host.querySelector('canvas') != null, 'the canvas');
    await waitUntil(() => binding != null, 'the app built');
    expect(host.querySelector('canvas'), isNotNull);
    binding!.quit();
    await ran;
    expect(host.querySelector('canvas'), isNull);
  });
}

/// Hello, and the last paste, which it tells its [bound] binding about.
final class _App extends StatefulWidget {
  const _App(this.bound);

  final void Function(AppBinding binding) bound;

  @override
  State<_App> createState() => _AppState();
}

final class _AppState extends State<_App> {
  var _typed = '-';

  @override
  Widget build(BuildContext context) {
    widget.bound(AppBinding.of(context));
    return InputListener(
      onEvent: (event) {
        if (event is PasteEvent) {
          setState(() => _typed = event.text);
        }
        return false;
      },
      child: Column(
        children: [const Text('hello from twk_web'), Text('typed: $_typed')],
      ),
    );
  }
}
