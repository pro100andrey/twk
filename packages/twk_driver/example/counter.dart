// The app example/main.dart drives: `up` counts, the button "Save" saves,
// `q` quits.
import 'package:twk/twk.dart';

Future<void> main() => runApp(const Counter());

/// A count the `up` key raises and a button that counts saves.
final class Counter extends StatefulWidget {
  /// A counter.
  const Counter({super.key});

  @override
  State<Counter> createState() => _CounterState();
}

final class _CounterState extends State<Counter> {
  var _count = 0;
  var _saved = 0;

  @override
  Widget build(BuildContext context) => KeyBindings(
    {
      'up': () => setState(() => _count++),
      'q': () => AppBinding.of(context).quit(),
    },
    child: Column(
      children: [
        Text('Count: $_count'),
        Text('Saved: $_saved'),
        Button('Save', onPressed: () => setState(() => _saved++)),
      ],
    ),
  );
}
