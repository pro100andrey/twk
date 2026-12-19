# twk_web — a twk app in the browser

Put an app of [twk](../twk/README.md) in a web page: the same widgets, keys
and mouse, on the twk terminal widget (twk's own emulator, drawn with WebGL2
or Canvas 2D), with nothing to install for whoever opens it and no script on
the page but the build. The [gallery](../gallery/README.md) runs this way.

`runWebApp` mounts the app into a DOM element. The package is in this
repository, not on pub.dev yet: it takes twk and the core as path dependencies.

```dart
import 'package:twk/twk.dart';
import 'package:twk_web/twk_web.dart';
import 'package:web/web.dart' as web;

Future<void> main() => runWebApp(
  web.document.querySelector('#terminal')! as web.HTMLElement,
  const Text('Hello from the browser'),
);
```

## Building

The build is dart2wasm's, and only that: dart2js compiles the core too,
but the 64-bit views its cells are kept in (`Uint64List`, `Int64List`)
throw once run there. The example, [web/main.dart](web/main.dart), shows
what the terminal answered the core's probe, a button the mouse or Enter
presses and the last input; [web/index.html](web/index.html) is its page:

```bash
dart compile wasm web/main.dart -o web/main.wasm
python3 -m http.server -d web 8080      # then http://localhost:8080
```

`dart compile wasm` writes `main.wasm` and `main.mjs`, its loader, which
the page imports. A build runs where WasmGC, JS string builtins and
exception handling are: Chrome and Edge 137 and later, Firefox 134 and
later, Safari 26.2 and later
([dart.dev/web/wasm](https://dart.dev/web/wasm)).

## The page

The page needs the build only: `runWebApp` makes the widget in the element
you give it. `runWebApp(element, app, fontFamily:, fontSize:, maxFps:, logs:,
exitOnCtrlC:)` makes the terminal in `element`, as big as it and as it
changes (a `ResizeObserver`), focuses it, and runs `app` on the alternate
screen as `runApp` does, the rest of its options being `runApp`'s. The
terminal speaks kitty's keyboard protocol and graphics, answers what the
program asks, reports the mouse (Shift selects), passes a clicked
`http`, `https` or `mailto` link to the page and OSC 52 to the clipboard.
When the app quits, the terminal is disposed, which takes it out of
`element`, and the returned future completes.

A page with a terminal of its own runs a `Terminal` over it with
`Terminal.overLink(TwkLink(port))`: `TwkPort` is what the link needs of it
(its size, the input it sends, writing to it, and a callback once what was
written is parsed and drawn). `TwkLink` has no console modes: the widget has
no line discipline, its input is raw and Backspace sends 0x7F; it tells the
core `TERM=xterm-256color`, `COLORTERM=truecolor` and `TERM_PROGRAM=twk-web`
(`TwkLink.twkEnvironment`).

## Tests

`dart test` runs the link over a port on twk_term's emulator on the VM
(`test/fake_twk.dart`) and compiles the example with dart2wasm. In a
browser, with Chrome as the test runner finds it (`CHROME_EXECUTABLE`):

```bash
CHROME_EXECUTABLE=google-chrome-stable \
    dart test -p chrome --compiler dart2wasm test/browser/
```

runs the widget, its renderers, its input and `runWebApp` in Chrome; nothing
is loaded from the network. `dart run tool/web_check.dart twk_web`, from the
repository's root, builds an app run over a `TwkLink` and runs it in node, on
the same port (node has no page for the widget).

## Checks

From this directory: `dart pub get`, `dart analyze`, `dart test`, and
`dart format --output=none --set-exit-if-changed lib test`.

## License

MIT, copyright 2026 Andrii Ivanov: [LICENSE](LICENSE).
