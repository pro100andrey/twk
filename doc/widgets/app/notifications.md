---
title: "Notifications"
group: "App"
package: "twk"
about: "A desktop notification of a title and a body: by the terminal where it shows one (OSC 9, 777 or 99), else by the desktop's own service (D-Bus), with its urgency, app name, icon, id and a click told back; only the bell in Terminal.app."
image: "packages/gallery/doc/shots/app/notifications.dark.svg"
image_light: "packages/gallery/doc/shots/app/notifications.light.svg"
route: "#/app/notifications"
---
# Notifications

A desktop notification of a title and a body: by the terminal where it shows one (OSC 9, 777 or 99), else by the desktop's own service (D-Bus), with its urgency, app name, icon, id and a click told back; only the bell in Terminal.app.

| Dark | Light |
| --- | --- |
| ![Notifications, dark](../../../packages/gallery/doc/shots/app/notifications.dark.svg) | ![Notifications, light](../../../packages/gallery/doc/shots/app/notifications.light.svg) |

## Code

The Dart that builds it, as the gallery's Code tab shows it with the
options as they start:

```dart
var _notified = 0;
String? _id;

// shown by the terminal where it is known to (OSC 9, 777 or 99;
// TerminalInfo.notifications), else by the desktop's own service
// (D-Bus); Terminal.app's bell is all it can ring, and only
// while its window has no focus
void _notify() {
  _id = AppBinding.of(context).notify(
    DesktopNotification('Build finished', body: 'ran 214 tests in 3.2 s'),
  );
  setState(() => _notified++);
}

// takes it down where the terminal can (OSC 99, D-Bus)
void _close() {
  if (_id case final id?) {
    AppBinding.of(context).closeNotification(id);
  }
}

@override
Widget build(BuildContext context) {
  final theme = Theme.of(context);
  return Column(
    crossAxisAlignment: .start,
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
        if (_notified == 0)
          Span('nothing', theme.muted)
        else
          Span('$_notified'),
      ]),
    ],
  );
}
```

## Options

What the gallery lets you change, and what each starts at:

| option | values | starts at |
| --- | --- | --- |
| terminal | kitty, Ghostty, Konsole 23, Konsole 24.12, iTerm2, Terminal.app, xterm, xterm over ssh | kitty |
| window focused | on, off | true |
| only unfocused | on, off | false |
| urgency | low, normal, critical | normal |
| app name | none, Builds | none |
| icon | none, info, mail | none |
| same id | on, off | false |
| report click | on, off | false |

## More

- Also in App: [InputListener](inputlistener.md), [ErrorWidget](errorwidget.md), [Static](static.md), [TerminalProgress](terminalprogress.md), [Viewport](viewport.md), [Window title](window-title.md), [Cli](cli.md).
- Live in the gallery:
  `dart run packages/gallery/bin/gallery.dart --route='#/app/notifications'`.
- [App](../app.md) · [All groups](../README.md)
