// A twk_web app where there is no page: a Terminal over a TwkLink to a
// TwkPort on twk_term's emulator (test/fake_twk.dart; runWebApp's widget has
// a DOM, which node has not), runApp over it until the app was shown, which
// the port tells as it is written, then quit. What tool/web_check.dart
// compiles for the web and runs, handing it its bound (main's one argument,
// in milliseconds): it prints a line per part, then `done` unless the bound
// passed first, which it says with what the app showed, or the link kept a
// listener or the terminal was left on the alternate screen.

// a browser has no stdout: print is its console
// ignore_for_file: avoid_print

import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart' show Terminal;
import 'package:twk_web/twk_web.dart';

import '../fake_twk.dart';

const _shown = 'hello from twk_web';

Future<void> main(List<String> args) async {
  // tool/web_check.dart's, which waits for the run a while longer
  final bound = Duration(milliseconds: int.parse(args.single));
  final twk = FakeTwk();
  AppBinding? binding;
  // quit once the port has what the app showed, as it writes it
  twk.written.add((_, _) {
    if (twk.text.toString().contains(_shown)) {
      binding?.quit();
    }
  });
  final terminal = await Terminal.overLink(TwkLink(twk));
  final ran = runApp(_App((b) => binding = b), terminal: terminal);
  try {
    await ran.timeout(
      bound,
      onTimeout: () => throw StateError(
        'after ${bound.inMilliseconds} ms the app showed: ${twk.text}',
      ),
    );
  } finally {
    twk.written.clear();
  }
  final screen = twk.text.toString().contains('\x1b[?1049l');
  print('app: shown, then quit');
  print('twk: ${twk.listeners} listeners left');
  print('screen: ${screen ? 'left' : 'not left'}');
  if (twk.listeners > 0 || !screen) {
    throw StateError('the app left the terminal as it should not');
  }
  print('done');
}

/// [_shown], which tells [bound] its binding.
final class _App extends StatelessWidget {
  const _App(this.bound);

  final void Function(AppBinding binding) bound;

  @override
  Widget build(BuildContext context) {
    bound(AppBinding.of(context));
    return const Text(_shown);
  }
}
