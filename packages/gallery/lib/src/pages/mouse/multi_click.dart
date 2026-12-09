// The MultiClickScope page.
part of 'mouse.dart';

/// The MultiClickScope page's `interval` option.
const _multiClickInterval = ChoiceOption<int>(
  'interval',
  'interval',
  values: [300, 800],
  labels: ['300 ms', '800 ms'],
);

final _multiClickPage = GalleryPage(
  group: _group,
  title: 'MultiClickScope',
  options: const [
    _multiClickInterval,
  ],
  build: (context, o) => _ClickCounter(ms: o(_multiClickInterval)),
  code: (o) => _clickCounterCode(o(_multiClickInterval)),
);

/// A pad that counts the clicks that come within a scope's interval of
/// each other as single, double and triple ones.
final class _ClickCounter extends StatefulWidget {
  const _ClickCounter({required this.ms});

  final int ms;

  @override
  State<_ClickCounter> createState() => _ClickCounterState();
}

final class _ClickCounterState extends State<_ClickCounter> {
  var _multi = MultiClick();
  final _counts = [0, 0, 0];
  var _clicks = 0;
  var _serial = 0;

  @override
  Widget build(BuildContext context) => MultiClickScope(
    interval: Duration(milliseconds: widget.ms),
    child: Builder(
      builder: (context) {
        final theme = Theme.of(context);
        final interval = MultiClickScope.intervalOf(context);
        if (interval != _multi.interval) {
          _multi = MultiClick(interval: interval);
        }
        final clock = AppBinding.of(context).twkApp.clock;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 1,
          children: [
            Listener(
              onPointerDown: (event) {
                if (event.button == 0) {
                  setState(() {
                    _clicks = _multi.press(event, clock);
                    _counts[_clicks - 1]++;
                    _serial++;
                  });
                }
              },
              onPointerUp: (event) => _multi.release(clock),
              behavior: HitTestBehavior.opaque,
              child: SizedBox(
                width: _padW,
                height: _padH,
                child: Box(
                  border: Border.all(
                    type: BorderType.rounded,
                    style: theme.border,
                  ),
                  child: Box(
                    style: theme.surface,
                    child: Center(
                      child: Text(
                        _clicks == 0
                            ? 'click me again and again'
                            : const [
                                'click',
                                'double',
                                'triple',
                              ][_clicks - 1],
                        style: _clicks == 0 ? theme.muted : const Style(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            LitLine([
              ('single ', true),
              ('${_counts[0]}', false),
              (', double ', true),
              ('${_counts[1]}', false),
              (', triple ', true),
              ('${_counts[2]}', false),
            ], serial: _serial),
          ],
        );
      },
    ),
  );
}

String _clickCounterCode(int ms) => [
  'var _multi = MultiClick();',
  'final _counts = [0, 0, 0];',
  'var _clicks = 0;',
  '',
  '@override',
  'Widget build(BuildContext context) => MultiClickScope(',
  // the interval every click below it counts by
  '  interval: const Duration(milliseconds: $ms),',
  '  child: Builder(',
  '    builder: (context) {',
  '      final theme = Theme.of(context);',
  '      // the scope above says the interval; a counter has it from there',
  '      final interval = MultiClickScope.intervalOf(context);',
  '      if (interval != _multi.interval) {',
  '        _multi = MultiClick(interval: interval);',
  '      }',
  '      final clock = AppBinding.of(context).twkApp.clock;',
  '      return Column(',
  '        mainAxisSize: .min,',
  '        crossAxisAlignment: .start,',
  '        spacing: 1,',
  '        children: [',
  '          Listener(',
  '            onPointerDown: (event) {',
  '              if (event.button == 0) {',
  '                setState(() {',
  '                  _clicks = _multi.press(event, clock);',
  '                  _counts[_clicks - 1]++;',
  '                });',
  '              }',
  '            },',
  '            onPointerUp: (event) => _multi.release(clock),',
  '            behavior: .opaque,',
  '            child: SizedBox(',
  '              width: $_padW,',
  '              height: $_padH,',
  '              child: Box(',
  '                border: .all(type: .rounded, style: theme.border),',
  '                child: Box(',
  '                  style: theme.surface,',
  '                  child: Center(',
  '                    child: Text(',
  '                      _clicks == 0',
  "                          ? 'click me again and again'",
  "                          : const ['click', 'double', 'triple']",
  '                              [_clicks - 1],',
  '                      style: _clicks == 0 ? theme.muted : const Style(),',
  '                    ),',
  '                  ),',
  '                ),',
  '              ),',
  '            ),',
  '          ),',
  '          Text.rich([',
  "            Span('single ', theme.muted),",
  r"            Span('${_counts[0]}'),",
  "            Span(', double ', theme.muted),",
  r"            Span('${_counts[1]}'),",
  "            Span(', triple ', theme.muted),",
  r"            Span('${_counts[2]}'),",
  '          ]),',
  '        ],',
  '      );',
  '    },',
  '  ),',
  ');',
].join('\n');
