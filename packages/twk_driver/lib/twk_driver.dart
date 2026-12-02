/// Drives a twk app as a real process in a pseudo-terminal: `Session`
/// starts it, presses keys, types, pastes, resizes, taps a widget a finder
/// names, and returns once the app has drawn the frame that took each
/// input in. The screen is read through terminal emulators, the widget
/// tree through the app's VM service.
///
/// What a session is made of are four ports (`TerminalPort`, `ScreenPort`,
/// `AppServicePort`, `ProcessPort`), each with an adapter (`PtyProcessPort`,
/// `EmulatorScreen`, `VmAppClient`) that `Session` uses by default.
library;

export 'src/app_client.dart'
    show
        AppClient,
        AppError,
        JsonObject,
        VmAppClient,
        VmQueries,
        watchExtensions;
export 'src/byte_log.dart' show ByteLog;
export 'src/cast.dart' show Cast, CastEvent, CastHeader, CastWriter;
export 'src/clock_control.dart' show ClockControl, ClockStatus, TimerInfo;
export 'src/emulator_screen.dart' show EmulatorScreen;
export 'src/errors.dart' show AppEnded, DriverError, ExitResult, QuietApp;
export 'src/found.dart' show CellBox, FoundNode, foundOf;
export 'src/ports.dart'
    show
        AppEvent,
        AppServicePort,
        Launched,
        ProcessPort,
        ProcessSpec,
        ScreenPort,
        ScreenView,
        TerminalPort;
export 'src/pty_terminal.dart' show PtyCommandPort, PtyProcessPort;
export 'src/session.dart'
    show CloseReport, DriverStep, SeenEvent, Session, SessionPorts;
export 'src/trace.dart' show SessionTrace, TraceOptions;
export 'src/tree_text.dart' show treeText;
