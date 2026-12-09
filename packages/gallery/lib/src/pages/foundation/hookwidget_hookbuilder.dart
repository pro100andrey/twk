// The HookWidget, HookBuilder page.
part of 'foundation.dart';

/// The interval's period.
const _every1 = 1000;

/// The HookWidget, HookBuilder page's `keys` option.
const _hooksKeys = ChoiceOption<bool>(
  'keys',
  'effect keys',
  values: [true, false],
  labels: ['[count.value]', 'none given'],
);

final _hooks = GalleryPage(
  group: _group,
  title: 'HookWidget, HookBuilder',
  options: const [_hooksKeys],
  build: (context, o) => _Hooked(keyed: o(_hooksKeys)),
  code: (o) {
    final keyed = o(_hooksKeys);
    return [
      "import 'package:twk/hooks.dart';",
      "import 'package:twk/twk.dart';",
      '',
      'void main() => runApp(const Demo());',
      '',
      'final class Demo extends HookWidget {',
      '  const Demo({super.key});',
      '',
      '  @override',
      '  Widget build(BuildContext context) {',
      '    final shown = useState(true);',
      '    return Column(',
      '      mainAxisSize: .min,',
      '      crossAxisAlignment: .start,',
      '      spacing: 1,',
      '      children: [',
      '        Button(',
      "          shown.value ? 'Hide' : 'Show',",
      '          onPressed: () => shown.value = !shown.value,',
      '        ),',
      '        // its hooks are disposed as it leaves the tree',
      '        if (shown.value) HookBuilder(builder: _clock),',
      '      ],',
      '    );',
      '  }',
      '}',
      '',
      'Widget _clock(BuildContext context) {',
      '  // a value whose changes build again',
      '  final count = useState(0);',
      '  final seconds = useState(0);',
      '  // one more each second, until the widget is gone',
      '  useInterval(const Duration(seconds: 1), () => seconds.value++);',
      '  // a ref changes without a build',
      '  final started = useRef(0);',
      '  final stopped = useRef(0);',
      if (keyed)
        '  // runs again, the last run cleaned up, when the count changes'
      else
        '  // runs once, cleaned up as the widget goes',
      '  useEffect(() {',
      '    started.value++;',
      '    return () => stopped.value++;',
      '  }, ${keyed ? '[count.value]' : 'const []'});',
      '  return Column(',
      '    mainAxisSize: .min,',
      '    crossAxisAlignment: .start,',
      '    spacing: 1,',
      '    children: [',
      "      Button('Count', onPressed: () => count.value++),",
      r"      Text('useState: ${count.value}'),",
      r"      Text('useInterval: ${seconds.value} s'),",
      codeLine([
        "      Text('useEffect: ",
        r"started ${started.value}, stopped ${stopped.value}'),",
      ]),
      '    ],',
      '  );',
      '}',
    ].join('\n');
  },
);

/// The Code's Demo on the gallery's clock: Hide and Show, and the seconds
/// since the clock was shown, counted from the page's time as the interval
/// of the Code counts them.
final class _Hooked extends StatefulWidget {
  const _Hooked({required this.keyed});

  final bool keyed;

  @override
  State<_Hooked> createState() => _HookedState();
}

final class _HookedState extends TimedState<_Hooked> {
  bool get _shown => (kept['shown'] ?? true) as bool;

  void _toggle() => setState(() {
    kept
      ..['shown'] = !_shown
      ..['since'] = clockNow;
  });

  @override
  Widget buildTimed(BuildContext context) {
    final frozen = motion.frozen;
    final since = (kept['since'] ?? _born(kept, motion)) as int;
    final k = (now - since) ~/ _every1;
    final shown = _shown;
    if (shown && frozen) {
      wake(since + (k + 1) * _every1);
    }
    final keyed = widget.keyed;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 1,
      children: [
        Button(shown ? 'Hide' : 'Show', onPressed: _toggle),
        if (shown)
          TickerMode(
            enabled: !frozen,
            child: HookBuilder(
              builder: (context) {
                final count = useState(0);
                final seconds = useState(0);
                useInterval(
                  const Duration(seconds: 1),
                  () => seconds.value++,
                );
                final started = useRef(0);
                final stopped = useRef(0);
                useEffect(
                  () {
                    started.value++;
                    return () => stopped.value++;
                  },
                  keyed ? [count.value] : const [],
                );
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 1,
                  children: [
                    Button('Count', onPressed: () => count.value++),
                    Text('useState: ${count.value}'),
                    Text('useInterval: ${frozen ? k : seconds.value} s'),
                    Text(
                      'useEffect: started ${started.value}, '
                      'stopped ${stopped.value}',
                    ),
                  ],
                );
              },
            ),
          ),
      ],
    );
  }
}
