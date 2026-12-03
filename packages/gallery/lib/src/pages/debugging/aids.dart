// The app the debugging aids are shown over, on a terminal of its own,
// and the page of an aid (_aidsPage): FrameOverlay and Repaint rainbow.
part of 'debugging.dart';

// ============================================================ the debug aids

// The app both pages run, the Code's Sync: a spinner stepping each 80 ms,
// a bar a step each 300 ms, a sparkline a sample each second; space
// pauses the copy, the spinner then gone. Its terminal is the stage, 56
// by 14 where there is room. The binding's aids act on the whole app, the
// gallery's too, so the pages draw them over the Sync as twk does: what
// each frame repaints and lays out, and what the frame overlay counts,
// worked out frame by frame from what runs of the Code's app showed.

const _aw = 56;

const _ah = 14;

const _spinMs = 80;

const _copyMs = 300;

const _sampleMs = 1000;

const _loads = <double>[3, 5, 4, 6, 8, 7, 5, 6, 9, 7, 4, 5];

const _barX = 6;

const _barW = 16;

/// PipelineOwner's tints: twelve hues round the colour wheel; how much of
/// one a repaint's cells take, and an outline's.
const _tints = [
  0xff0000, 0xff8000, 0xffff00, 0x80ff00, 0x00ff00, 0x00ff80, //
  0x00ffff, 0x0080ff, 0x0000ff, 0x8000ff, 0xff00ff, 0xff0080,
];

const double _rainbow = 0x50 / 255;

const double _outline = 0xa0 / 255;

/// RenderFrameOverlay: 31 columns, a header, the columns' names, a row a
/// number, the last frame's ending at column 21, the median at 29.
const _panelW = 31;

const _panelH = 12;

const _metrics = [
  'build µs',
  'layout µs',
  'paint µs',
  'present µs',
  'bytes',
  'cells written',
  'cells compared',
  'rows scrolled',
  'repaints',
  'rebuilds',
];

/// FrameOverlay.refreshGap.
const _refreshGap = 250;

/// The binding's console, rows tall, and RenderKeyHint's commands.
const _consoleRows = 10;

const _commands = [
  ('o', 'overlay'),
  ('r', 'rainbow'),
  ('c', 'console'),
  ('l', 'relayout'),
  ('f', 'level'),
  ('y', 'copy'),
  ('s', 'save'),
  ('h', 'reload'),
  ('H', 'restart'),
  ('ctrl+g', 'to the app'),
];

/// A rectangle: x, y, w, h.
typedef _Rect = (int, int, int, int);

/// What a frame of each kind measured, in the order of [_metrics], in runs
/// of the Code's app at 56 × 14 (a frame's cells compared: [w], [h] the
/// terminal's); the times vary from frame to frame around these.
List<int> _measured(String kind, int w, int h) => switch (kind) {
  'first' => [117, 92, 121, 17, 140, 32, w * h, 0, 4, 13],
  'spin' => [24, 1, 9, 8, 6, 1, 1, 0, 1, 0],
  'copy' => [58, 1, 7, 9, 14, 1, 16, 0, 1, 6],
  'sample' => [51, 1, 8, 14, 59, 14, 16, 0, 1, 6],
  'pause' => [40, 6, 15, 10, 22, 9, w, 0, 1, 6],
  'hint' => [21, 3, 14, 12, 150, 51, w, 0, 1, 0],
  _ => [30, 2, 40, 14, 60, 40, w * 2, 0, 1, 0],
};

/// A frame's numbers of [kinds] together, the times jittered by the
/// frame's [serial].
List<int> _numbers(List<String> kinds, int serial, int w, int h) {
  final parts = [for (final k in kinds) _measured(k, w, h)];
  final out = [...parts[0]];
  for (final q in parts.skip(1)) {
    out[0] = math.max(out[0], q[0]) + 6;
    out[1] = math.max(out[1], q[1]);
    out[2] += q[2];
    out[3] = math.max(out[3], q[3]) + 3;
    for (var i = 4; i < 9; i++) {
      out[i] += q[i];
    }
    out[9] = math.max(out[9], q[9]);
  }
  for (var i = 0; i < 4; i++) {
    final r = math.sin(serial * 12.9898 + i * 78.233) * 43758.5453;
    out[i] = (out[i] * (0.8 + 0.4 * (r - r.floorToDouble()))).round();
  }
  return out;
}

/// The render objects of the app at [w] × [h] that a frame lays out: all
/// of them at first, the first row's when the copy pauses or goes on.
List<_Rect> _laidOut(String kind, int w, int h, {required bool paused}) {
  final column = (1, 1, w - 2, h - 2);
  final row1 = (1, 1, w - 2, 1);
  final first = paused
      ? const [(1, 1, 6, 1)]
      : const [(1, 1, 1, 1), (3, 1, 7, 1)];
  if (kind == 'pause') {
    return [column, row1, ...first];
  }
  return [
    (0, 0, w, h),
    (0, 0, w, h),
    column,
    row1,
    ...first,
    (1, 3, w - 2, 1),
    (1, 3, 4, 1),
    (_barX, 3, _barW, 1),
    (_barX, 3, _barW, 1),
    (1, 5, w - 2, 1),
    (1, 5, 4, 1),
    (_barX, 5, _barW, 1),
    (_barX, 5, _barW, 1),
  ];
}

/// The panels' rectangles in the app's terminal.
_Rect _panelRect(int w, int h) => (
  math.max(0, w - _panelW),
  0,
  math.min(w, _panelW),
  math.min(h, _panelH),
);

_Rect _consoleRect(int w, int h) => (
  0,
  math.max(0, h - _consoleRows),
  w,
  math.min(h, _consoleRows),
);

_Rect _hintRect(int w, int h) => (0, h - 1, w, 1);

/// A cell of the app's terminal: the tint it was last repainted with, the
/// outline's and how many outlines it took since.
final class _Cell {
  var r = -1;
  var o = -1;
  var n = 0;
}

/// What the frame overlay shows: the frames written in the last second,
/// the last frame's numbers and the median of those counted.
typedef _Display = (int fps, List<int>? last, List<int>? median);

/// The app and the binding's debug aids, from when the app started (u =
/// 0) to [u], frame by frame: what each cell's background was last
/// painted with (a repaint's tint, an outline's), and what the frame
/// overlay counted and shows.
final class _AidsApp {
  _AidsApp(this.aids);

  var u = -1;
  var paused = false;
  var done = 0;
  final Map<String, bool> aids;
  var console = false;
  var prefix = false;
  final List<_Cell> cells = [for (var i = 0; i < _aw * _ah; i++) _Cell()];
  var rainbowAt = 0;
  var relayoutAt = 0;
  int? outlinedIn;
  // the overlay: its frames, those written, when it last showed new
  // numbers, whether it counted one since, the refresh that waits, the
  // frame that paints it, what it shows, and how many frames ran
  var meter = <List<int>>[];
  var written = <int>[];
  int? shown;
  var stale = false;
  int? due;
  int? panelAt;
  _Display? display;
  var panel = false;
  List<int>? last;
  var serial = 0;

  bool aid(String k) => aids[k] ?? false;

  /// Paints [rect] of the app's cells anew, tinted when the rainbow is on,
  /// then outlines in it the objects [laid] out since.
  void paint(_Rect rect, List<_Rect> laid, int w, int h) {
    final (x0, y0, rw, rh) = rect;
    final x1 = math.min(w, x0 + rw);
    final y1 = math.min(h, y0 + rh);
    final r = aid('rainbow') ? rainbowAt : -1;
    if (aid('rainbow')) {
      rainbowAt = (rainbowAt + 1) % _tints.length;
    }
    for (var y = y0; y < y1; y++) {
      for (var x = math.max(0, x0); x < x1; x++) {
        cells[y * _aw + x]
          ..r = r
          ..o = -1
          ..n = 0;
      }
    }
    if (!aid('relayout') || laid.isEmpty) {
      return;
    }
    if (outlinedIn != serial) {
      outlinedIn = serial;
      relayoutAt = (relayoutAt + 5) % _tints.length;
    }
    void mark(int x, int y) {
      if (x < x0 || x >= x1 || y < y0 || y >= y1) {
        return;
      }
      cells[y * _aw + x]
        ..o = relayoutAt
        ..n += 1;
    }

    for (final (ox, oy, ow, oh) in laid) {
      for (var x = ox; x < ox + ow; x++) {
        mark(x, oy);
        if (oh > 1) {
          mark(x, oy + oh - 1);
        }
      }
      for (var y = oy + 1; y < oy + oh - 1; y++) {
        if (ow <= 2) {
          for (var x = ox; x < ox + ow; x++) {
            mark(x, y);
          }
        } else {
          mark(ox, y);
          mark(ox + ow - 1, y);
        }
      }
    }
  }

  /// The frame overlay shows the numbers counted until [at]
  /// (FrameOverlay.refresh), and paints them in the frame after.
  void refresh(int at, int now) {
    shown = at;
    stale = false;
    written = [
      for (final x in written)
        if (x > at - 1000) x,
    ];
    final k = meter.length;
    display = (
      written.length,
      k > 0 ? meter[k - 1] : null,
      k > 0
          ? [
              for (var i = 0; i < _metrics.length; i++)
                ([for (final m in meter) m[i]]..sort())[k >> 1],
            ]
          : null,
    );
    panelAt = now;
  }

  /// What the overlay does after a frame at [now]
  /// (FrameOverlay._schedule): new numbers now, or when 250 ms have gone
  /// since the last ones; once more a second after the last frame written.
  void schedule(int now) {
    final s = shown;
    if (stale) {
      if (s == null || now - s >= _refreshGap) {
        refresh(now, now + 17);
        due = null;
      } else {
        due = s + _refreshGap;
      }
      return;
    }
    final last = written.isEmpty ? null : written.last;
    due = last == null || s == null || s >= last + 1000 ? null : last + 1000;
  }

  /// A frame at [e] of the app's [kinds] of work (none for one that paints
  /// the binding's panels alone): [root] repaints all of it, else each of
  /// [rects] on its own; [laid], what it laid out.
  void frame(
    int e,
    int w,
    int h, {
    bool root = false,
    List<_Rect> laid = const [],
    List<String> kinds = const [],
    List<_Rect> rects = const [],
    List<_Rect> laidRects = const [],
    bool laidPanel = false,
  }) {
    serial++;
    final at = panelAt;
    final repaintPanel = at != null && at <= e;
    if (repaintPanel) {
      panelAt = null;
    }
    // what repaints, the outermost first: the root covers everything
    if (root) {
      paint((0, 0, w, h), laid, w, h);
    } else {
      if (repaintPanel && panel) {
        paint(
          _panelRect(w, h),
          laidPanel ? [_panelRect(w, h)] : const [],
          w,
          h,
        );
      }
      for (final rect in rects) {
        paint(rect, laidRects, w, h);
      }
    }
    if (kinds.isEmpty) {
      if (panel && repaintPanel) {
        schedule(e);
      }
      return;
    }
    final nums = _numbers(kinds, serial, w, h);
    last = nums;
    if (!panel) {
      return;
    }
    if (repaintPanel) {
      // the panel showed new numbers in it: not counted
      written.add(e);
      schedule(e);
      return;
    }
    meter.add(nums);
    if (meter.length > 128) {
      meter.removeAt(0);
    }
    stale = true;
    written.add(e);
    schedule(e);
  }

  /// Turns the overlay on or off in a frame at [e]: shown, it is laid out
  /// and painted on its own, the last frame's numbers in it; hidden, what
  /// was under it repaints, the root here. With [root] the frame repaints
  /// everything anyway.
  void setOverlay(bool on, int e, int w, int h, {required bool root}) {
    aids['overlay'] = on;
    if (on == panel) {
      if (root) {
        frame(e, w, h, root: true);
      }
      return;
    }
    panel = on;
    meter = [];
    written = [];
    shown = null;
    stale = false;
    due = null;
    display = null;
    panelAt = null;
    if (on) {
      final l = last;
      if (l != null) {
        meter.add(l);
      }
      refresh(e, e);
      if (root) {
        frame(e, w, h, root: true, laid: [_panelRect(w, h)]);
      } else {
        frame(e, w, h, laidPanel: true);
      }
    } else {
      frame(e, w, h, root: true);
    }
  }

  /// Turns aid [k] on or off at [e]: the rainbow and the relayout
  /// highlight repaint everything, the latter outlining nothing laid out
  /// before.
  void setAid(String k, bool on, int e, int w, int h, {required bool root}) {
    if (k == 'overlay') {
      setOverlay(on, e, w, h, root: root);
      return;
    }
    aids[k] = on;
    frame(e, w, h, root: true);
  }

  /// Runs the app on to [to]: the steps of its timers, the overlay's
  /// refreshes, in order of time.
  void advance(int to, int w, int h) {
    if (u < 0) {
      // the first frame lays out and paints everything; the overlay, on
      // from the start, shows its numbers in the frame after
      u = 0;
      frame(
        0,
        w,
        h,
        root: true,
        laid: _laidOut('first', w, h, paused: false),
        kinds: const ['first'],
      );
      if (aid('overlay')) {
        aids['overlay'] = false;
        setOverlay(true, 0, w, h, root: false);
      }
    }
    int next(int period, int from) => (from ~/ period + 1) * period;
    const never = 1 << 62;
    for (;;) {
      final from = u;
      final spin = paused ? never : next(_spinMs, from);
      final copy = next(_copyMs, from);
      final sample = next(_sampleMs, from);
      final e = [
        spin,
        copy,
        sample,
        due ?? never,
        panelAt ?? never,
      ].reduce(math.min);
      if (e > to) {
        break;
      }
      u = e;
      if (due == e) {
        due = null;
        refresh(e, e);
      }
      final kinds = <String>[];
      final rects = <_Rect>[];
      if (spin == e) {
        kinds.add('spin');
        rects.add((1, 1, 1, 1));
      }
      if (copy == e && !paused) {
        done = (done + 1) % 101;
        kinds.add('copy');
        rects.add((_barX, 3, _barW, 1));
      }
      if (sample == e) {
        kinds.add('sample');
        rects.add((_barX, 5, _barW, 1));
      }
      frame(e, w, h, kinds: kinds, rects: rects);
    }
    u = math.max(u, to);
  }

  /// When it next changes, from [u]: its timers, the overlay's refresh.
  int nextAt() => [
    (u ~/ _copyMs + 1) * _copyMs,
    (u ~/ _sampleMs + 1) * _sampleMs,
    ?due,
    ?panelAt,
    if (!paused) (u ~/ _spinMs + 1) * _spinMs,
  ].reduce(math.min);
}

/// The aids' switches by key.
const Map<String, SwitchOption> _aidsByKey = {
  'overlay': _overlayAid,
  'rainbow': _rainbowAid,
  'relayout': _relayoutAid,
};

/// The frame overlay's switch.
const _overlayAid = SwitchOption('overlay', 'overlay', initial: true);

/// The repaint rainbow's switch.
const _rainbowAid = SwitchOption('rainbow', 'rainbow', initial: true);

/// The relayout highlight's switch.
const _relayoutAid = SwitchOption('relayout', 'relayout highlight');

/// A page of the app with the debug aids its [aids] (their switches) turn
/// on.
GalleryPage _aidsPage(String title, List<SwitchOption> aids) => GalleryPage(
  group: _group,
  title: title,
  options: aids,
  build: (context, o) => _Aids(
    aids: {for (final aid in aids) aid.key: o(aid)},
  ),
  code: (o) => _syncCode(o, title),
  codeInTerminalColors: true,
);

/// The Code of the pages: the app, the debug aids on as an app turns
/// them on.
String _syncCode(Options o, String title) {
  final overlay = title == 'FrameOverlay';
  final on = overlay
      ? [if (o(_overlayAid)) 'overlay']
      : [if (o(_rainbowAid)) 'rainbow', if (o(_relayoutAid)) 'relayout'];
  final how = overlay
      ? [
          '    // the debug keys, Ctrl+G then o showing and hiding the frame',
          '    // overlay',
        ]
      : [
          codeLine([
            '    // the debug keys, Ctrl+G then r ',
            'turning the rainbow on and off,',
          ]),
          '    // and l the relayout highlight',
        ];
  return [
    "import 'dart:async';",
    '',
    "import 'package:twk/twk.dart';",
    '',
    if (on.isNotEmpty)
      '// TWK_DEBUG=${on.join(',')} turns '
          '${on.length > 1 ? 'them' : 'it'} on in any app as well'
    else
      '// TWK_DEBUG=keys gives any app the debug keys as well',
    'void main() => runApp(const Sync());',
    '',
    codeLine([
      '/// A small app whose parts change at rates of their own: ',
      'the spinner each',
    ]),
    '/// 80 ms, the bar each 300 ms, the sparkline each second. Space pauses',
    '/// the copy.',
    'final class Sync extends StatefulWidget {',
    '  const Sync({super.key});',
    '',
    '  @override',
    '  State<Sync> createState() => _SyncState();',
    '}',
    '',
    'final class _SyncState extends State<Sync> {',
    codeLine([
      '  static const _loads = <double>[',
      "${_loads.map((v) => v.round()).join(', ')}];",
    ]),
    '',
    '  var _done = 0;',
    '  var _samples = 0;',
    '  var _paused = false;',
    '  late final Timer _copy;',
    '  late final Timer _sample;',
    '',
    '  @override',
    '  void initState() {',
    '    super.initState();',
    ...how,
    if (on.isNotEmpty) ...[
      '    AppBinding.of(context).debug',
      '      ..keys = true',
      for (var i = 0; i < on.length; i++)
        '      ..${on[i]} = true${i == on.length - 1 ? ';' : ''}',
    ] else
      '    AppBinding.of(context).debug.keys = true;',
    codeLine([
      '    _copy = Timer.periodic(',
      'const Duration(milliseconds: $_copyMs), (_) {',
    ]),
    '      if (!_paused) {',
    '        setState(() => _done = (_done + 1) % 101);',
    '      }',
    '    });',
    '    _sample = Timer.periodic(',
    '      const Duration(seconds: 1),',
    '      (_) => setState(() => _samples++),',
    '    );',
    '  }',
    '',
    '  @override',
    '  void dispose() {',
    '    _copy.cancel();',
    '    _sample.cancel();',
    '    super.dispose();',
    '  }',
    '',
    '  @override',
    '  Widget build(BuildContext context) {',
    '    final theme = Theme.of(context);',
    '    return KeyBindings(',
    "      {'space': () => setState(() => _paused = !_paused)},",
    "      hints: const {'space': 'pause'},",
    '      child: Padding(',
    '        padding: const .all(1),',
    '        child: Column(',
    '          crossAxisAlignment: .start,',
    '          spacing: 1,',
    '          children: [',
    '            Row(',
    '              spacing: 1,',
    '              children: [',
    '                if (!_paused) const Spinner(),',
    "                Text(_paused ? 'paused' : 'syncing'),",
    '              ],',
    '            ),',
    '            Row(',
    '              spacing: 1,',
    '              children: [',
    "                Text('copy', style: theme.muted),",
    codeLine([
      '                SizedBox(width: $_barW, ',
      'child: ProgressBar(value: _done / 100)),',
    ]),
    '              ],',
    '            ),',
    '            Row(',
    '              spacing: 1,',
    '              children: [',
    "                Text('load', style: theme.muted),",
    '                SizedBox(',
    '                  width: $_barW,',
    '                  child: Sparkline(',
    '                    data: [',
    '                      for (var i = 0; i < $_barW; i++)',
    '                        _loads[(_samples + i) % _loads.length],',
    '                    ],',
    '                    style: theme.info,',
    '                  ),',
    '                ),',
    '              ],',
    '            ),',
    '          ],',
    '        ),',
    '      ),',
    '    );',
    '  }',
    '}',
  ].join('\n');
}

/// The name of [key] as the debug keys read it: `ctrl+g`, `space`, `o`.
String _keyName(KeyEvent key) => [
  if (key.ctrl) 'ctrl',
  if (key.alt) 'alt',
  switch (key) {
    KeyEvent(code: KeyCode.char, char: ' ') => 'space',
    KeyEvent(code: KeyCode.char, :final char) =>
      key.ctrl ? char.toLowerCase() : char,
    KeyEvent(:final code) => code.name.toLowerCase(),
  },
].join('+');

/// The Code's Sync with the binding's debug aids drawn over it, the
/// switches [aids] on or off; Tab to it, then its keys and the debug keys
/// (Ctrl+G and a command).
final class _Aids extends StatefulWidget {
  const _Aids({required this.aids});

  final Map<String, bool> aids;

  @override
  State<_Aids> createState() => _AidsState();
}

final class _AidsState extends TimedState<_Aids> {
  final _node = FocusNode(debugLabel: 'the app');

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  /// The app of the page, run on to [ms] in a terminal [w] × [h].
  (_AidsApp, int) _appAt(int ms, int w, int h) {
    final app =
        (kept['app'] ??= () {
              kept['born'] = motion.frozen ? 0 : ms;
              return _AidsApp(Map.of(widget.aids));
            }())
            as _AidsApp;
    final u = math.max(0, ms - (kept['born']! as int));
    app.advance(u, w, h);
    // an option set: the aid turned on or off now, as the key does
    for (final MapEntry(:key, :value) in widget.aids.entries) {
      if (value != app.aid(key)) {
        app.setAid(key, value, u, w, h, root: false);
      }
    }
    return (app, u);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event.kind == KeyKind.release) {
      return KeyEventResult.ignored;
    }
    final (w, h) = (kept['w'] as int? ?? _aw, kept['h'] as int? ?? _ah);
    final (app, u) = _appAt(clockNow, w, h);
    final name = _keyName(event);
    var took = true;
    if (app.prefix) {
      // the command after Ctrl+G, in the frame the line of the commands
      // goes in, which repaints what was under it; any other key is
      // dropped
      app.prefix = false;
      final aid = const {'o': 'overlay', 'r': 'rainbow', 'l': 'relayout'}[name];
      if (aid != null) {
        app.setAid(aid, !app.aid(aid), u, w, h, root: true);
        if (widget.aids.containsKey(aid)) {
          PageControl.of(
            context,
          ).setOption(_aidsByKey[aid]!, app.aid(aid));
        }
      } else if (name == 'c') {
        app
          ..console = !app.console
          ..frame(
            u,
            w,
            h,
            root: true,
            laid: app.console ? [_consoleRect(w, h)] : const [],
          );
      } else {
        app.frame(u, w, h, root: true);
      }
    } else if (app.console &&
        const [
          'up',
          'down',
          'pageup',
          'pagedown',
          'end',
          'escape',
        ].contains(name)) {
      // the console's keys; with nothing logged, Escape closes it
      if (name == 'escape') {
        app
          ..console = false
          ..frame(u, w, h, root: true);
      }
    } else {
      // space and Ctrl+G: the app's KeyBindings and the binding's
      took = false;
    }
    if (app.prefix) {
      _node.holdKeys();
    } else {
      _node.releaseKeys();
    }
    if (took) {
      setState(() {});
    }
    return took ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  /// Ctrl+G: the binding waits for a command, the line of them shown.
  void _prefix() {
    final (w, h) = (kept['w'] as int? ?? _aw, kept['h'] as int? ?? _ah);
    final (app, u) = _appAt(clockNow, w, h);
    setState(() {
      app
        ..prefix = true
        ..frame(
          u,
          w,
          h,
          kinds: const ['hint'],
          rects: [_hintRect(w, h)],
          laidRects: [_hintRect(w, h)],
        );
    });
    _node.holdKeys();
  }

  /// Space: the Code's KeyBindings pause the copy or go on with it.
  void _pause() {
    final (w, h) = (kept['w'] as int? ?? _aw, kept['h'] as int? ?? _ah);
    final (app, u) = _appAt(clockNow, w, h);
    setState(() {
      app
        ..paused = !app.paused
        ..frame(
          u,
          w,
          h,
          root: true,
          laid: _laidOut('pause', w, h, paused: app.paused),
          kinds: const ['pause'],
        );
    });
  }

  @override
  Widget buildTimed(BuildContext context) {
    final ms = now;
    return LayoutBuilder(
      builder: (context, c) {
        final w = math.min(_aw, c.maxWidth);
        final h = math.min(_ah, c.maxHeight);
        kept
          ..['w'] = w
          ..['h'] = h;
        final (app, u) = _appAt(ms, w, h);
        wake((kept['born']! as int) + app.nextAt());
        final t = Tokens(Theme.of(context));
        final brightness = Theme.of(context).brightness;
        return SizedBox(
          width: w,
          height: h,
          // the app's space and the binding's Ctrl+G; while Ctrl+G waits,
          // the commands that may follow it, which the node takes
          child: KeyBindings(
            app.prefix
                ? {for (final (k, _) in _commands.take(4)) k: () {}}
                : {'space': _pause, 'ctrl+g': _prefix},
            hints: app.prefix
                ? {for (final (k, d) in _commands.take(4)) k: d}
                : const {'space': 'pause'},
            child: Focus(
              focusNode: _node,
              onKeyEvent: _onKey,
              child: Stack(
                children: [
                  // the app, in the terminal's own colours
                  Theme(
                    data: ThemeData.terminal(brightness),
                    child: _Sync(app: app, u: u),
                  ),
                  CellPaint(
                    (p) => _drawAids(p, t, app, w, h),
                    width: w,
                    height: h,
                    hit: false,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The Code's Sync at [u] ms into its run, as [app] has it: paused or
/// syncing, the copy done so far, the samples taken.
final class _Sync extends StatelessWidget {
  const _Sync({required this.app, required this.u});

  final _AidsApp app;
  final int u;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final samples = u ~/ _sampleMs;
    return Padding(
      padding: const EdgeInsets.all(1),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 1,
        children: [
          Row(
            spacing: 1,
            children: [
              if (!app.paused) const Spinner(),
              Text(app.paused ? 'paused' : 'syncing'),
            ],
          ),
          Row(
            spacing: 1,
            children: [
              Text('copy', style: theme.muted),
              SizedBox(
                width: _barW,
                child: ProgressBar(value: app.done / 100),
              ),
            ],
          ),
          Row(
            spacing: 1,
            children: [
              Text('load', style: theme.muted),
              SizedBox(
                width: _barW,
                child: Sparkline(
                  data: [
                    for (var i = 0; i < _barW; i++)
                      _loads[(samples + i) % _loads.length],
                  ],
                  style: theme.info,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The binding's panels over the app, in the terminal's colours, and each
/// cell's background as the last paint of it left it.
void _drawAids(Painter p, Tokens t, _AidsApp app, int w, int h) {
  const blue = Color.blue;
  final muted = Style(fg: t.text, attrs: Attr.dim);
  final display = app.display;
  // the frame overlay at the top right, once it has painted
  if (app.panel && display != null) {
    final (px, py, pw, ph) = _panelRect(w, h);
    final canvas = p.canvas
      ..save()
      ..translate(px, py)
      ..clipRect(0, 0, pw, ph);
    // the terminal's own theme, as the app in the real run has it: its
    // background the stage's, its foreground the terminal's default (the
    // theme's text is the same colour); an indexed background has no RGB
    // to derive the greys from
    final th = t.background.value & 0x1000000 != 0
        ? ThemeData.terminalOn(t.background.value & 0xFFFFFF)
        : ThemeData.terminal(t.dark ? Brightness.dark : Brightness.light);
    final base = th.surface.merge(Style(fg: t.text));
    final header = base.merge(const Style(attrs: Attr.underline));
    final q = Painter(canvas, pw, ph)
      // the panel's styles are the real one's: the theme the terminal's
      // colours make, its surface under its text
      ..fill(0, 0, _panelW, ph, base)
      ..fill(0, 0, _panelW, 1, header)
      ..text(
        1,
        0,
        'frames',
        const Style(fg: blue, attrs: Attr.bold | Attr.underline),
      );
    final (fps, last, median) = display;
    final f = '$fps fps';
    q.text(
      _panelW - 1 - f.length,
      0,
      f,
      header.merge(th.muted),
    );
    final label = base.merge(th.muted);
    void right(int y, String a, String b, Style st) => q
      ..text(22 - widthOf(a), y, a, st)
      ..text(_panelW - 1 - widthOf(b), y, b, st);
    right(1, 'last', 'median', label);
    for (var i = 0; i < _metrics.length; i++) {
      q.text(1, 2 + i, _metrics[i], label);
      right(
        2 + i,
        last == null ? '–' : '${last[i]}',
        median == null ? '–' : '${median[i]}',
        base,
      );
    }
    canvas.restore();
  }
  // the binding's console over the bottom rows: the app logs nothing
  if (app.console) {
    final (_, cy, _, chh) = _consoleRect(w, h);
    p
      ..fill(0, cy, w, chh, Style(bg: t.background))
      ..fill(0, cy, w, 1, Style(fg: t.text, attrs: Attr.underline))
      ..fill(
        8,
        cy,
        w - 8,
        1,
        Style(fg: t.text, attrs: Attr.dim | Attr.underline),
      )
      ..text(
        1,
        cy,
        'console',
        const Style(fg: blue, attrs: Attr.bold | Attr.underline),
      )
      ..text(
        10,
        cy,
        'debug+  0 of 0',
        Style(fg: t.text, attrs: Attr.dim | Attr.underline),
      );
  }
  // while Ctrl+G waits: the commands, as many as fit
  if (app.prefix) {
    p
      ..fill(0, h - 1, w, 1, Style(bg: t.background))
      ..text(
        0,
        h - 1,
        ' ctrl+g ',
        const Style(fg: blue, attrs: Attr.bold | Attr.reverse),
      );
    var x = 9;
    for (final (k, d) in _commands) {
      final end = x + widthOf(k) + 1 + widthOf(d);
      if (end > w) {
        break;
      }
      p
        ..text(x, h - 1, k, const Style(fg: blue, attrs: Attr.bold))
        ..text(x + widthOf(k) + 1, h - 1, d, muted);
      x = end + 2;
    }
  }
  // the backgrounds, as the last paint of each cell left it
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final c = app.cells[y * _aw + x];
      var bg = t.background;
      if (c.r >= 0) {
        bg = mix(bg, _tint(c.r), _rainbow);
      }
      for (var k = 0; k < c.n; k++) {
        bg = mix(bg, _tint(c.o), _outline);
      }
      if (bg != t.background) {
        p.bg(x, y, 1, 1, bg);
      }
    }
  }
}

/// Tint [i] as a colour.
Color _tint(int i) {
  final v = _tints[i];
  return Color.rgb(v >> 16 & 0xFF, v >> 8 & 0xFF, v & 0xFF);
}
