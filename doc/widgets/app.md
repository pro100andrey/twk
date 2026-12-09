---
title: "App"
about: "The app around it all: the screen modes, a fixed viewport, output kept in the scrollback, the window title, notifications and a command-line tool’s console."
pages: 8
---
# App

The app around it all: the screen modes, a fixed viewport, output kept in the scrollback, the window title, notifications and a command-line tool’s console.

[All groups](README.md)

| | |
| --- | --- |
| [![InputListener](../../packages/gallery/doc/shots/app/inputlistener.dark.svg)](app/inputlistener.md)<br>**[InputListener](app/inputlistener.md)**<br>The input no widget took: keys nothing is bound to, the mouse where no Listener is, pastes, focus and resizes. | [![ErrorWidget](../../packages/gallery/doc/shots/app/errorwidget.dark.svg)](app/errorwidget.md)<br>**[ErrorWidget](app/errorwidget.md)**<br>An error shown in place of what failed to build, as the app does by itself. |
| [![Static](../../packages/gallery/doc/shots/app/static.dark.svg)](app/static.md)<br>**[Static](app/static.md)**<br>Output that is finished once shown: in place here; in the inline mode above the app, in the terminal's history. | [![TerminalProgress](../../packages/gallery/doc/shots/app/terminalprogress.dark.svg)](app/terminalprogress.md)<br>**[TerminalProgress](app/terminalprogress.md)**<br>The program's progress in the terminal's tab or taskbar, where the terminal shows one (Ghostty, kitty, Windows Terminal, ConEmu). |
| [![Viewport](../../packages/gallery/doc/shots/app/viewport.dark.svg)](app/viewport.md)<br>**[Viewport](app/viewport.md)**<br>The app in a fixed rectangle of the screen (Viewport.fixed): nothing outside it is written, so what the terminal showed around it stays. | [![Window title](../../packages/gallery/doc/shots/app/window-title.dark.svg)](app/window-title.md)<br>**[Window title](app/window-title.md)**<br>The title of the terminal's window or tab while the app runs; the user's own comes back when it ends. |
| [![Notifications](../../packages/gallery/doc/shots/app/notifications.dark.svg)](app/notifications.md)<br>**[Notifications](app/notifications.md)**<br>A desktop notification of a title and a body: by the terminal where it shows one (OSC 9, 777 or 99), else by the desktop's own service (D-Bus), with its urgency, app name, icon, id and a click told back; only the bell in Terminal.app. | [![Cli](../../packages/gallery/doc/shots/app/cli.dark.svg)](app/cli.md)<br>**[Cli](app/cli.md)**<br>A command-line tool's console (twk's cli.dart) as it runs: questions that leave their answer as a line, a spinner, tasks with bars, a traceback. |

