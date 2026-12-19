/// A twk app in the browser, built with dart2wasm: `runWebApp` mounts one
/// into a DOM element, on the twk terminal widget that a `Terminal` runs
/// over through a `TwkLink` (or, until it is removed, on an xterm.js
/// terminal, `Xterm`, through an `XtermLink`).
library;

export 'src/link.dart' show TwkLink, TwkPort, XtermLink, XtermPort;
export 'src/run.dart' show runWebApp;
export 'src/xterm.dart'
    show
        FitAddon,
        Unicode11Addon,
        Xterm,
        XtermOptions,
        XtermTheme,
        XtermUnicode;
