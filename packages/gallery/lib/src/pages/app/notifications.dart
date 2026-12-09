// The Notifications page.
part of 'app.dart';

/// The stage, and the notification in its corner.
const _nw = 50;

const _nh = 12;

const _nx = 22;

const int _npw = _nw - _nx - 1;

const _nph = 5;

/// How a terminal's notification reaches the person.
enum _Via {
  /// OSC 99 (kitty's): a title and a body, the app name, the icon and the
  /// urgency, a click told back, a close taken.
  osc99('OSC 99'),

  /// OSC 777 (urxvt's): a title and a body.
  osc777('OSC 777'),

  /// OSC 9 (iTerm2's): one message.
  osc9('OSC 9'),

  /// The desktop's own service, `org.freedesktop.Notifications` on the
  /// D-Bus session bus, where the terminal shows none: as OSC 99 does.
  dbus('D-Bus'),

  /// The bell only, while the window has lost the focus.
  bell('bell');

  const _Via(this.label);

  final String label;

  /// Whether the urgency, the app name and the icon are carried, a click
  /// told back and a close taken (the routes whose sequence or service
  /// takes them).
  bool get full => this == osc99 || this == dbus;

  /// Whether it shows no notification, only its bell.
  bool get rings => this == bell;
}

/// The terminals of the option: how each shows a notification, and the name
/// the desktop shows it under where the notification names no app.
const Map<String, (_Via, String)> _notifiers = {
  'kitty': (_Via.osc99, 'kitty'),
  'Ghostty': (_Via.osc777, 'Ghostty'),
  'Konsole 23': (_Via.osc777, 'Konsole'),
  // 24.12 on shows OSC 99, with what it carries
  'Konsole 24.12': (_Via.osc99, 'Konsole'),
  'iTerm2': (_Via.osc9, 'iTerm2'),
  'Terminal.app': (_Via.bell, 'Terminal'),
  // xterm shows none: on the user's desktop twk asks its service
  'xterm': (_Via.dbus, 'my_app'),
  // over ssh the desktop is not the user's: the bell, as in Terminal.app
  'xterm over ssh': (_Via.bell, 'xterm'),
};

const _note = ('Build finished', 'ran 214 tests in 3.2 s');

/// How long the desktop shows one, except a critical one, which stays.
const _noteMs = 5000;

/// The notifications of the desktop's corner, at most.
const _maxCards = 2;

/// The id a notification of the `replace` option has.
const _noteId = 'build';

/// What the `app name` and `icon` options stand for.
const _noteApp = 'Builds';

const _icons = {'dialog-information': '(i)', 'mail-unread': '[@]'};

/// [s] broken at blanks into lines of at most [w] cells.
List<String> _wrapWords(String s, int w) {
  final out = <String>[];
  var line = '';
  for (final word in s.split(' ')) {
    if (line.isNotEmpty && widthOf(line) + 1 + widthOf(word) > w) {
      out.add(line);
      line = word;
    } else {
      line = line.isEmpty ? word : '$line $word';
    }
  }
  if (line.isNotEmpty) {
    out.add(line);
  }
  return out;
}

/// The Notifications page's `terminal` option.
final _notificationsTerminal = ChoiceOption<String>(
  'terminal',
  'terminal',
  values: _notifiers.keys.toList(),
);

_Via _viaOf(Options o) => _notifiers[o(_notificationsTerminal)]!.$1;

bool _notFull(Options o) => !_viaOf(o).full;

/// Whether the terminal only rings: its bell waits for the focus to be lost
/// anyway, so "only unfocused" has no say.
bool _ringsOnly(Options o) => _viaOf(o).rings;

/// Whether the notification is sent only while the window has no focus.
bool _onlyUnfocused(Options o) => !_viaOf(o).rings && o(_notifyUnfocused);

const _notifyUrgency = ChoiceOption<NotificationUrgency>(
  'urgency',
  'urgency',
  values: NotificationUrgency.values,
  labels: ['low', 'normal', 'critical'],
  initial: NotificationUrgency.normal,
  disabled: _notFull,
);

const _notifyUnfocused = SwitchOption(
  'unfocused',
  'only unfocused',
  disabled: _ringsOnly,
);

const _notifyFocus = SwitchOption('focused', 'window focused', initial: true);

const _notifyApp = ChoiceOption<String>(
  'app',
  'app name',
  values: ['', _noteApp],
  labels: ['none', _noteApp],
  disabled: _notFull,
);

const _notifyIcon = ChoiceOption<String>(
  'icon',
  'icon',
  values: ['', 'dialog-information', 'mail-unread'],
  labels: ['none', 'info', 'mail'],
  disabled: _notFull,
);

const _notifySame = SwitchOption('replace', 'same id');

const _notifyClick = SwitchOption(
  'click',
  'report click',
  disabled: _notFull,
);

final _notifications = GalleryPage(
  terminalAround: true,
  group: _group,
  title: 'Notifications',
  options: [
    _notificationsTerminal,
    _notifyFocus,
    _notifyUnfocused,
    _notifyUrgency,
    _notifyApp,
    _notifyIcon,
    _notifySame,
    _notifyClick,
  ],
  build: (context, o) => _Notify(options: o),
  code: (o) {
    final full = _viaOf(o).full;
    final urgency = full ? o(_notifyUrgency) : NotificationUrgency.normal;
    final app = full ? o(_notifyApp) : '';
    final icon = full ? o(_notifyIcon) : '';
    final same = o(_notifySame);
    final unfocused = _onlyUnfocused(o);
    final click = full && o(_notifyClick);
    final plain =
        urgency == NotificationUrgency.normal &&
        app.isEmpty &&
        icon.isEmpty &&
        !same &&
        !unfocused;
    return [
      'var _notified = 0;',
      if (click) 'var _clicked = 0;',
      'String? _id;',
      '',
      '// shown by the terminal where it is known to (OSC 9, 777 or 99;',
      "// TerminalInfo.notifications), else by the desktop's own service",
      "// (D-Bus); Terminal.app's bell is all it can ring, and only",
      '// while its window has no focus',
      'void _notify() {',
      '  _id = AppBinding.of(context).notify(',
      if (plain)
        "    DesktopNotification('${_note.$1}', body: '${_note.$2}'),"
      else ...[
        '    DesktopNotification(',
        "      '${_note.$1}',",
        "      body: '${_note.$2}',",
        if (same) "      id: '$_noteId',",
        if (urgency != NotificationUrgency.normal)
          '      urgency: NotificationUrgency.${urgency.name},',
        if (unfocused) '      whenUnfocused: true,',
        if (app.isNotEmpty) "      appName: '$app',",
        if (icon.isNotEmpty) "      icon: '$icon',",
        '    ),',
      ],
      if (click) '    onActivated: () => setState(() => _clicked++),',
      '  );',
      '  setState(() => _notified++);',
      '}',
      '',
      '// takes it down where the terminal can (OSC 99, D-Bus)',
      'void _close() {',
      '  if (_id case final id?) {',
      '    AppBinding.of(context).closeNotification(id);',
      '  }',
      '}',
      '',
      '@override',
      'Widget build(BuildContext context) {',
      '  final theme = Theme.of(context);',
      '  return Column(',
      '    crossAxisAlignment: .start,',
      '    spacing: 1,',
      '    children: [',
      '      Row(',
      '        spacing: 1,',
      '        children: [',
      "          Button('Notify', onPressed: _notify),",
      "          Button('Close', onPressed: _close),",
      '        ],',
      '      ),',
      '      Text.rich([',
      "        Span('notified: ', theme.muted),",
      '        if (_notified == 0)',
      "          Span('nothing', theme.muted)",
      '        else',
      r"          Span('$_notified'),",
      '      ]),',
      if (click) ...[
        '      Text.rich([',
        "        Span('clicked: ', theme.muted),",
        '        if (_clicked == 0)',
        "          Span('nothing', theme.muted)",
        '        else',
        r"          Span('$_clicked'),",
        '      ]),',
      ],
      '    ],',
      '  );',
      '}',
    ].join('\n');
  },
);

/// One notification as the desktop shows it: the options as they were when
/// it was sent.
final class _Card {
  const _Card({
    required this.at,
    required this.by,
    required this.route,
    required this.via,
    required this.key,
    required this.id,
    required this.urgency,
    required this.app,
    required this.icon,
    required this.click,
  });

  final int at;

  /// The name the desktop shows it under where it names no app.
  final String by;

  /// The terminal of the option, and how it shows it.
  final String route;
  final _Via via;

  /// What closes it: the id the terminal gave it, else one of the page's.
  final String key;

  /// The id the Code sets, [_noteId] where notifications replace.
  final String? id;
  final NotificationUrgency urgency;
  final String app;
  final String icon;

  /// Whether a click on it is told to the app.
  final bool click;

  /// Whether it is still shown at [ms].
  bool shownAt(int ms) =>
      urgency == NotificationUrgency.critical || ms - at < _noteMs;
}

/// The Code's Notify and Close buttons in a terminal's window, and what the
/// person sees where [options]'s terminal shows it: the desktop's
/// notification for a few seconds, the bell's mark on the window or the
/// Dock's icon, or nothing.
final class _Notify extends StatefulWidget {
  const _Notify({required this.options});

  final Options options;

  @override
  State<_Notify> createState() => _NotifyState();
}

final class _NotifyState extends TimedState<_Notify> {
  Options get _o => widget.options;

  int get _count => (kept['count'] ?? 0) as int;

  int get _clicked => (kept['clicked'] ?? 0) as int;

  List<_Card> get _cards => keptPut<List<_Card>>('cards', () => []);

  bool get _click => _viaOf(_o).full && _o(_notifyClick);

  /// The binding the notifications were sent through, and the ids of those
  /// whose click is waited for: forgotten as the page goes.
  AppBinding? _binding;
  final _waiting = <String>{};

  @override
  void didUpdateWidget(_Notify oldWidget) {
    super.didUpdateWidget(oldWidget);
    // the focus is back: the bell's mark goes with it
    if (_o(_notifyFocus)) {
      kept
        ..remove('bell')
        ..remove('bellAt');
    }
  }

  @override
  void dispose() {
    // a click on the real notification after the page is gone is nobody's
    final binding = _binding;
    if (binding != null) {
      final ms = motion.frozen
          ? motion.now.inMilliseconds
          : binding.frameTime.inMilliseconds;
      for (final id in _waiting.toList()) {
        final index = _cards.indexWhere((c) => c.key == id);
        if (index < 0 || _cards[index].shownAt(ms)) {
          binding.closeNotification(id);
          _cards.removeWhere((c) => c.key == id);
        }
        if (kept['id'] == id) {
          kept['id'] = null;
        }
        if (kept['key'] == id) {
          kept['key'] = null;
        }
      }
      _waiting.clear();
    }
    super.dispose();
  }

  void _notify() {
    final o = _o;
    final full = _viaOf(o).full;
    final same = o(_notifySame);
    final click = _click;
    // what the Code does, on the terminal this runs in
    final binding = _binding = AppBinding.of(context);
    String? sentId;
    final id = sentId = binding.notify(
      DesktopNotification(
        _note.$1,
        body: _note.$2,
        id: same ? _noteId : null,
        urgency: full ? o(_notifyUrgency) : NotificationUrgency.normal,
        whenUnfocused: _onlyUnfocused(o),
        appName: full ? o(_notifyApp) : '',
        icon: full ? o(_notifyIcon) : '',
      ),
      onActivated: click ? () => _told(sentId) : null,
    );
    kept['id'] = id;
    kept['key'] = null;
    if (id != null) {
      if (click) {
        _waiting.add(id);
      } else {
        _waiting.remove(id);
      }
    }
    final at = clockNow;
    final choice = o(_notificationsTerminal);
    final (via, name) = _notifiers[choice]!;
    final focused = o(_notifyFocus);
    // held back while the window has the focus: the bell always, the rest
    // where asked
    final held = focused && (via.rings || _onlyUnfocused(o));
    setState(() {
      kept
        ..['count'] = _count + 1
        ..['countAt'] = at;
      if (held) {
        return;
      }
      if (via.rings) {
        kept['bell'] = choice;
        kept['bellAt'] = at;
        return;
      }
      // dropped here, not while building
      for (final c in _cards) {
        if (!c.shownAt(at)) {
          _waiting.remove(c.key);
        }
      }
      final cards = _cards..removeWhere((c) => !c.shownAt(at));
      if (same) {
        cards.removeWhere((c) => c.id == _noteId && c.route == choice);
      }
      final key = id ?? 'n$_count';
      kept['key'] = key;
      cards.add(
        _Card(
          at: at,
          by: name,
          route: choice,
          via: via,
          key: key,
          id: same ? _noteId : null,
          urgency: full ? o(_notifyUrgency) : NotificationUrgency.normal,
          app: full ? o(_notifyApp) : '',
          icon: full ? o(_notifyIcon) : '',
          click: click,
        ),
      );
    });
  }

  void _told(String? id) {
    if (id != null) {
      _waiting.remove(id);
      if (kept['id'] == id) {
        kept['id'] = null;
      }
      if (kept['key'] == id) {
        kept['key'] = null;
      }
    }
    if (mounted) {
      setState(() {
        if (id != null) {
          _cards.removeWhere((c) => c.key == id);
        }
        kept['clicked'] = _clicked + 1;
      });
    }
  }

  void _close() {
    if (kept['id'] case final String id) {
      AppBinding.of(context).closeNotification(id);
      _waiting.remove(id);
    }
    final key = kept['key'];
    kept
      ..['id'] = null
      ..['key'] = null;
    // OSC 99 and the desktop's service take one down, the rest leave it;
    // only the one that was shown, which is not closed twice
    if (key != null) {
      final index = _cards.indexWhere((c) => c.key == key);
      if (index >= 0 && _cards[index].via.full) {
        setState(() => _cards.removeAt(index));
      }
    }
  }

  /// A click on [card]: the desktop takes it down, the app is told.
  void _clickCard(_Card card) => setState(() {
    _waiting.remove(card.key);
    if (kept['id'] == card.key) {
      kept['id'] = null;
    }
    if (kept['key'] == card.key) {
      kept['key'] = null;
    }
    _cards.remove(card);
    kept['clicked'] = _clicked + 1;
  });

  @override
  Widget buildTimed(BuildContext context) {
    final t = Tokens(Theme.of(context));
    final theme = Theme.of(context);
    final ms = now;
    const ty = 2;
    final o = _o;
    final choice = o(_notificationsTerminal);
    final (via, name) = _notifiers[choice]!;
    final focused = o(_notifyFocus);
    final cards = [
      for (final c in _cards)
        if (c.shownAt(ms)) c,
    ];
    for (final c in cards) {
      if (c.urgency != NotificationUrgency.critical) {
        wake(c.at + _noteMs);
      }
    }
    final shown = cards.reversed.take(_maxCards).toList();
    final bellAt = kept['bellAt'] as int?;
    // the mark fades as a notification does, and goes with the focus back
    final rung =
        kept['bell'] == choice &&
        !focused &&
        bellAt != null &&
        ms - bellAt < _noteMs;
    if (rung) {
      wake(bellAt + _noteMs);
    }
    final lit = litAt(kept['countAt'] as int?);

    void under(Painter p) {
      // the terminal's window, the app in it
      _box(
        p,
        0,
        ty,
        _nx + 18,
        _nh - ty,
        rung && choice == 'xterm over ssh' ? t.warning : t.border,
        title: rung && choice == 'xterm over ssh' ? 'terminal !' : 'terminal',
        titleFg: t.muted,
      );
      final held = focused && (via.rings || _onlyUnfocused(o));
      final legend = ' $choice: ${via.label}${held ? ', held back' : ''} ';
      p.text(
        _nx + 18 - 2 - widthOf(legend),
        _nh - 1,
        legend,
        Style(fg: t.muted),
      );
      if (choice == 'Terminal.app') {
        // the Dock's icon of Terminal, its badge where the bell rang
        _box(p, _nx + 20, _nh - 4, 7, 3, t.border);
        p
          ..text(_nx + 22, _nh - 3, '>_', Style(fg: t.muted))
          ..text(_nx + 20, _nh - 1, ' Dock ', Style(fg: t.dim), max: 7);
        if (rung) {
          p.text(_nx + 26, _nh - 5, '●', Style(fg: t.error));
        }
      }
    }

    void over(Painter p) {
      if (lit > 0) {
        p.bg(12, ty + 3, 7, 1, mix(t.background, t.selection, lit));
      }
      // the desktop's notifications, in its corner, the newest on top
      for (var i = 0; i < shown.length; i++) {
        _drawCard(p, t, shown[i], _nx, i * _nph);
      }
    }

    final count = _count;
    final clicked = _clicked;
    return Stack(
      children: [
        _terminal(
          width: _nw,
          height: _nh,
          under: under,
          over: over,
          at: (2, ty + 1, _nx - 2, _nh - ty - 2),
          app: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 1,
            children: [
              Row(
                spacing: 1,
                children: [
                  Button('Notify', onPressed: _notify),
                  Button('Close', onPressed: _close),
                ],
              ),
              Text.rich([
                Span('notified: ', theme.muted),
                if (count == 0)
                  Span('nothing', theme.muted)
                else
                  Span('$count'),
              ]),
              if (_click)
                Text.rich([
                  Span('clicked: ', theme.muted),
                  if (clicked == 0)
                    Span('nothing', theme.muted)
                  else
                    Span('$clicked'),
                ]),
            ],
          ),
        ),
        // a click on a notification whose route tells it
        for (var i = 0; i < shown.length; i++)
          if (shown[i].click)
            Positioned(
              left: _nx,
              top: i * _nph,
              width: _npw,
              height: _nph,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _clickCard(shown[i]),
              ),
            ),
      ],
    );
  }

  /// [c] as the desktop shows it at [x], [y].
  void _drawCard(Painter p, Tokens t, _Card c, int x, int y) {
    final via = c.via;
    final low = c.urgency == NotificationUrgency.low;
    final surface = Style(fg: t.text, bg: t.surface);
    final k = t.dark ? 0.55 : 0.18;
    const black = Color.rgb(0, 0, 0);
    p
      ..fill(x, y, _npw, _nph, surface)
      ..tint(x + _npw, y + 1, 1, _nph, black, k)
      ..tint(x + 1, y + _nph, _npw - 1, 1, black, k);
    if (c.urgency == NotificationUrgency.critical) {
      p.fill(x, y, 1, _nph, Style(bg: t.error));
    }
    var hx = x + 2;
    if (_icons[c.icon] case final glyph?) {
      p.text(hx, y + 1, glyph, Style(fg: t.accent, bg: t.surface));
      hx += 4;
    }
    final app = c.app.isEmpty ? c.by : c.app;
    p
      ..text(hx, y + 1, app, Style(fg: t.muted, bg: t.surface))
      ..text(x + _npw - 5, y + 1, 'now', Style(fg: t.dim, bg: t.surface));
    final text = low ? Style(fg: t.muted, bg: t.surface) : surface;
    // OSC 9 is one message, `title: body`; the others a title and a body
    final lines = via == _Via.osc9
        ? [
            for (final l in _wrapWords(
              '${_note.$1}: ${_note.$2}',
              _npw - 4,
            ).take(2))
              (l, text),
          ]
        : [
            (_note.$1, text.merge(const Style(attrs: Attr.bold))),
            (_note.$2, text),
          ];
    for (var i = 0; i < lines.length; i++) {
      p.text(x + 2, y + 2 + i, lines[i].$1, lines[i].$2, max: _npw - 4);
    }
  }
}
