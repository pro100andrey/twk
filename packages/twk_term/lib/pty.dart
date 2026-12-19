/// The pseudo-terminal alone: `Pty`, the program run in one, and `RawTty`,
/// the terminal on stdin in raw mode.
///
/// It imports nothing of the emulator's view or of `package:twk`, so a
/// server or an app of its own (a terminal multiplexer, a Flutter widget)
/// runs programs in pseudo-terminals without the TUI framework. The
/// declarations are the full library's, not copies. Off the POSIX VM (in a
/// browser) `Pty` is a stand-in whose `start` throws, as there.
library;

export 'src/pty/pty.dart'
    if (dart.library.js_interop) 'src/pty/pty_web.dart'
    show Pty, PtyOutput;
export 'src/pty/raw_tty.dart'
    if (dart.library.js_interop) 'src/pty/raw_tty_web.dart'
    show RawTty;
