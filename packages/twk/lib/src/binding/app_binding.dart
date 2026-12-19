/// Running a widget tree as an app: [runApp] and the [AppBinding] between
/// the tree and the core's `TwkApp`, which routes the keys through the
/// focus tree and the mouse by hit test, the [InputListener]s the rest of
/// the input goes to, the [WidgetError] a fatal error in a widget's code
/// ends it with, and the app's [DebugAids] and service extensions, which
/// tools inspect and hot reload it by.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer show extensionStreamHasListener, postEvent;
import 'dart:developer'
    show ServiceExtensionHandler, ServiceExtensionResponse, registerExtension;

import 'package:meta/meta.dart';
import 'package:twk_core/twk_core.dart'
    show
        Attr,
        BidiReordering,
        BoxConstraints,
        Brightness,
        Clock,
        ClockElapsed,
        ClusterScan,
        Color,
        ColorReport,
        ColorSchemeReport,
        CountingBackend,
        CursorShape,
        DesktopNotification,
        HeadlessTerminal,
        InputEvent,
        KeyCode,
        KeyEvent,
        KeyKind,
        Mod,
        MouseEvent,
        MouseKind,
        MouseTracking,
        MouseTrackingBackend,
        NotificationActivated,
        PaintContext,
        Pen,
        PipelineTextOrder,
        RenderObject,
        RenderObjectWithChildMixin,
        RenderPhase,
        Terminal,
        TerminalBackend,
        TerminalOptions,
        TextOrder,
        TextSegmenter,
        TwkApp,
        Viewport,
        WindowBackend;

import '../../log.dart';
import '../animation/frame_clock.dart';
import '../debug/console.dart';
import '../debug/console_record.dart' show RecordFrame;
import '../debug/editor.dart';
import '../debug/frame_overlay.dart';
import '../debug/inspector.dart';
import '../debug/key_hint.dart';
import '../editing/caret.dart' show restingCell;
import '../finders/finders.dart' show ElementFinder;
import '../focus/focus.dart';
import '../foundation/change_notifier.dart' show VoidCallback;
import '../foundation/constants.dart'
    show debugAssertsEnabled, kDebugMode, kReleaseMode;
import '../foundation/helpers.dart';
import '../foundation/render_elements.dart';
import '../framework/app_clock.dart' show AppClock;
import '../framework/framework.dart';
import '../gestures/mouse.dart';
import '../layout/one_child.dart';
import '../platform/platform.dart'
    show environment, processId, runOnTerminal, startApart, tempFile;
import '../semantics/semantics.dart';
import '../style/theme.dart';
import 'driven_clock.dart';
import 'driven_start.dart';
import 'error_widget.dart';
import 'frame_work.dart';
import 'source_excerpt.dart';
import 'terminal_status.dart' show TerminalStatus;

export '../animation/frame_clock.dart' show FrameCallback;

// Examples can assume:
// late BuildContext context;
// late ValueNotifier<(int, int)> size;
// final class Counter extends StatelessWidget {
//   const Counter({super.key});
//   @override
//   Widget build(BuildContext context) => const Text('0');
// }

/// Where an app draws: the whole terminal or a region of its normal
/// screen.
enum ScreenMode {
  /// The alternate screen, all of it at the terminal's size; what the
  /// terminal showed before comes back when the app ends.
  fullscreen,

  /// A region of the normal screen from the line the cursor is on down, as
  /// tall as the app asks to be; it stays in the terminal's history when
  /// the app ends (see `TwkApp`).
  inline,
}

/// Runs [app] in [mode] on the process's terminal, or on [terminal], which
/// has to be in that mode (an [ArgumentError] if not), until the app quits
/// ([AppBinding.quit]); see [AppBinding] for the rest. With [screenReader]
/// (by default whether `TWK_SCREEN_READER` is 1) the app is read out as
/// lines of text ([AppBinding.screenReader]), on the process's terminal on
/// the normal screen whatever [mode] says: inline, or in [viewport]. Null,
/// the default, it is the binding's to say ([AppBinding.new]), as the
/// terminal's settings may set it (`TerminalInfo.settings`); the screen is
/// chosen before the terminal is opened, by the process's environment, so
/// a terminal that turns it on has the app read out on the alternate
/// screen, and one that turns it off for a process that asked for it has
/// a full-screen app drawn on the normal screen.
///
/// With [viewport] the app draws in that rectangle of the screen [mode]
/// puts it on instead, the normal one for [ScreenMode.inline], and writes
/// nothing outside it (the core's `TwkApp.viewport`): beside a shell's
/// output, a status panel in a corner. The process's terminal is opened
/// to report the mouse on the normal screen too
/// (`TerminalOptions.normalScreenMouse`), the events relative to the
/// rectangle; a given [terminal] reports it there only where it was
/// opened so.
///
/// [bidi] says who puts right-to-left text in the order it reads, the app
/// or the terminal (`TerminalOptions.bidi`, [AppBinding.textOrder]); null,
/// the default, for what the process's terminal is found to do. A given
/// [terminal] has to be ordered so (an [ArgumentError] if not).
///
/// [onError] is told of every error the binding reports: a build, a layout
/// or a paint that throws, a handler of an event that throws, and an error
/// that ends the app otherwise ([ErrorReporter], [ErrorOrigin]), in
/// addition to what happens to it. Null, the default, tells no one.
///
/// [maxFps] frames a second at most, 60 by default, and [maxInputFps] the
/// frames input asks for (`TwkApp.maxInputFps`: 120 by default, [maxFps] on
/// a remote terminal or below 60); [maxInlineRows] the
/// most rows the inline region grows to, null for the terminal's height,
/// and [clearInlineOnExit] clears the region when the app ends instead of
/// leaving it in the history; [logs] is where `log()` and `print` go (the
/// core's `TwkApp.logs`); [exitOnCtrlC] is [AppBinding.exitOnCtrlC],
/// [stopOnCtrlZ] [AppBinding.stopOnCtrlZ], [restCursor]
/// [AppBinding.restCursor].
/// [clock] is the app's clock, which spaces its frames (`TwkApp.clock`),
/// a `SystemClock` started here by default: a test hands it the clock of
/// a fake clock it moves (`DrivenClock`), and runs the app in that
/// clock's zone.
///
/// The binding places no `Overlay` around [app]: an app that shows
/// dialogs, menus, tooltips or toasts puts one at its root, above its own
/// `KeyBindings` (`showDialog` says why), as `App` does under the app's
/// theme: `runApp(const App(child: Counter()))`.
///
/// ```dart
/// Future<void> main() => runApp(const Counter());
/// ```
///
/// Inline, below the shell's prompt, as a prompt or a progress display
/// is:
///
/// ```dart
/// Future<void> main() => runApp(const Counter(), mode: ScreenMode.inline);
/// ```
Future<void> runApp(
  Widget app, {
  ScreenMode mode = ScreenMode.fullscreen,
  Viewport? viewport,
  TerminalBackend? terminal,
  int maxFps = 60,
  int? maxInputFps,
  int? maxInlineRows,
  bool clearInlineOnExit = false,
  LogSink? logs,
  bool exitOnCtrlC = true,
  bool stopOnCtrlZ = true,
  bool restCursor = true,
  bool? screenReader,
  BidiReordering? bidi,
  Clock? clock,
  ErrorReporter? onError,
}) async {
  final fullscreen = mode == ScreenMode.fullscreen;
  if (terminal != null && terminal.info.alternateScreen != fullscreen) {
    throw ArgumentError.value(
      terminal,
      'terminal',
      'not in the ${mode.name} mode',
    );
  }
  if (terminal != null && bidi != null && terminal.info.bidi != bidi) {
    throw ArgumentError.value(
      terminal,
      'terminal',
      'not ordered by the ${bidi.name}',
    );
  }
  // TWK_DRIVEN: a driver moves the time. The terminal opens on real time,
  // as the I/O it is; the binding and the app run in the driven zone.
  final driven = clock == null ? DrivenStart.of() : null;
  if (driven != null) {
    await DrivenStart.requireService();
  }
  final reader = screenReader ?? AppBinding._readerAsked(environment);
  final term =
      terminal ??
      await Terminal.open(
        TerminalOptions(
          alternateScreen: fullscreen && !reader,
          mouse: false,
          normalScreenMouse: viewport != null,
          bidi: bidi,
        ),
      );
  Future<void> start() => AppBinding(
    term,
    viewport: viewport,
    maxFps: maxFps,
    maxInputFps: maxInputFps,
    maxInlineRows: maxInlineRows,
    clearInlineOnExit: clearInlineOnExit,
    logs: logs,
    exitOnCtrlC: exitOnCtrlC,
    stopOnCtrlZ: stopOnCtrlZ,
    restCursor: restCursor,
    clock: clock ?? driven?.clock,
    startTime: driven?.startTime,
    screenReader: screenReader,
    onError: onError,
  ).run(app);
  await (driven == null ? start() : driven.zone.run(start));
  // torn down for a hot restart in its process (`ext.twk.teardown`): what
  // main does after runApp, an exit among it, is not to run, the app's
  // main being run again in a new isolate
  if (AppBinding._tornDown) {
    await Completer<void>().future;
  }
}

/// A widget tree run as an app on a terminal by a `TwkApp` ([twkApp]),
/// whose options are the constructor's: the tree is built, laid out,
/// painted and written by its frames, in its zone, so `print` and `log()`
/// in a build go to its log sink.
///
/// Each frame starts with the frame callbacks due ([scheduleFrameCallback]:
/// the ticks of the app's animations, at the frame's time, [frameTime]),
/// then a build of what changed since the frame before, what they changed
/// included, which it then lays out: any number of `setState` calls
/// between two frames make one build, and there are at most `maxFps`
/// builds a second. While no callback waits and nothing changes, the
/// binding asks for no frame and starts no timer.
/// The focus nodes whose focus changed since are told first, and again
/// after the build when it moved the focus (an autofocus, a focused widget
/// removed), which is built in the same frame ([FocusManager.flush]).
/// What the frame's builds removed, in the layout ([LayoutBuilder]) too,
/// is unmounted once the frame is written, its states disposed. The first
/// frame mounts the app; input waits for it. A build that throws
/// shows an [ErrorWidget] in place of what the widget builds, logs the
/// error at [LogLevel.error] with the widget's path in the tree and its
/// stack, and the app goes on; so does what a widget's child throws as it
/// is created or updated (see [BuildOwner.onBuildError]). A render object
/// whose layout or paint throws shows the message in white on red in its
/// place, and the error is logged with the path of its widget, once while
/// it throws the same one. An error that ends the app, which [run]
/// completes with once the terminal is restored, is a [WidgetError] when
/// the code of a widget threw it ([InputListener.onEvent]).
///
/// The app is under a [TerminalBrightness]: the brightness of the
/// terminal's background (`TerminalInfo.brightness`, dark when not known)
/// at first, that of each [ColorSchemeReport] from then on.
///
/// The app is under the [FocusManager.rootScope] of its [focusManager]. A
/// key goes first to the [debug] aids, which take the debug keys while
/// debugging is on ([DebugAids]). Then it goes to the nodes of the
/// [FocusManager.keyPath] in turn until one handles it
/// ([FocusNode.onKeyEvent]): the node with the primary focus and the nodes
/// above it, or, while no node has the focus or a scope has it itself, the
/// layers around the whole app or that scope (a `KeyBindings` around the
/// app); as many calls as there are [Focus] and [FocusScope] widgets on
/// the path, the widget tree itself not walked. A key none of them
/// handles, and every other event, goes to the [InputListener]s. Tab and
/// Shift+Tab that none of those takes move the focus to the next or the
/// previous node of its scope ([FocusNode.nextFocus]); Ctrl+C that none
/// takes quits, unless [exitOnCtrlC] is false.
///
/// A mouse event goes to the [Listener]s and [MouseRegion]s a hit test of
/// the last frame finds at its cell (see both), then, when no [Listener]
/// took it, to the [InputListener]s. The binding has the terminal report
/// the mouse as the [Listener]s and [MouseRegion]s mounted need it, from
/// the frame that mounts the first of them to the one that unmounts the
/// last, and no more ([MouseTrackingBackend.mouseTracking]), whatever the
/// terminal was opened with: an app that uses no mouse leaves the
/// terminal's selection and wheel working, but while a tool picks a node
/// on its screen ([DebugAids.select]).
///
/// With a `viewport` the app is laid out at that rectangle of the screen
/// and drawn in it alone (`TwkApp.viewport`), as full screen at its size
/// whichever screen it is on: the debug panels over it, the items of a
/// `Static` in place, the mouse events relative to it.
///
/// Tools inspect the app over the VM service by the `ext.twk.*` service
/// extensions ([callServiceExtension]), registered by the first app run
/// in a program not compiled in product mode, and hot reload it by them
/// (`twk run`, [reassemble]).
///
/// With [screenReader] on, by default whether `TWK_SCREEN_READER` is 1, the
/// app is read out as lines of text instead (see [screenReader]).
///
/// A widget reaches the binding of its app with [AppBinding.of]: to quit,
/// to schedule work for the next frame, to notify:
///
/// ```dart
/// KeyBindings(
///   {'q': () => AppBinding.of(context).quit()},
///   child: const Text('q quits'),
/// )
/// ```
final class AppBinding implements FrameClock {
  /// A binding of a `TwkApp` on [terminal], made with [viewport], [maxFps],
  /// [maxInputFps], [maxInlineRows], [clearInlineOnExit], [logs] and [clock]
  /// (the app's clock, a new `SystemClock` by default); [exitOnCtrlC],
  /// [stopOnCtrlZ], [restCursor] and [screenReader] are as [runApp] takes
  /// them. [run] runs an app on it. `startTime` is what [now] is when
  /// [clock] reads zero, which a test fixes; null (the default) leaves
  /// [now] the system's time.
  ///
  /// [environment] is what the app reads its variables from, null (the
  /// default) for the process's: given to its `TwkApp` (`TWK_LOG`,
  /// `TWK_DEBUG`'s `frames`, `timeline`, `logs`, `rainbow`, `relayout`),
  /// and here `TWK_SCREEN_READER` (when [screenReader] is null), the rest
  /// of `TWK_DEBUG` ([DebugAids]) and the editor's `TWK_EDITOR`, `VISUAL`
  /// and `EDITOR`, all of them from `TwkApp.environment`. Null, the
  /// terminal's settings (`TerminalInfo.settings`: `TWK_SCREEN_READER`
  /// and `TWK_DEBUG` of a terminal of the process's, such as an editor's
  /// `twk shell`) take the place of the process's values, so the terminal
  /// switches the screen reader and the debug aids; given, it is the
  /// whole of it. A test passes `const {}`, and turns a debug aid on
  /// through [debug] or [screenReader]; so does a server of apps to
  /// others, as twk_ssh's `serveSsh` does, whose clients are not to turn
  /// the server's debug aids on. [assertsEnabled] is whether the
  /// program runs with asserts, null (the default) as it does
  /// ([debugAssertsEnabled]); off, in a debug run ([kDebugMode]: not a
  /// profile or release build, whose advice to run with asserts is of no
  /// use), one info line says so in the app's log.
  /// [debugMode] is for a test to play the other builds. A test passes
  /// [assertsEnabled] to see that line, which a test run, with asserts,
  /// never gets. [onError] is as [runApp] takes it.
  AppBinding(
    TerminalBackend terminal, {
    Viewport? viewport,
    int maxFps = 60,
    int? maxInputFps,
    int? maxInlineRows,
    bool clearInlineOnExit = false,
    LogSink? logs,
    this.exitOnCtrlC = true,
    this.stopOnCtrlZ = true,
    this.restCursor = true,
    Clock? clock,
    this._startTime,
    bool? screenReader,
    Map<String, String>? environment,
    bool? assertsEnabled,
    @visibleForTesting bool debugMode = kDebugMode,
    this.onError,
  }) : twkApp = TwkApp(
         terminal,
         viewport: viewport,
         maxFps: maxFps,
         maxInputFps: maxInputFps,
         maxInlineRows: maxInlineRows,
         clearInlineOnExit: clearInlineOnExit,
         logs: logs,
         clock: clock,
         environment: environment,
       ),
       _screenReader = screenReader ?? false {
    if (screenReader == null) {
      _screenReader = _readerAsked(twkApp.environment);
    }
    twkApp.owner.onError = _renderFailed;
    twkApp.owner.onObjectLog = _renderLogged;
    debug = DebugAids._(this);
    if (debugMode && !(assertsEnabled ?? debugAssertsEnabled)) {
      twkApp.logs.add(
        LogRecord(
          DateTime.now(),
          LogLevel.info,
          'Asserts are off, so the checks of the framework (the layout '
          'contract, overflow warnings) do not run: `twk run` or '
          '`dart run --enable-asserts` runs the app with them.',
        ),
      );
    }
  }

  /// Whether `TWK_SCREEN_READER` in [environment] asks for the
  /// screen-reader mode.
  static bool _readerAsked(Map<String, String> environment) =>
      environment['TWK_SCREEN_READER'] == '1';

  /// The binding of the app [context] is in; a [StateError] if there is
  /// none.
  static AppBinding of(BuildContext context) =>
      maybeOf(context) ??
      (throw StateError(
        'no app above ${context.widget.runtimeType}: runApp runs one',
      ));

  /// The binding of the app [context] is in, if it is in one.
  static AppBinding? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_Scope>()?.binding;

  /// Starts a timer that calls [callback] after [duration] on the app's
  /// clock, in the zone its frames run in (an error the callback throws ends
  /// the app, as one of a frame's), wherever it is called from: a
  /// test's body, outside the fake clock's zone, gets a timer of the clock that
  /// `pump` and `elapse` move, as a widget's own code does. Every timer
  /// the library starts goes through it or [startPeriodic], none through
  /// `Timer` itself, but the polls of `tailFile` and
  /// `LogController.followFile`, which run on real time (their docs say so).
  ///
  /// A timer started when a widget is built or mounted (an animation,
  /// `useInterval`, a `MouseRegion`'s) is quiet where no app is above: a
  /// `Cli`'s `widgetLines` prints the first frame. A timer started by a
  /// user action (a long press or double tap, a tooltip's wait, a toast's
  /// time, a key sequence's timeout, the edge scroll and multi-click of a
  /// selection or a field, a `DirectoryTree`'s refresh after a change on
  /// disk) needs an app above the widget, `runApp` or a `Cli`, and
  /// [AppBinding.of] throws a [StateError] saying so where there is none:
  /// without an app there is no input, so only a hand-made tree reaches
  /// one.
  Timer startTimer(Duration duration, void Function() callback) =>
      twkApp.clock.timer(duration, _zone.bindCallbackGuarded(callback));

  /// Starts a timer that calls [callback] every [period], on the app's
  /// clock and in the zone the app runs in, as [startTimer] does.
  Timer startPeriodic(Duration period, void Function(Timer) callback) =>
      twkApp.clock.periodic(period, _zone.bindUnaryCallbackGuarded(callback));

  /// Told of every error the binding reports, in addition to what happens
  /// to it: see [ErrorReporter]. Null (the default) tells no one.
  final ErrorReporter? onError;

  /// What runs the frames.
  final TwkApp twkApp;

  /// Ctrl+C that no focus node or [InputListener] takes quits.
  final bool exitOnCtrlC;

  /// Ctrl+Z that no focus node or [InputListener] takes stops the app for
  /// the shell it was started from, as Ctrl+Z stops a program in cooked
  /// mode: the shell has the terminal as it was before the app took it
  /// until `fg` continues the app, which takes it back and draws it again
  /// (`TwkApp.suspendToShell`). Only on the process's own terminal on a
  /// POSIX system (`Terminal.stopsForShell`); elsewhere Ctrl+Z is a key
  /// that does nothing.
  final bool stopOnCtrlZ;

  /// Whether the terminal's cursor, while no caret shows it, rests on what
  /// has the focus on the whole screen (`Presenter.restsCursor`), the cell
  /// the focused widget gives by `restCursor`, as it does by default:
  /// iTerm2's cursor guide keeps still on it, macOS zoom, a screen reader
  /// and a braille display follow it. It costs a move of the cursor a
  /// frame that writes, a few bytes; off, a frame leaves it where it wrote
  /// last, for a link where each byte counts.
  final bool restCursor;

  /// The focus of the app: which node gets the keys first.
  late final focusManager = FocusManager(onFlushScheduled: _focusChanged);

  /// The debug aids: the frame overlay, the log console, the repaint
  /// rainbow and the relayout highlight, and the keys that turn them on.
  late final DebugAids debug;

  /// The screen mode of the terminal: with a viewport (`TwkApp.viewport`)
  /// the screen it is on.
  ScreenMode get mode => twkApp.terminal.info.alternateScreen
      ? ScreenMode.fullscreen
      : ScreenMode.inline;

  /// The order the app's text is drawn in (`PipelineOwner.textOrder`):
  /// [TextOrder.visual] where the app puts right-to-left text in the order
  /// it reads, [TextOrder.logical] where the terminal reorders it itself,
  /// as the terminal was opened with or found to need (`TerminalInfo.bidi`:
  /// visual for a terminal that does no bidi or was put in its explicit
  /// mode, logical for Konsole, mlterm, Terminal.app, PuTTY and plain
  /// output; [runApp]'s `bidi` chooses).
  TextOrder get textOrder => twkApp.owner.textOrder;

  /// Whether the app is read out as lines of text, for a screen reader,
  /// instead of drawn: no boxes, borders or columns, a line of plain text
  /// for each node of its [semantics] (`button OK`, `checkbox Remember me,
  /// checked`, see [SemanticsNode.lines]), from the top of the screen or
  /// the region, a line longer than the screen's width broken at a blank
  /// where it has one that fits. The focused node's line is in reverse
  /// video, the terminal's cursor at its end, or at the end of the last
  /// line when no node is focused. A frame whose build or layout changed
  /// the lines or moved the focus writes those that changed; a line is
  /// not written again while it stays the same. In the inline mode the
  /// region is as tall as the lines, within its limits; with more lines
  /// than it has rows, it shows those around the focused line. The app is
  /// laid out as it would be, as tall as the region would be in the inline
  /// mode, but not painted; the terminal keeps the mouse, and the debug
  /// panels are drawn over the lines as over the app.
  ///
  /// Set from the next frame on: turned off, the app is laid out and
  /// painted again, all of it.
  bool get screenReader => _screenReader;
  bool _screenReader;

  set screenReader(bool on) {
    if (on == _screenReader) {
      return;
    }
    _screenReader = on;
    if (!on) {
      // the view lays the app out and paints it again, all of it
      _view.read(null);
      twkApp.screen.presenter.cursorVisible = false;
    }
    _trackMouse();
    // the region fits what it shows now; this asks for a frame too
    twkApp.shrinkRegion();
  }

  /// The semantics of the app as its widgets are now, the primary focus's
  /// node focused ([SemanticsNode.of]); none before the first frame.
  SemanticsNode get semantics {
    final root = _root;
    return root == null
        ? const SemanticsNode()
        : SemanticsNode.of(root, focus: focusManager.primaryFocus);
  }

  /// Reads the app out for the frame ([screenReader]): lays it out first,
  /// so that what its layout builds (the items of a list) is read too.
  void _read() {
    final app = twkApp;
    final screen = app.screen;
    final info = app.terminal.info;
    final max = app.maxInlineRows;
    final rows = app.terminal.height;
    _view.appRows = app.viewport != null
        ? screen.height
        : info.alternateScreen || max == null || max > rows
        ? rows
        : max;
    app.owner.flushLayout(screen.width, screen.height);
    final semantics = this.semantics;
    final fewer = _view.read(
      semantics.lines,
      focused: semantics.focusedLine,
      width: screen.width,
      segmenter: app.owner.segmenter,
    );
    if (fewer) {
      app.shrinkRegion();
    }
  }

  // routes the mouse, and counts what it is to report
  late final _mouse = MouseTracker(twkApp.owner.hitTest, _mouseFailed)
    ..cellPixels = () => switch (twkApp.terminal) {
      // the live size: a font change moves it, the probe's does not
      final MouseTrackingBackend terminal => terminal.cellPixels,
      _ => null,
    };

  late final _owner = BuildOwner(
    onBuildScheduled: _scheduleBuild,
    onBuildError: _buildFailed,
  );

  // the root of the render tree, which the app's render objects go under
  late final _view = _RenderView(
    inline: mode == ScreenMode.inline && twkApp.viewport == null,
  );

  // the elements built so far, as of the end of the last frame, and in it
  var _rebuildsSeen = 0;
  var _rebuilt = 0;

  RootElement? _root;

  // what the first build mounts
  Widget? _first;

  // the next frame builds
  var _buildScheduled = false;

  // a build runs, which settles the focus when it is done
  var _building = false;

  // the listeners in the order they were mounted; while an event goes
  // through them ([_listenersShared]) a change replaces the list instead
  var _listeners = <_InputListenerState>[];
  var _listenersShared = false;

  /// [_listeners], to be changed.
  List<_InputListenerState> get _ownListeners {
    if (_listenersShared) {
      _listeners = List.of(_listeners);
      _listenersShared = false;
    }
    return _listeners;
  }

  // what the app is under, and what shows it
  // (COLORFGBG's guess where the terminal tells nothing, not known: it
  // picks the terminal theme's greys, never twk's own theme)
  late Brightness _brightness =
      twkApp.terminal.info.brightness ??
      twkApp.terminal.info.declaredBrightness ??
      Brightness.dark;

  // whether the terminal said what its background is
  late var _brightnessKnown = twkApp.terminal.info.brightness != null;

  // the default background and text color the terminal told, 0xRRGGBB
  late int? _background = twkApp.terminal.info.backgroundRgb;
  late int? _foreground = twkApp.terminal.info.foregroundRgb;
  late int? _cursor = twkApp.terminal.info.cursorRgb;

  // the entries of the 16 colors the terminal told, RGB by index; a new
  // map at each report, so that TerminalBrightness tells it changed
  late Map<int, int> _palette = twkApp.terminal.info.palette;
  _BrightnessState? _brightnessState;

  // what the debug panels are painted in
  ThemeData get _theme => switch (_background) {
    final background? => ThemeData.terminalOn(
      background,
      foreground: _foreground,
      cursor: _cursor,
      palette: _palette,
    ),
    null => ThemeData.terminal(_brightness),
  };

  /// Runs [app] until [quit], then unmounts it: the states of its widgets
  /// are disposed, and the frame callbacks still waiting are dropped. An
  /// error that ends the app first unmounts it the same way, once the
  /// terminal is restored, and is then thrown; one a state's dispose
  /// throws meanwhile goes to the log of [twkApp] (`TwkApp.logs`), the
  /// first error being the one thrown.
  Future<void> run(Widget app) async {
    try {
      await _run(app);
    } finally {
      _runEnd.complete();
    }
  }

  // completed once run has ended and the tree is unmounted
  final _runEnd = Completer<void>();

  Future<void> _run(Widget app) async {
    attachRootWidget(app);
    _zone = Zone.current;
    _running = true;
    _runningApps.add(this);
    if (!_registered) {
      _registered = true;
      registerServiceExtensions();
    }
    try {
      await twkApp.run(
        _view,
        _dispatch,
        beforeLayout: _beforeLayout,
        beforePresent: _beforePresent,
        afterPresent: _afterPresent,
      );
    } on Object catch (error, stack) {
      _ended();
      try {
        // a widget's error was told at the throw
        if (error is! WidgetError) {
          _report(error, stack, ErrorOrigin.uncaught, null);
        }
        try {
          _unmount();
        } on Object catch (error, stack) {
          // outside the app's zone now: into its log by hand
          twkApp.logs.add(
            LogRecord(
              DateTime.now(),
              LogLevel.error,
              'a state failed to dispose as the app ended with an error',
              error: error,
              stack: stack,
            ),
          );
        }
      } finally {
        // after what the end logged, the hook's error and the states'
        // dispose among it, which a driver is still to be told of
        debug._dispose();
      }
      rethrow;
    }
    _ended();
    try {
      _unmount();
    } finally {
      debug._dispose();
    }
  }

  // run has ended, whichever way: no frame callback is called any more
  void _ended() {
    _running = false;
    _over = true;
    _runningApps.remove(this);
    _callbacks.clear();
    _postFrame.clear();
    frameWork.close();
    _framing = false;
    _waitForDue();
  }

  // the tree after run: unmounted, its states disposed
  void _unmount() {
    if (_root != null) {
      _show(null);
      _build();
      _owner.finalizeTree();
    }
  }

  /// Shows [app] in place of the app shown before from the next frame on:
  /// elements whose widgets match keep their state, as in any rebuild.
  void attachRootWidget(Widget app) {
    final scope = _Brightness(
      this,
      child: _mouse.scope(
        FocusScope(
          node: focusManager.rootScope,
          child: AppClock(startTimer, child: _Scope(this, child: app)),
        ),
      ),
    );
    if (_root == null) {
      _first = scope;
      _buildScheduled = true;
    } else {
      _show(scope);
    }
  }

  /// Ends [run].
  void quit() => twkApp.quit();

  // ext.twk.teardown: the app ended for a hot restart in its process,
  // runApp kept from returning
  Future<Map<String, Object?>> _teardown() async {
    _tornDown = true;
    quit();
    await _runEnd.future;
    return const {};
  }

  // whether an app of this isolate was torn down (ext.twk.teardown)
  static var _tornDown = false;

  /// The wall time of the app. In an app, the system's (`DateTime.now()`),
  /// whatever the system does to it: a sleep, a time set. Given a
  /// `startTime`, as a test is, that time when the app's clock
  /// ([TwkApp.clock]) read zero, moved on by what the clock reads now: the
  /// fake clock moves it as it moves the frames, so what is drawn of the
  /// time (a clock, today in a `Calendar`, "3 s ago") is the same on every
  /// run. Not the system's clock moved on by the app's, which on Linux and
  /// macOS stands still while the computer sleeps. Read it instead of
  /// `DateTime.now()` in a widget.
  ///
  /// ```dart
  /// String clock(BuildContext context) {
  ///   final now = AppBinding.of(context).now();
  ///   return '${now.hour}:${now.minute.toString().padLeft(2, '0')}';
  /// }
  /// ```
  DateTime now() => _startTime?.add(twkApp.clock.elapsed) ?? DateTime.now();
  final DateTime? _startTime;

  /// Handles a press of [combo] as one the terminal sent: given to the
  /// nodes of the focus's [FocusManager.keyPath] and what is past them, so
  /// a `KeyBindings` or `Shortcuts` on the path does what the key is bound
  /// to there, a field types it, Tab moves the focus. The keys of a
  /// sequence are pressed one at a time, `ctrl+x` then `ctrl+s`. For a
  /// callback of an event, as a tap on a hint of a bar of one's own
  /// ([FocusManagerKeys.activeKeys]); not for a build.
  ///
  /// ```dart
  /// void save(BuildContext context) =>
  ///     AppBinding.of(context).pressKey(KeyCombo.parse('ctrl+s'));
  /// ```
  void pressKey(KeyCombo combo) {
    final shifted = combo.modifiers & Mod.shift != 0;
    _dispatch(
      KeyEvent(
        combo.code,
        // a capital letter as a terminal sends it
        char: shifted ? combo.char.toUpperCase() : combo.char,
        modifiers: combo.modifiers,
      ),
    );
  }

  /// Shows [notification] where the terminal is known to show one
  /// (`TerminalInfo.notifications`), through tmux or screen:
  /// [WindowBackend.notify] of the terminal ([Terminal.notify], or
  /// [HeadlessTerminal.notify] in a test, or a backend that wraps one and
  /// passes it on). Returns its id, which [closeNotification] takes; null
  /// on a backend that is no [WindowBackend], where nothing is shown.
  ///
  /// [onActivated] runs when the notification is clicked, where that is
  /// told (`TerminalInfo.reportsNotificationClicks`: OSC 99 of kitty,
  /// Konsole 24.12 on, foot 1.18 on, and the desktop's service over
  /// D-Bus), once; it is kept for the [maxActivationWaits] notifications
  /// shown last, and only for one that was shown. Without it no click is
  /// asked for: a terminal would also tell one after the app ended, into
  /// the shell.
  String? notify(
    DesktopNotification notification, {
    VoidCallback? onActivated,
  }) {
    if (twkApp.terminal case final WindowBackend terminal) {
      final reports = terminal.info.reportsNotificationClicks;
      final id = terminal.notify(
        notification,
        reportActivation: onActivated != null && reports,
      );
      if (id != null) {
        if (onActivated != null && reports) {
          _activations
            ..remove(id)
            ..[id] = onActivated;
          if (_activations.length > maxActivationWaits) {
            _activations.remove(_activations.keys.first);
          }
        } else {
          // replacement without onActivated (or without click reporting) drops
          // any stale callback kept for this id
          _activations.remove(id);
        }
      }
      return id;
    }
    return null;
  }

  /// Takes the notification of [id] ([notify]'s) down where it is still
  /// shown and the terminal can ([WindowBackend.closeNotification]), and
  /// forgets its [notify]'s `onActivated`.
  void closeNotification(String id) {
    _activations.remove(id);
    if (twkApp.terminal case final WindowBackend terminal) {
      terminal.closeNotification(id);
    }
  }

  /// How many notifications' `onActivated` ([notify]) are kept, the
  /// oldest forgotten first.
  static const maxActivationWaits = 32;

  /// What runs when the notification of each id is clicked, oldest first.
  final _activations = <String, VoidCallback>{};

  /// Has the app take up its code as a hot reload changed it (`twk run`,
  /// `ext.twk.reassemble`): the next frame rebuilds every element, each
  /// state kept as in any rebuild and told with [State.reassemble], lays out
  /// and paints every render object again and writes all of the screen again.
  void reassemble() {
    void relayout(RenderObject o) {
      o
        ..markNeedsLayout()
        ..visitChildren(relayout);
    }

    _root?.reassemble();
    // each object laid out repaints
    relayout(_view);
    twkApp.screen.presenter.invalidate();
  }

  /// The service extensions the app answers ([callServiceExtension]).
  static const serviceExtensions = [
    'ext.twk.tree',
    'ext.twk.properties',
    'ext.twk.layout',
    'ext.twk.select',
    'ext.twk.find',
    'ext.twk.hitTest',
    'ext.twk.highlight',
    'ext.twk.flags',
    'ext.twk.reassemble',
    'ext.twk.log',
    'ext.twk.status',
    'ext.twk.clock',
    'ext.twk.teardown',
  ];

  /// The version of the shape of what [callServiceExtension] answers: an
  /// answer that a client reading this one would misread comes with
  /// another.
  static const int serviceExtensionsVersion = Inspector.version;

  /// Answers the service extension [method], one of [serviceExtensions],
  /// called with [parameters] (strings, as the VM service passes them),
  /// about this app: a JSON object whose `version` is
  /// [serviceExtensionsVersion]. Or an error whose details are a JSON
  /// object with a `message`: [ServiceExtensionResponse.invalidParams] for
  /// a parameter missing or malformed,
  /// [ServiceExtensionResponse.extensionError] for an id that names no
  /// node of the app.
  ///
  /// A node of the trees, an element or a render object, is named by its
  /// id: a positive int given to it the first time an answer names it, and
  /// kept by it while it is in the tree, an element through its rebuilds;
  /// one sequence for both kinds, never given twice in a run.
  ///
  /// * `ext.twk.tree`: the element tree, or with `tree=render` the render
  ///   tree, from its root: `tree` (`element` or `render`), `root` (null
  ///   before the first frame) and, in the element tree, `app`, the id of
  ///   the element of the app's widget, below the binding's own. A node,
  ///   as [Element.describe] and `RenderObject.describe` describe it:
  ///   `id`; `name`, the type of its widget or render object; `key`, if
  ///   any; `properties`, each a `value` after its `name`, if any; `size`
  ///   (`width`, `height`) once laid out; `flags`, by [DiagnosticsFlag]
  ///   name; an element's `render`, the id of its render object or of the
  ///   nearest below it, a render object's `element`, the id of the element
  ///   whose it is, if any; an element's `build`, the type whose `build`
  ///   method makes its child, for that of a [StatelessWidget] (the
  ///   widget's type) or of a [StatefulWidget] (its [State]'s): what a
  ///   tool looks for in the app's code to find where a widget was made,
  ///   as twk keeps no creation locations (its widgets' constructors are
  ///   `const`, and run no code); and `children`.
  /// * `ext.twk.properties`, `id`: that node as the tree has it, without
  ///   `children`.
  /// * `ext.twk.layout`, `id`: the layout of its render object, an
  ///   element's as in the tree: `id`, `render` and `name`, its type; once
  ///   laid out, its `constraints` (`minWidth`, `maxWidth`, `minHeight`,
  ///   `maxHeight`, null for no limit) and `size`; `offset` (`x`, `y`) in
  ///   its parent and `global`, on the screen (of the inline region).
  /// * `ext.twk.select`, `x`, `y`: what is at that cell of the screen (of
  ///   the inline region) by a hit test of the last frame: `id`, the
  ///   deepest element whose render object is hit there, null for none;
  ///   `path`, the ids of the elements from the root down to it; `render`,
  ///   those of the render objects hit, the deepest first. With `cursorY`,
  ///   the row of the terminal's cursor in the rows `y` counts, `y` is a
  ///   row of the terminal's screen, for a tool that sees that screen but
  ///   not where the inline region is on it: the row that far from the
  ///   cursor's in the region (`Presenter.cursorRow`), or `y` itself where
  ///   the app does not know where its cursor is.
  /// * `ext.twk.find`, `finder`: the elements of the app's widget and
  ///   below it that a finder ([ElementFinder]) finds, as JSON in the
  ///   parameter: `frame`, the number of frames the app has run, `count`,
  ///   and `matches` in the order of the tree, each with `id`, `type` (its
  ///   widget's `runtimeType`), `key` (as the tree has it, or null), `text`
  ///   (the whole of a `Text`'s, not cut at the tree's 24 columns; null for
  ///   any other widget), `rect` (the cells of its render object, null
  ///   before it is laid out) and `shown` (the part of them the screen
  ///   shows, `shown`, null for none), each a rectangle of `x`, `y`,
  ///   `width` and `height`. A `finder` that is none of the kinds is
  ///   [ServiceExtensionResponse.invalidParams]; a `node` of it that has
  ///   left the tree is [ServiceExtensionResponse.extensionError].
  /// * `ext.twk.layout` also answers `shown`, as `ext.twk.find` does.
  /// * `ext.twk.hitTest`, `x`, `y` (and `cursorY`, as `ext.twk.select`
  ///   takes it): what a click at that cell reaches: `frame`, `cell` (`x`
  ///   and `y`, in the rows of the screen of the app), `takenBy`, `pick`
  ///   while the pick of `ext.twk.flags` takes the mouse, `console` where
  ///   the open console does, else null (the tree gets it); `path`, the
  ///   elements that own the render objects hit, the deepest first, each
  ///   `id`, `type` and `render`; `listeners`, the `Listener`s among them,
  ///   and those given by `listenOver`, with a callback, the deepest first,
  ///   each with `render`, `type`, `callbacks` (`down`, `up`, `hover`,
  ///   `drag`, `scroll`) and `over` for one that listens over another
  ///   render object; and `absorbedBy`, the render object of the
  ///   `AbsorbPointer` that takes the press, null for none. It calls no
  ///   callback and moves no hover.
  /// * `ext.twk.highlight`, `id`: has the render object of that node, as
  ///   in `ext.twk.layout`, outlined ([DebugAids.highlight]), or, without
  ///   `id`, none: `id`, null for none, and `render`.
  /// * `ext.twk.flags`: the debug aids ([DebugAids]) `overlay`, `console`
  ///   (open), `rainbow`, `relayout`, `keys`, `select` (a pick of a node
  ///   on the screen, whose cell comes as the event `twk.select`),
  ///   `selectMany` (the pick going on after a cell picked,
  ///   [DebugAids.selectMany]) and `treeEvents` (the event
  ///   `twk.treeChanged` after each frame that built,
  ///   [DebugAids.treeEvents]), `frameEvents` (the events `twk.frame` and
  ///   `twk.input` a driver syncs on, and `twk.scheduled` of a driven app,
  ///   [DebugAids.frameEvents]), and
  ///   `framesInRow` (`TwkApp.framesInRow`,
  ///   which the app is built with), each true or false; any of the first
  ///   eight passed as a parameter, `true` or `false`, is set first.
  /// * `ext.twk.status`: where the app is, as `twk.frame` says it
  ///   ([DebugAids.frameEvents]) without `drawn`: `frame`, `size`,
  ///   `inputRead` (sampled now), `outputWritten`, `inputPending`,
  ///   `scheduled`, `frameDue`, `time`, `nextDue` (null) and `quitting`
  ///   (`TwkApp.quitting`). It changes nothing, and answers whether
  ///   `frameEvents` is on or not: the baseline a driver starts from.
  /// * `ext.twk.clock`, `op` (`status`, the default, `advance` with `by`,
  ///   `advanceTo` with `to`, `next`; microseconds) and `describe`: where
  ///   the app's clock stands: `ext.twk.status` with `driven` (the clock is
  ///   a [DrivenClock], as a driver of the app, `TWK_DRIVEN`, makes it),
  ///   `timers`, `quiet` and, with `describe=true`, the timers; null for
  ///   the last three on real time, where the other ops are refused. The
  ///   ops move a driven clock, firing the timers in due order, each
  ///   timer's microtasks and a running frame awaited after it; one call at
  ///   a time.
  /// * `ext.twk.teardown`: ends the app as [quit] does, for a hot restart
  ///   in its process (a tool runs its `main` again in a new isolate of
  ///   the same group): its states are disposed and the terminal handed
  ///   back, and [runApp] then never returns, so what `main` does after it
  ///   does not run. It answers once the app has ended.
  /// * `ext.twk.reassemble`: [reassemble]s the app, after a hot reload of
  ///   its code; it answers `frame` (the frames run) and `frameDue`, which
  ///   a driver moves a driven clock to.
  /// * `ext.twk.log`, `message`, `level` (`debug`, `info`, the default,
  ///   `warning` or `error`) and `error`, if any: adds that record to the
  ///   app's log (`TwkApp.logs`), where a tool that runs the app says what
  ///   it did (`twk run`), the console ([DebugAids.console]) opening on an
  ///   error; nothing else.
  Future<ServiceExtensionResponse> callServiceExtension(
    String method,
    Map<String, String> parameters,
  ) async {
    try {
      final answer = switch (method) {
        'ext.twk.clock' => await _clockCall(parameters),
        'ext.twk.teardown' => await _teardown(),
        _ => _answer(method, parameters),
      };
      return ServiceExtensionResponse.result(
        jsonEncode({'version': serviceExtensionsVersion, ...answer}),
      );
    } on _ExtensionError catch (e) {
      return e.response;
    }
  }

  /// Registers [serviceExtensions] with [register], each answering about
  /// the app that started last of those running ([callServiceExtension]),
  /// or with an error while none runs; none in [product] mode, which a
  /// program compiled by `dart compile exe` runs in, without a VM service.
  /// The first app [run] in an isolate calls it.
  @visibleForTesting
  static void registerServiceExtensions({
    bool product = kReleaseMode,
    void Function(String method, ServiceExtensionHandler handler) register =
        registerExtension,
  }) {
    if (product) {
      return;
    }
    // whatever zone the app runs in, the answers go out from the root
    Zone.root.run(() {
      for (final name in serviceExtensions) {
        register(name, _answerLast);
      }
    });
  }

  /// Posts an event of the kind given, with the data given, on the VM
  /// service's `Extension` stream, for a tool: `twk.reload` and
  /// `twk.restart` for the one that runs the app (`twk run`), `twk.select`
  /// for the one that picks a node ([DebugAids.select]), `twk.treeChanged`
  /// for one that follows the tree ([DebugAids.treeEvents]); false, posting
  /// nothing, while no client listens to that stream, as in product mode.
  /// What the hot reload keys call ([DebugAids]).
  @visibleForTesting
  static bool Function(String kind, [Map<String, Object?> data]) postEvent =
      _postEvent;

  static bool _postEvent(
    String kind, [
    Map<String, Object?> data = const <String, Object?>{},
  ]) {
    if (!developer.extensionStreamHasListener) {
      return false;
    }
    developer.postEvent(kind, data);
    return true;
  }

  // the apps running, the one started last last; the extensions are
  // registered in this isolate
  static final _runningApps = <AppBinding>[];
  static var _registered = false;

  static Future<ServiceExtensionResponse> _answerLast(
    String method,
    Map<String, String> parameters,
  ) async {
    if (_runningApps.isEmpty) {
      return const _ExtensionError.gone('no app runs').response;
    }
    return _runningApps.last.callServiceExtension(method, parameters);
  }

  late final _inspector = Inspector(
    root: () => _root,
    app: _appElement,
    hitTest: (result, x, y) => twkApp.owner.hitTest(result, x, y),
  );

  Map<String, Object?> _answer(String method, Map<String, String> params) {
    final inspector = _inspector;
    switch (method) {
      case 'ext.twk.tree':
        final tree = params['tree'] ?? 'element';
        if (tree != 'element' && tree != 'render') {
          throw _ExtensionError.params('tree: element or render, not $tree');
        }
        return inspector.tree(render: tree == 'render');
      case 'ext.twk.properties':
        return inspector.properties(_node(params));
      case 'ext.twk.layout':
        return inspector.layout(_node(params));
      case 'ext.twk.select':
        return inspector.select(_int(params, 'x'), _selectedRow(params));
      case 'ext.twk.find':
        return _find(params);
      case 'ext.twk.hitTest':
        return _hitTest(params);
      case 'ext.twk.highlight':
        final node = params.containsKey('id') ? _node(params) : null;
        final o = debug.highlight = node == null
            ? null
            : inspector.renderObjectOf(node);
        return {
          'id': node == null ? null : inspector.idOf(node),
          if (o != null) 'render': inspector.idOf(o),
        };
      case 'ext.twk.flags':
        return debug._flags(params);
      case 'ext.twk.status':
        return debug._status();
      case 'ext.twk.reassemble':
        reassemble();
        // the frame a driven app moves its clock to, and the last that ran
        return {'frame': twkApp.framesRun, 'frameDue': twkApp.frameDue};
      case 'ext.twk.log':
        final record = _record(params);
        // the console, made now if it wasn't, opens on an error
        debug.console.sink.add(record);
        return const {};
    }
    throw ArgumentError.value(method, 'method', 'not a service extension');
  }

  var _clockMoving = false;

  /// What `ext.twk.clock` answers: the `ext.twk.status` of the app, and
  /// the clock: `driven` (its clock is a [DrivenClock]), `timers` (how many
  /// wait), `quiet` (no timer waits, no frame is asked for or runs, the
  /// input parser holds nothing: nothing happens until something is read)
  /// and, with `describe=true`, `describe`, the timers by due time. Not
  /// driven, `timers` and `quiet` are null and only `op=status` is
  /// answered.
  ///
  /// `op=advance` with `by` (microseconds), `advanceTo` with `to` and `next`
  /// (the time the next timer is due, none: stays) move the clock, firing
  /// the timers in due order. After each the zone of the root runs what it
  /// queued (a timer of zero delay and the microtasks before it) and a
  /// frame that runs ends, flush included; the app's time then is the
  /// target. One call is answered at a time.
  Future<Map<String, Object?>> _clockCall(Map<String, String> params) async {
    final op = params['op'] ?? 'status';
    final clock = twkApp.clock;
    final driven = clock is DrivenClock ? clock : null;
    if (op != 'status') {
      if (driven == null) {
        throw const _ExtensionError.params('the app is not driven');
      }
      final int target;
      switch (op) {
        case 'advance':
          final by = _int(params, 'by');
          if (by < 0) {
            throw const _ExtensionError.params('by: not negative');
          }
          target = driven.elapsedMicroseconds + by;
        case 'advanceTo':
          target = _int(params, 'to');
          if (target < driven.elapsedMicroseconds) {
            throw const _ExtensionError.params("to: not before the clock's");
          }
        case 'next':
          final due = driven.nextDue;
          target = due == null || due < driven.elapsedMicroseconds
              ? driven.elapsedMicroseconds
              : due;
        default:
          throw _ExtensionError.params(
            'op: status, advance, advanceTo or next, not $op',
          );
      }
      if (_clockMoving) {
        throw const _ExtensionError.gone('the clock is already moving');
      }
      _clockMoving = true;
      try {
        await _moveClock(driven, target);
      } finally {
        _clockMoving = false;
      }
    }
    return {
      ...debug._status(),
      'driven': driven != null,
      'timers': driven?.pendingTimers,
      'quiet': driven == null
          ? null
          : driven.pendingTimers == 0 &&
                !twkApp.scheduled &&
                !twkApp.inFrame &&
                !twkApp.inputPending,
      if (driven != null && params['describe'] == 'true')
        'describe': [
          for (final t in driven.waiting)
            {'due': t.due, 'periodic': t.periodic, 'created': t.created},
        ],
    };
  }

  Future<void> _moveClock(DrivenClock clock, int target) async {
    for (var fired = 0; clock.fireNext(target); fired++) {
      if (fired >= clock.maxFired) {
        throw _ExtensionError.gone(
          'the clock fired ${clock.maxFired} timers in one move: a timer '
          'that starts itself again with no wait?\n${clock.describeTimers()}',
        );
      }
      await _settled();
    }
    clock.moveTo(target);
    await _settled();
  }

  /// Completes once what the timer fired queued has run: the microtasks
  /// and a zero timer of the root zone behind them, the running frame's end
  /// after.
  Future<void> _settled() async {
    final done = Completer<void>();
    Zone.root.createTimer(Duration.zero, done.complete);
    await done.future;
    await twkApp.frameEnd;
  }

  /// What `ext.twk.find` answers for the finder in `finder`.
  Map<String, Object?> _find(Map<String, String> params) {
    final text =
        params['finder'] ?? (throw const _ExtensionError.params('no finder'));
    final ElementFinder finder;
    try {
      finder = ElementFinder.fromJson(
        jsonDecode(text),
        nodeOf: (id) => switch (_inspector.nodeOf(id)) {
          final Element e => e,
          _ => null,
        },
      );
    } on FormatException catch (e) {
      throw _ExtensionError.params('finder: ${e.message}');
    }
    try {
      return {'frame': twkApp.framesRun, ..._inspector.find(finder)};
      // ignore: avoid_catching_errors, a node that left the tree
    } on StateError catch (e) {
      throw _ExtensionError.gone(e.message);
    }
  }

  /// What `ext.twk.hitTest` answers for the cell `x`, `y` names.
  Map<String, Object?> _hitTest(Map<String, String> params) {
    final x = _int(params, 'x');
    final y = _selectedRow(params);
    final takenBy = debug.select
        ? 'pick'
        : debug._consoleCovers(x, y)
        ? 'console'
        : null;
    return {
      'frame': twkApp.framesRun,
      'cell': {'x': x, 'y': y},
      'takenBy': takenBy,
      ..._inspector.hitAt(x, y, _mouse.targetsAt(x, y)),
    };
  }

  /// The record `ext.twk.log` adds.
  static LogRecord _record(Map<String, String> params) {
    final message =
        params['message'] ?? (throw const _ExtensionError.params('no message'));
    final level = switch (params['level']) {
      null => LogLevel.info,
      final name =>
        LogLevel.values.asNameMap()[name] ??
            (throw _ExtensionError.params(
              'level: debug, info, warning or error, not $name',
            )),
    };
    return LogRecord(DateTime.now(), level, message, error: params['error']);
  }

  /// The row of the app's screen `ext.twk.select` names: `y`, or with
  /// `cursorY` the row that far from the cursor's.
  int _selectedRow(Map<String, String> params) {
    final y = _int(params, 'y');
    if (!params.containsKey('cursorY')) {
      return y;
    }
    final cursor = _int(params, 'cursorY');
    final row = twkApp.screen.presenter.cursorRow;
    return row < 0 ? y : y - cursor + row;
  }

  /// The node the `id` parameter names.
  Object _node(Map<String, String> params) {
    final id = _int(params, 'id');
    return _inspector.nodeOf(id) ??
        (throw _ExtensionError.gone('no node $id in the app'));
  }

  static int _int(Map<String, String> params, String name) {
    final value = params[name];
    if (value == null) {
      throw _ExtensionError.params('no $name');
    }
    return int.tryParse(value) ??
        (throw _ExtensionError.params('$name: an int, not $value'));
  }

  /// The element of the app's widget, below the binding's own.
  Element? _appElement() {
    Element? e = _root;
    while (e != null && e.widget is! _Scope) {
      Element? next;
      e.visitChildren((c) => next ??= c);
      e = next;
    }
    Element? app;
    e?.visitChildren((c) => app ??= c);
    return app;
  }

  /// The time of the frame running, or of the last one between frames, on
  /// the app's clock ([TwkApp.clock]) as it started; zero before the first.
  @override
  Duration get frameTime => _frameTime;
  Duration _frameTime = Duration.zero;

  /// How many frames have begun: what a widget that keeps what it found in
  /// the layout between events looks at, as the layout changes in frames
  /// alone.
  @internal
  int get framesBegun => _framesBegun;
  var _framesBegun = 0;

  /// Calls [callback] once, at the start of a frame before its build, with
  /// the frame's time ([frameTime]), and asks for that frame: the next one,
  /// or with [at] the first at or after that time on the app's clock. A
  /// timer asks for it then: one for all the callbacks that wait for a
  /// time, none while none does. A callback scheduled while they are
  /// called waits for the next frame, and one scheduled once [run] has
  /// ended is dropped. One that throws ends the app with the error, as an
  /// error of the app's code does: [run] throws it, its states disposed.
  /// Returns the id [cancelFrameCallback] takes.
  @override
  int scheduleFrameCallback(FrameCallback callback, {Duration? at}) {
    final id = ++_lastCallback;
    if (_over) {
      return id;
    }
    final due = at?.inMicroseconds;
    _callbacks[id] = (callback, due);
    // before run, the first frame calls it or starts its timer
    if (_running) {
      if (due == null || due <= twkApp.clock.elapsedMicroseconds) {
        twkApp.requestFrame();
      } else if (_dueTimer == null || due < _dueAt) {
        _waitForDue();
      }
    }
    return id;
  }

  /// Calls [callback] once, at the end of a frame, once it is laid out,
  /// painted and written, with the frame's time ([frameTime]): where what
  /// the frame laid out (a size, a place) is read and acted on, a change
  /// made there built by the next frame. Added while a frame builds or lays
  /// out, it is called at the end of that frame; between frames it asks for
  /// one, and while the callbacks of a frame are called it waits for the
  /// next. One added once [run] has ended is dropped. A callback that throws
  /// ends the app with the error, as one of [scheduleFrameCallback] does.
  ///
  /// The width of what `context` builds, once it is laid out:
  ///
  /// ```dart
  /// void logWidth(BuildContext context) =>
  ///     AppBinding.of(context).addPostFrameCallback((_) {
  ///       print(context.findRenderObject()?.width);
  ///     });
  /// ```
  void addPostFrameCallback(FrameCallback callback) {
    if (_over) {
      return;
    }
    _postFrame.add(callback);
    if (_running && (!_framing || _callingPostFrame)) {
      twkApp.requestFrame();
    }
  }

  // the callbacks added for the end of a frame, in the order they were
  // added; a frame runs, from its start to the end of its callbacks; those
  // are being called
  var _postFrame = <FrameCallback>[];
  var _framing = false;
  var _callingPostFrame = false;

  /// Calls the callbacks added for the end of this frame.
  void _callPostFrameCallbacks() {
    if (_postFrame.isEmpty) {
      return;
    }
    final callbacks = _postFrame;
    _postFrame = [];
    final time = _frameTime;
    _callingPostFrame = true;
    try {
      for (final callback in callbacks) {
        callback(time);
      }
    } finally {
      _callingPostFrame = false;
    }
  }

  /// The queue of background work run between frames, a slice of
  /// [FrameWorkScheduler.unitsPerFrame] units after each frame is painted
  /// and written, and another frame asked for while work is left. The queue
  /// ends with [run]: its jobs are cancelled, no timer of its own.
  late final frameWork = FrameWorkScheduler(
    onWork: _frameForWork,
  );

  // a frame for the work that waits: none is needed while a frame is going
  // on that has not reached the work yet, it runs it
  void _frameForWork() {
    if (_running && (!_framing || frameWork.isStepping)) {
      twkApp.requestFrame();
    }
  }

  /// Calls the callback [id] names ([scheduleFrameCallback]) at no frame;
  /// an id called already or cancelled is ignored.
  @override
  void cancelFrameCallback(int id) {
    if (_callbacks.remove(id)?.$2 != null) {
      _waitForDue();
    }
  }

  // the frame callbacks waiting by id, in the order they were scheduled,
  // each with the time it waits for, in microseconds
  final _callbacks = <int, (FrameCallback, int?)>{};
  var _lastCallback = 0;

  // asks for the frame of the earliest callback that waits for a time, at
  // _dueAt
  Timer? _dueTimer;
  var _dueAt = 0;

  // the frame callbacks are being called
  var _callingBack = false;

  // run runs: the zone the app runs in, where the timers start: the one run
  // is called in until the first frame, then the one the frames run in, where
  // an error ends the app
  var _running = false;
  // run has ended: a callback added now is dropped, not held for ever
  var _over = false;
  Zone _zone = Zone.current;

  // what the frame callbacks' passes through the map read and write: fields
  // and tear-offs made once, so that no iterator, list or closure is made
  // for a frame
  final _dueIds = <int>[];
  var _passNow = 0;
  int? _passFirst;
  late final void Function(int, (FrameCallback, int?)) _collectDue = _collect;
  late final void Function(int, (FrameCallback, int?)) _findFirst = _earliest;

  void _collect(int id, (FrameCallback, int?) entry) {
    final at = entry.$2;
    if (at == null || at <= _passNow) {
      _dueIds.add(id);
    }
  }

  void _earliest(int id, (FrameCallback, int?) entry) {
    final at = entry.$2;
    final first = _passFirst;
    if (at != null && (first == null || at < first)) {
      _passFirst = at;
    }
  }

  /// Calls the callbacks due at [now], the frame's time.
  void _callFrameCallbacks(int now) {
    _passNow = now;
    _dueIds.clear();
    _callbacks.forEach(_collectDue);
    final time = _frameTime;
    // what they change is built by this frame
    _callingBack = true;
    try {
      for (var i = 0; i < _dueIds.length; i++) {
        // one called before may have cancelled it
        _callbacks.remove(_dueIds[i])?.$1(time);
      }
    } finally {
      _callingBack = false;
      _dueIds.clear();
    }
    _waitForDue();
  }

  /// Has the timer ask for a frame at the earliest time a callback waits
  /// for; stops it while none waits.
  void _waitForDue() {
    _passFirst = null;
    if (_running) {
      _callbacks.forEach(_findFirst);
    }
    final first = _passFirst;
    if (_dueTimer != null && first == _dueAt) {
      return;
    }
    _dueTimer?.cancel();
    _dueTimer = null;
    if (first != null) {
      _dueAt = first;
      final wait = first - twkApp.clock.elapsedMicroseconds;
      _dueTimer = twkApp.clock.timer(
        Duration(microseconds: wait > 0 ? wait : 0),
        _zone.bindCallbackGuarded(_due),
      );
    }
  }

  void _due() {
    _dueTimer = null;
    twkApp.requestFrame();
  }

  void _show(Widget? scope) {
    _root = RootWidget(child: _View(this, child: scope)).attach(_owner, _root);
  }

  void _scheduleBuild() {
    _buildScheduled = true;
    if (!_callingBack) {
      twkApp.requestFrame();
    }
  }

  // the TwkApp runs it at the start of each frame
  void _beforeLayout() {
    _zone = Zone.current;
    final micros = twkApp.clock.elapsedMicroseconds;
    final now = Duration(microseconds: micros);
    _framing = true;
    if (debug._frameEvents) {
      debug._frameBegins();
    }
    _frameTime = now;
    _framesBegun++;
    if (_callbacks.isNotEmpty) {
      _callFrameCallbacks(micros);
    }
    if (_buildScheduled) {
      _buildScheduled = false;
      _build();
    }
    if (_screenReader) {
      _read();
    }
  }

  void _focusChanged() {
    if (!_building) {
      _scheduleBuild();
    }
  }

  // the builds after the first in a frame that settle the focus; what is
  // left waits for the next frame
  static const _focusBuilds = 3;

  void _build() {
    _building = true;
    try {
      final first = _first;
      if (first != null) {
        _first = null;
        _show(first);
      }
      final focus = focusManager;
      _owner.buildScope(focus.flush);
      for (var i = 0; i < _focusBuilds && focus.needsFlush; i++) {
        _owner.buildScope(focus.flush);
      }
    } finally {
      _building = false;
    }
    if (focusManager.needsFlush) {
      _scheduleBuild();
    }
    _trackMouse();
  }

  // the TwkApp runs it once each frame is painted, before it is written:
  // the hidden cursor rests on what has the focus (`restCursor`), where a
  // terminal that marks its row (iTerm2's cursor guide) or follows it
  // (macOS zoom) shows the focus, not where the frame wrote last
  void _beforePresent() {
    final presenter = twkApp.screen.presenter..restsCursor = restCursor;
    if (presenter.cursorVisible || !restCursor) {
      return;
    }
    // a scope's own focus is no widget's: what is in it is not focused
    final node = focusManager.primaryFocus;
    final focused = node is FocusScopeNode
        ? null
        : node?.context?.findRenderObject();
    // with nothing focused on the screen, at home: not on a caret's cell
    // the focus has left
    final (x, y) = restingCell(presenter, focused) ?? (0, 0);
    presenter
      ..cursorX = x
      ..cursorY = y;
  }

  // the TwkApp runs it at the end of each frame
  void _afterPresent() {
    _owner.finalizeTree();
    _trackMouse();
    _mouse.afterFrame();
    TerminalStatus.ofBinding(this).showPointer();
    final rebuilds = _owner.rebuilds;
    _rebuilt = rebuilds - _rebuildsSeen;
    _rebuildsSeen = rebuilds;
    final overlay = debug._overlay;
    if (overlay != null) {
      debug._afterFrame(overlay);
    }
    if (_rebuilt > 0 && debug.treeEvents) {
      postEvent('twk.treeChanged', {
        'version': serviceExtensionsVersion,
        'rebuilds': _rebuilt,
      });
    }
    try {
      _callPostFrameCallbacks();
      frameWork.runFrame();
    } finally {
      _framing = false;
      if (debug._frameEvents) {
        debug._postFrame();
      }
    }
  }

  /// Has the terminal report the mouse as the mounted listeners need, all
  /// of it while a node is picked, and none of it while the app is read
  /// out.
  void _trackMouse() {
    if (twkApp.terminal case final MouseTrackingBackend terminal) {
      terminal.mouseTracking = debug.select
          ? MouseTracking.motion
          : _screenReader
          ? MouseTracking.off
          : _mouse.tracking;
    }
  }

  Never _mouseFailed(RenderObject target, Object error, StackTrace stack) {
    final path = _renderPathOf(target);
    _report(error, stack, ErrorOrigin.input, path);
    Error.throwWithStackTrace(WidgetError(error, path), stack);
  }

  /// Tells [onError] of an error, once: one it throws is logged, not
  /// reported again.
  void _report(
    Object error,
    StackTrace stack,
    ErrorOrigin origin,
    String? path,
  ) {
    final report = onError;
    if (report == null) {
      return;
    }
    try {
      report(error, stack, origin, path);
    } on Object catch (thrown, thrownStack) {
      twkApp.logs.add(
        LogRecord(
          DateTime.now(),
          LogLevel.error,
          'onError threw while told of ${origin.name} error: $error',
          error: thrown,
          stack: thrownStack,
        ),
      );
    }
  }

  Widget _buildFailed(Element element, Object error, StackTrace stack) {
    final path = _pathOf(element);
    log(
      '$path failed to build',
      level: LogLevel.error,
      error: error,
      stack: stack,
    );
    _report(error, stack, ErrorOrigin.build, path);
    return ErrorWidget(error);
  }

  void _renderFailed(
    RenderObject object,
    RenderPhase phase,
    Object error,
    StackTrace stack,
  ) {
    final doing = phase == RenderPhase.layout ? 'lay out' : 'paint';
    final path = _renderPathOf(object);
    log(
      '$path failed to $doing',
      level: LogLevel.error,
      error: error,
      stack: stack,
    );
    _report(
      error,
      stack,
      phase == RenderPhase.layout ? ErrorOrigin.layout : ErrorOrigin.paint,
      path,
    );
  }

  void _renderLogged(RenderObject source, LogRecord record) {
    twkApp.logs.add(
      LogRecord(
        record.time,
        record.level,
        '${record.message} (at ${_renderPathOf(source)})',
        error: record.error,
        stack: record.stack,
      ),
    );
  }

  /// The path of the widget whose render object [object] is; of the one
  /// whose render object it is inside, followed by its type, if none; of
  /// the one whose render object is its child, if none, for a commit that
  /// holds one of the tree's (`Static`).
  String _renderPathOf(RenderObject object) {
    // The tree's own map is kept in debug only; where it is not (release),
    // or does not have the object, the element tree is walked.
    String? path;
    assert(() {
      // an ancestor's element is not told by the map for the object's own
      // (one it does not have): only the object's own element counts
      final own = renderElements[object];
      if (own != null) {
        path = _pathOf(own);
      }
      return true;
    }(), 'keeps the render-to-element map in debug only');
    if (path != null) {
      return path!;
    }
    final elements = Map<RenderObject, Element>.identity();
    void visit(Element e) {
      if (e is RenderObjectElement) {
        elements[e.renderObject] = e;
      }
      e.visitChildren(visit);
    }

    _root?.visitChildren(visit);
    return _renderPathIn(object, elements) ?? '${object.runtimeType}';
  }

  /// [_renderPathOf] by [elements], null where it holds no element of
  /// [object], its ancestors or its children.
  String? _renderPathIn(
    RenderObject object,
    Map<RenderObject, Element> elements,
  ) {
    for (RenderObject? o = object; o != null; o = o.parent) {
      final element = elements[o];
      if (element != null) {
        final path = _pathOf(element);
        return identical(o, object) ? path : '$path → ${object.runtimeType}';
      }
    }
    Element? held;
    object.visitChildren((child) => held ??= elements[child]);
    return held == null ? null : _pathOf(held!);
  }

  void _dispatch(InputEvent event) {
    if (event case NotificationActivated(:final id)) {
      _activations.remove(id)?.call();
      return;
    }
    if (event case ColorSchemeReport(:final brightness)
        when brightness != _brightness || !_brightnessKnown) {
      _brightness = brightness;
      _brightnessKnown = true;
      _brightnessState?._changed();
    }
    if (event case ColorReport(which: 10, :final rgb) when rgb != _foreground) {
      _foreground = rgb;
      _brightnessState?._changed();
    }
    if (event case ColorReport(which: 12, :final rgb) when rgb != _cursor) {
      _cursor = rgb;
      _brightnessState?._changed();
    }
    if (event case ColorReport(which: 4, :final index, :final rgb)
        when index < 16 && _palette[index] != rgb) {
      _palette = {..._palette, index: rgb};
      _brightnessState?._changed();
    }
    if (event case ColorReport(which: 11, :final rgb) when rgb != _background) {
      _background = rgb;
      _brightness = Brightness.ofRgb(rgb);
      _brightnessKnown = true;
      _brightnessState?._changed();
    }
    if (debug._pick != _Pick.off && debug._takePick(event)) {
      return;
    }
    if (event is KeyEvent && debug.keys && debug._takeKey(event)) {
      return;
    }
    if (event is KeyEvent && focusManager.autofocusPending) {
      focusManager.flush();
    }
    if (event is KeyEvent && _sendToFocus(event)) {
      return;
    }
    if (event is MouseEvent && debug._takeMouse(event)) {
      return;
    }
    // a focus change the event before made (a press that focused a
    // button) is told before this one is handled (its release, which
    // presses the button): the node that lost the focus has done with it,
    // a field taken what was typed in it
    if (event is MouseEvent && focusManager.needsFlush) {
      focusManager.flush();
    }
    if (event is MouseEvent && _mouse.dispatch(event)) {
      return;
    }
    // the listeners mounted as the event came, the last first
    final listeners = _listeners;
    final shared = _listenersShared;
    _listenersShared = true;
    try {
      for (var i = listeners.length - 1; i >= 0; i--) {
        final listener = listeners[i];
        final bool taken;
        try {
          taken = listener.widget.onEvent(event);
        } on Object catch (error, stack) {
          final path = _pathOf(listener.context);
          _report(error, stack, ErrorOrigin.input, path);
          Error.throwWithStackTrace(WidgetError(error, path), stack);
        }
        if (taken) {
          return;
        }
      }
    } finally {
      if (identical(_listeners, listeners)) {
        _listenersShared = shared;
      }
    }
    if (event case KeyEvent(code: KeyCode.tab, :final modifiers, :final kind)
        when kind != KeyKind.release &&
            (modifiers == 0 || modifiers == Mod.shift)) {
      final from = focusManager.primaryFocus ?? focusManager.rootScope;
      if (modifiers == 0) {
        from.nextFocus();
      } else {
        from.previousFocus();
      }
    } else if (event case KeyEvent(modifiers: Mod.ctrl, kind: KeyKind.press)
        when exitOnCtrlC && KeyCombo.charFor(event, 'cz') == 'c') {
      quit();
    } else if (event case KeyEvent(modifiers: Mod.ctrl, kind: KeyKind.press)
        when stopOnCtrlZ && KeyCombo.charFor(event, 'cz') == 'z') {
      if (twkApp.terminal case final Terminal terminal
          when terminal.stopsForShell) {
        unawaited(twkApp.suspendToShell());
      }
    }
  }

  /// Gives [event] to the nodes of [FocusManager.keyPath] in turn;
  /// returns whether one of them handled it.
  bool _sendToFocus(KeyEvent event) {
    final walk = focusManager.beginKeyWalk();
    try {
      for (var node = walk.node; node != null; node = walk.next()) {
        final onKeyEvent = node.onKeyEvent;
        if (onKeyEvent == null) {
          continue;
        }
        final KeyEventResult result;
        try {
          result = onKeyEvent(node, event);
        } on Object catch (error, stack) {
          final context = node.context;
          final path = context == null ? '$node' : _pathOf(context);
          _report(error, stack, ErrorOrigin.input, path);
          Error.throwWithStackTrace(WidgetError(error, path), stack);
        }
        if (result == KeyEventResult.handled) {
          return true;
        }
      }
      return false;
    } finally {
      walk.end(focusManager);
    }
  }
}

/// The debug aids of an app ([AppBinding.debug]), all off by default but
/// the overflow marker, which is on while asserts are: the
/// frame overlay ([overlay]), the log console ([console]), the repaint
/// rainbow ([rainbow]), the relayout highlight ([relayout]), the overflow
/// marker ([overflow]), the outline
/// over a render object ([highlight]) and the pick of a node on the screen
/// for a tool ([select]). The app turns them on and off, or the debug
/// keys do, or a tool by the service extensions
/// ([AppBinding.callServiceExtension]); each of the first four is on from
/// the start when `TWK_DEBUG`, a comma-separated list, names it:
/// `overlay`, `console`, `rainbow`, `relayout`, read from the names the
/// app's `TwkApp` parsed of its environment (`TwkApp.debugNames`, see
/// [AppBinding.new]'s `environment`). A name neither this nor the core's
/// `TwkApp` reads (`TwkApp.debugNamesRead`: `frames`, `timeline`, `logs`,
/// and the two paints) turns nothing on and is said in the log, as a
/// warning.
///
/// The debug keys are taken while [keys] is on, from the start when
/// `TWK_DEBUG` names `keys` or any of the aids: Ctrl+G, then
///
/// * `o` shows or hides the frame overlay, `c` opens or closes the
///   console, `r` turns the rainbow on or off, `l` the relayout highlight,
///   `w` the marker of an overflow (on from the start while asserts are on,
///   `TWK_DEBUG=overflow` names it too);
/// * `f` lists the console's next level and above (debug, info, warning,
///   error, then debug again), `y` copies its selected record to the
///   clipboard, `s` saves the records it lists to a file in the system's
///   temporary directory and logs where, `x` clears it (the records logged
///   so far listed no more, the log keeping them);
/// * `h` asks the tool that runs the app, `twk run`, for a hot reload,
///   `H` for a hot restart ([AppBinding.postEvent]: `twk.reload`,
///   `twk.restart`); without one, a warning says so in the log;
/// * Ctrl+G gives the app a Ctrl+G; any other key is dropped.
///
/// While Ctrl+G waits for its key, a line over the bottom row of the
/// screen, or of the inline region, lists these keys and what each does,
/// as many as fit, until the next key: drawn like the panels below, it
/// changes nothing in the app's layout.
///
/// While the console is open, Up and Down select the record before or
/// after, Page Up and Page Down scroll it a page, End goes back to the
/// newest record, Enter shows the selected record whole (its message and
/// error line by line and its stack, a frame a line, in twice the rows;
/// there Up, Down, Page Up, Page Down, Home and End move through its
/// lines, Enter on a frame of the stack opens its file at its line in an
/// editor (`TWK_EDITOR`, `VISUAL`, `EDITOR`: `editorCommand`) and Escape
/// goes back to the list), and Escape deselects the
/// record, or closes the console when none is selected. These keys go to
/// the debug aids before the focus nodes and the [InputListener]s; with
/// [keys] off, none is. Ctrl+G is the
/// prefix because every terminal sends it, as one byte without the kitty
/// keyboard protocol, neither the tty nor the terminal takes it, and few
/// apps bind it (Emacs' cancel, nano's help); F12 is the terminal's own key
/// in some (Guake, Yakuake, Tilda).
///
/// The overlay and the console are panels over the app, in the colors of
/// the terminal's theme ([ThemeData.terminal]): the overlay at the top
/// right, the console over the bottom rows of the screen, or in the inline
/// mode below the app, the region growing by it. Full screen, a panel shown
/// is painted on its own, and one hidden repaints only the smallest repaint
/// boundary of the app that holds its cells; in the inline mode either
/// lays the region out again. The overlay takes no mouse events; the
/// console takes those over it, which the app below gets none of: the wheel
/// scrolls it, a press selects the row's record or line. Off, the aids add
/// nothing to a frame's work.
///
/// An app that shows its frame overlay from the start, and lets the debug
/// keys turn the rest on:
///
/// ```dart
/// final debug = AppBinding.of(context).debug
///   ..overlay = true
///   ..keys = true;
/// ```
final class DebugAids {
  DebugAids._(this._binding) {
    final names = _binding.twkApp.debugNames;
    _keys = names.any(_names.contains);
    if (names.contains('overlay')) {
      overlay = true;
    }
    if (names.contains('console')) {
      console.open();
    }
    final unknown = [
      for (final n in names)
        if (!_names.contains(n) && !TwkApp.debugNamesRead.contains(n)) "'$n'",
    ];
    if (unknown.isNotEmpty) {
      // in the app's log, as the binding is made outside the app's zone
      _binding.twkApp.logs.add(
        LogRecord(
          DateTime.now(),
          LogLevel.warning,
          'TWK_DEBUG names nothing it knows as ${unknown.join(', ')}: it '
          'takes ${known.join(', ')}, '
          'comma-separated',
        ),
      );
    }
  }

  /// Every name `TWK_DEBUG` takes: those the debug aids read (`keys`,
  /// `overlay`, `console`, `rainbow`, `relayout`, `overflow`) and those
  /// the core's app does ([TwkApp.debugNamesRead]). What a tool that sets
  /// `TWK_DEBUG` checks a name against.
  static Set<String> get known => {..._names, ...TwkApp.debugNamesRead};

  static const _names = {
    'keys',
    'overlay',
    'console',
    'rainbow',
    'relayout',
    'overflow',
  };

  final AppBinding _binding;

  /// Whether the debug keys are taken. Turned off while Ctrl+G waits, the
  /// wait ends.
  bool get keys => _keys;
  var _keys = false;

  set keys(bool on) {
    _keys = on;
    if (!on) {
      _endPrefix();
    }
  }

  FrameOverlay? _overlay;

  // the overlay's panel is shown
  var _overlayShown = false;

  /// Whether the frame overlay is shown: a panel with the numbers of the
  /// app's frames as the binding and the core measured them
  /// (`TwkApp.stats`, `Presenter.stats`), each frame's and the median of
  /// the last 128 — the time of its build, layout, paint and present, the
  /// bytes written, the cells written and compared, the rows scrolled, the
  /// repaint boundaries marked for paint (`repaints`) and the elements
  /// built (`rebuilds`, [BuildOwner.rebuilds]) — and the
  /// frames written in the last second. It shows new numbers at most four
  /// times a second, and once more a second after the last frame written;
  /// it counts each frame the app did anything in, those it shows them in
  /// too, less its own layout, paint, mark and the bytes and cells of its
  /// own presented alone: what it shows is the app's. Turned on before the
  /// first frame, it is shown after it.
  bool get overlay => _overlay != null;

  set overlay(bool on) {
    if (on == overlay) {
      return;
    }
    if (on) {
      final overlay = _overlay = FrameOverlay(
        _binding.twkApp,
        _binding.startTimer,
        _binding._theme,
      );
      if (_binding._view._laidOut) {
        _showOverlay(overlay);
      }
    } else {
      final overlay = _overlay!..dispose();
      _overlay = null;
      if (_overlayShown) {
        _overlayShown = false;
        _binding._view.hide(overlay.panel);
        _shrinkInline();
      }
    }
  }

  void _showOverlay(FrameOverlay overlay) {
    _overlayShown = true;
    overlay.start(_binding._rebuilt);
    _binding._view.show(overlay.panel, _Slot.overlay);
  }

  void _afterFrame(FrameOverlay overlay) {
    if (_overlayShown) {
      overlay.afterFrame(_binding._rebuilt);
    } else {
      _showOverlay(overlay);
    }
  }

  ConsoleController? _console;
  RenderConsolePanel? _consolePanel;

  /// The log console over the app's log sink: shown while it is open
  /// ([ConsoleController.open]), opening by itself on an error
  /// ([ConsoleController.openOnError]). Made the first time it is asked
  /// for, it lists the records the sink keeps then and takes the rest.
  ConsoleController get console =>
      _console ??= ConsoleController(_binding.twkApp.logs, openOnError: true)
        ..addListener(_consoleChanged);

  // how tall the console is
  static const _consoleRows = 10;

  /// Takes [event] when the mouse is over the open console, so that the
  /// app below gets none of it there: the wheel scrolls the list, or the
  /// lines of a record shown whole, a step of three rows; a press of the
  /// left button on a row selects what it shows.
  bool _takeMouse(MouseEvent event) {
    final panel = _consolePanel;
    final console = _console;
    if (panel == null || console == null || panel.owner == null) {
      return false;
    }
    final (left, top) = panel.globalOffset;
    final x = event.x - left;
    final y = event.y - top;
    if (x < 0 || y < 0 || x >= panel.width || y >= panel.height) {
      return false;
    }
    final record = console.shownRecord != null;
    switch (event.kind) {
      case MouseKind.wheelUp:
        record ? console.moveLine(-3) : console.scrollBy(-3);
      case MouseKind.wheelDown:
        record ? console.moveLine(3) : console.scrollBy(3);
      case MouseKind.down when event.button == 0 && y > 0:
        console.selectRow(y - 1);
      case _:
    }
    return true;
  }

  /// Whether the open console takes the mouse at [x], [y] ([_takeMouse]),
  /// changing nothing.
  bool _consoleCovers(int x, int y) {
    final panel = _consolePanel;
    if (panel == null || _console == null || panel.owner == null) {
      return false;
    }
    final (left, top) = panel.globalOffset;
    final dx = x - left;
    final dy = y - top;
    return dx >= 0 && dy >= 0 && dx < panel.width && dy < panel.height;
  }

  void _consoleChanged() {
    final console = _console!;
    if (console.isOpen == (_consolePanel != null)) {
      return;
    }
    final view = _binding._view;
    if (console.isOpen) {
      view.show(
        _consolePanel = RenderConsolePanel(
          controller: console,
          theme: _binding._theme,
          rows: _consoleRows,
        ),
        _Slot.console,
      );
    } else {
      view.hide(_consolePanel!);
      _consolePanel = null;
      _shrinkInline();
    }
  }

  /// Whether each repaint of a repaint boundary is tinted with the next
  /// color of a cycle (`PipelineOwner.debugRepaintRainbow`).
  bool get rainbow => _binding.twkApp.owner.debugRepaintRainbow;
  set rainbow(bool on) => _binding.twkApp.owner.debugRepaintRainbow = on;

  /// Whether the binding tells a tool when the element tree changed (as
  /// an inspector that shows it follows it): after each frame in which
  /// elements built ([BuildOwner.rebuilds]: mounted, dirty or updated with
  /// a new widget, which every change of the tree is), at most once a
  /// frame, it posts `twk.treeChanged` with `version`
  /// ([AppBinding.serviceExtensionsVersion]) and `rebuilds`, how many built
  /// in that frame, on the VM service's `Extension` stream
  /// ([AppBinding.postEvent]); nothing for a frame that only laid out or
  /// painted. Off by default (`ext.twk.flags` `treeEvents` sets it): off,
  /// a frame's work gains a test of this flag; on, a post, which does
  /// nothing while no client listens to that stream.
  var treeEvents = false;

  /// Whether the binding tells a driver what each frame did with the input
  /// it was given (`ext.twk.flags` `frameEvents` sets it): `twk.frame`
  /// after every frame, drawn or not, and `twk.input` after a read of the
  /// terminal or an event that led to no frame yet, both with `version`,
  /// `frame` (the frames run), `drawn`, `size`, `inputRead` (the bytes of
  /// input the app had taken in when the frame's build began, see
  /// `TwkApp.inputRead`), `outputWritten` (the bytes accepted for the
  /// terminal), `inputPending`, `scheduled` and `frameDue` (a frame is
  /// asked for, and when it is due, in microseconds of the app's clock),
  /// `time` (the app's clock), `nextDue`, null: no timer of the app's
  /// clock is known, and `quitting` (`TwkApp.quitting`). `twk.scheduled`,
  /// with the same data, is posted by a driven app once per turn of the
  /// event loop when its clock's timers change outside a move of the clock
  /// and outside input. `twk.frame` also
  /// carries `stats`: for a drawn frame `micros`, `build`, `layout`,
  /// `paint` and `present` (the microseconds the frame and its stages took)
  /// and `bytes` (what it wrote), from `TwkApp.stats`; null for a frame
  /// that wrote nothing. `twk.input` and `ext.twk.status` do not carry it.
  /// `twk.log`, with `version` and `records` (`LogRecord.toJson` each:
  /// `time`, `level`, `message`, and `error` and `stack` where there are),
  /// carries what `TwkApp.logs` took in, the records the console and `twk
  /// logs` show, once per turn of the event loop and before the next
  /// `twk.frame`, `twk.input` or `twk.scheduled`, so the event a driver
  /// syncs on has the records before it behind it.
  /// Off by default; off, a frame's work gains a test of this flag and the
  /// app arms no timer for input; on, a post, which does nothing while no
  /// client listens to the `Extension` stream.
  bool get frameEvents => _frameEvents;
  var _frameEvents = false;
  set frameEvents(bool on) {
    _frameEvents = on;
    _framesDrawn = _binding.twkApp.stats.frames;
    _binding.twkApp.onInputSettled = on ? _postInput : null;
    final clock = _binding.twkApp.clock;
    if (clock is DrivenClock) {
      clock.onChange = on ? _scheduleChanged : null;
    }
    final logs = _binding.twkApp.logs..removeListener(_logListener);
    if (on) {
      logs.addListener(_logListener);
    } else {
      _scheduledTimer?.cancel();
      _scheduledTimer = null;
      _logTimer?.cancel();
      _logTimer = null;
      _logPending.clear();
    }
  }

  late final void Function(LogRecord) _logListener = _onLog;
  final _logPending = <Map<String, Object?>>[];
  Timer? _logTimer;

  /// Keeps [record] for `twk.log`, posted before the next event of the
  /// frames or, failing one, from a root-zone timer once the turn of the
  /// event loop has run: the records of a turn go in one event.
  void _onLog(LogRecord record) {
    _logPending.add(record.toJson());
    _logTimer ??= Zone.root.createTimer(Duration.zero, _flushLog);
  }

  /// Posts `twk.log` with the records kept since the last, `version` and
  /// `records` (`LogRecord.toJson` each), oldest first; nothing for none.
  void _flushLog() {
    _logTimer?.cancel();
    _logTimer = null;
    if (_logPending.isEmpty) {
      return;
    }
    final records = List<Map<String, Object?>>.of(_logPending);
    _logPending.clear();
    AppBinding.postEvent('twk.log', {
      'version': AppBinding.serviceExtensionsVersion,
      'records': records,
    });
  }

  Timer? _scheduledTimer;

  /// The timers of the driven clock changed outside a move: a frame was
  /// asked for, or the earliest timer moved. Posts [_postScheduled] once
  /// for the turn of the event loop, from a root-zone timer after what the
  /// turn queued has run.
  void _scheduleChanged() {
    if (_scheduledTimer != null || _binding._clockMoving) {
      return;
    }
    _scheduledTimer = Zone.root.createTimer(Duration.zero, () {
      _scheduledTimer = null;
      _postScheduled();
    });
  }

  /// Posts `twk.scheduled`: a frame was asked for, or a timer started or
  /// cancelled, by what is outside a step of the driver (a child's answer,
  /// a socket), which no frame or read of input says. Not for a move of the
  /// clock (the driver made it and has its answer) and not for input: a
  /// read of the terminal is acknowledged by `twk.input` or the frame.
  void _postScheduled() {
    final app = _binding.twkApp;
    if (_binding._clockMoving || app.sampleInput() != _postedInputRead) {
      return;
    }
    _flushLog();
    AppBinding.postEvent('twk.scheduled', _frameData(false, app.inputRead));
  }

  /// The `inputRead` of the last event posted.
  var _postedInputRead = 0;

  var _framesDrawn = 0;
  var _frameInputRead = 0;

  /// Notes what the build of a frame that begins now finds.
  void _frameBegins() {
    _frameInputRead = _binding.twkApp.inputRead;
  }

  /// Posts `twk.frame` for the frame that ends now.
  void _postFrame() {
    final app = _binding.twkApp;
    final drawn = app.stats.frames != _framesDrawn;
    _framesDrawn = app.stats.frames;
    final stats = app.stats;
    _flushLog();
    AppBinding.postEvent('twk.frame', {
      ..._frameData(drawn, _frameInputRead),
      'stats': drawn
          ? {
              'micros': stats.lastMicros,
              'build': stats.lastBuildMicros,
              'layout': stats.lastLayoutMicros,
              'paint': stats.lastPaintMicros,
              'present': stats.lastPresentMicros,
              'bytes': stats.lastBytes,
            }
          : null,
    });
  }

  /// Posts `twk.input`: what was read or dispatched did not, or does not
  /// yet, lead to a frame.
  void _postInput() {
    final app = _binding.twkApp;
    _flushLog();
    AppBinding.postEvent('twk.input', _frameData(false, app.inputRead));
  }

  /// What `ext.twk.status` answers: what `twk.frame` carries, now, with
  /// [TwkApp.inputRead] sampled afresh; nothing is changed.
  Map<String, Object?> _status() =>
      _frameData(false, _binding.twkApp.sampleInput())..remove('drawn');

  Map<String, Object?> _frameData(bool drawn, int inputRead) {
    final app = _binding.twkApp;
    _postedInputRead = inputRead;
    final terminal = app.terminal;
    return {
      'version': AppBinding.serviceExtensionsVersion,
      'frame': app.framesRun,
      'drawn': drawn,
      'quitting': app.quitting,
      'size': {'width': app.screen.width, 'height': app.screen.height},
      'inputRead': inputRead,
      'outputWritten': terminal is CountingBackend
          ? terminal.bytesWritten
          : null,
      'inputPending': app.inputPending,
      'scheduled': app.scheduled,
      'frameDue': app.frameDue,
      'time': app.clock.elapsedMicroseconds,
      'nextDue': switch (app.clock) {
        final DrivenClock clock => clock.nextDue,
        _ => null,
      },
    };
  }

  /// Whether what was laid out since the last frame is outlined
  /// (`PipelineOwner.debugRelayoutHighlight`).
  bool get relayout => _binding.twkApp.owner.debugRelayoutHighlight;
  set relayout(bool on) => _binding.twkApp.owner.debugRelayoutHighlight = on;

  /// Whether a flex, a wrap or a grid its children overflow shows the
  /// marker of it (`PipelineOwner.debugOverflowIndicator`): on from the
  /// start while asserts are on.
  bool get overflow => _binding.twkApp.owner.debugOverflowIndicator;
  set overflow(bool on) => _binding.twkApp.owner.debugOverflowIndicator = on;

  /// The render object outlined over the app, null for none: the cells of
  /// it the screen shows, those an ancestor cuts off left out, their
  /// backgrounds blended with blue, its edges' more, their glyphs and text
  /// kept. The outline is painted over the app and under the panels, from
  /// the next frame on, where the object is in each frame; it is null
  /// again while the object is out of the tree. Setting it repaints the
  /// app.
  RenderObject? get highlight => _binding._view.highlight;
  set highlight(RenderObject? o) => _binding._view.highlight = o;

  /// Whether the app picks a node on its screen for a tool (`ext.twk.flags`
  /// `select`, as `twk inspect` sets it): while it does, the terminal
  /// reports all of the mouse, none of which the app gets, and the node
  /// under the mouse is outlined in place of [highlight]. A press of the
  /// left button picks its cell and ends it: the binding posts `twk.select`
  /// with the cell, `version` ([AppBinding.serviceExtensionsVersion]), `x`
  /// and `y`, on the VM service's `Extension` stream
  /// ([AppBinding.postEvent]), and the app gets neither that press nor what
  /// the mouse does until it is released. Escape ends it too, posting
  /// `twk.select` with `x` and `y` null, and the app does not get it; set
  /// off, it posts nothing. Then the highlight it had is back. Full screen
  /// only: in the inline mode the terminal keeps the mouse, and it stays
  /// off. With [selectMany] a cell picked does not end it.
  bool get select => _pick == _Pick.armed || selectMany && _pick == _Pick.held;

  set select(bool on) {
    if (on == select || on && _binding.mode == ScreenMode.inline) {
      return;
    }
    if (on) {
      _highlighted = highlight;
      _pick = _Pick.armed;
    } else {
      highlight = _highlighted;
      _highlighted = null;
      _pick = _Pick.off;
    }
    _binding._trackMouse();
  }

  /// Whether a pick ([select]) goes on after a press picked a cell
  /// (`ext.twk.flags` `selectMany`, as a tool's pick mode that stays on
  /// until it is turned off sets it): each press of the left button posts
  /// its cell, the node under the mouse outlined between them, until
  /// Escape or [select] set off ends it. Off, the default, the first press
  /// ends it.
  var selectMany = false;

  _Pick _pick = _Pick.off;

  // the highlight before the pick, which it gives back
  RenderObject? _highlighted;

  /// Takes [event] when it is the pick's ([select]).
  bool _takePick(InputEvent event) {
    if (_pick == _Pick.held) {
      // what the mouse does until the button that picked is released;
      // picking many, the keys still the pick's (Escape)
      final again = selectMany ? _Pick.armed : _Pick.off;
      switch (event) {
        case MouseEvent(kind: MouseKind.up):
          _pick = again;
          return true;
        case MouseEvent(kind: MouseKind.down):
          // a release the terminal did not report
          _pick = again;
          if (!selectMany) {
            return false;
          }
        case MouseEvent():
          return true;
        case _ when !selectMany:
          return false;
        case _:
      }
    }
    switch (event) {
      case KeyEvent(code: KeyCode.escape, modifiers: 0, :final kind)
          when kind != KeyKind.release:
        _picked(null);
        return true;
      case MouseEvent(kind: MouseKind.down, button: 0, :final x, :final y):
        _picked((x, y));
        _pick = _Pick.held;
        return true;
      case MouseEvent(:final kind, :final x, :final y):
        if (kind == MouseKind.move || kind == MouseKind.drag) {
          highlight = _binding._inspector.elementAt(x, y)?.renderObject;
        }
        return true;
      case _:
        return false;
    }
  }

  /// Ends the pick, posting [cell], null for none.
  void _picked((int, int)? cell) {
    if (cell == null || !selectMany) {
      select = false;
    }
    AppBinding.postEvent('twk.select', {
      'version': AppBinding.serviceExtensionsVersion,
      'x': cell?.$1,
      'y': cell?.$2,
    });
  }

  /// What `ext.twk.flags` answers, once the aids [params] name are set.
  Map<String, Object?> _flags(Map<String, String> params) {
    if (params.containsKey('framesInRow')) {
      throw const _ExtensionError.params('framesInRow: the app is built so');
    }
    bool? asked(String name) => switch (params[name]) {
      null => null,
      'true' => true,
      'false' => false,
      final v => throw _ExtensionError.params('$name: true or false, not $v'),
    };
    final overlay = asked('overlay');
    final console = asked('console');
    final rainbow = asked('rainbow');
    final relayout = asked('relayout');
    final overflow = asked('overflow');
    final keys = asked('keys');
    final select = asked('select');
    final selectMany = asked('selectMany');
    final treeEvents = asked('treeEvents');
    final frameEvents = asked('frameEvents');
    if (overlay != null) {
      this.overlay = overlay;
    }
    switch (console) {
      case true:
        this.console.open();
      case false:
        _console?.close();
      case null:
    }
    if (rainbow != null) {
      this.rainbow = rainbow;
    }
    if (relayout != null) {
      this.relayout = relayout;
    }
    if (overflow != null) {
      this.overflow = overflow;
    }
    if (keys != null) {
      this.keys = keys;
    }
    if (selectMany != null) {
      this.selectMany = selectMany;
    }
    if (select != null) {
      this.select = select;
    }
    if (treeEvents != null) {
      this.treeEvents = treeEvents;
    }
    if (frameEvents != null) {
      this.frameEvents = frameEvents;
    }
    return {
      'overlay': this.overlay,
      'console': _console?.isOpen ?? false,
      'rainbow': this.rainbow,
      'relayout': this.relayout,
      'overflow': this.overflow,
      'keys': this.keys,
      'select': this.select,
      'selectMany': this.selectMany,
      'treeEvents': this.treeEvents,
      'frameEvents': this.frameEvents,
      'framesInRow': _binding.twkApp.framesInRow,
    };
  }

  /// The inline region fits what is left.
  void _shrinkInline() {
    if (_binding._view.inline) {
      _binding.twkApp.shrinkRegion();
    }
  }

  static final _prefix = KeyCombo.char('g', modifiers: Mod.ctrl);
  static final _restart = KeyCombo.char('H');

  // Ctrl+G was pressed: the next key is a command
  var _prefixed = false;

  // the line of the commands shown meanwhile
  RenderKeyHint? _hint;

  /// Takes [event] when it is a debug key.
  bool _takeKey(KeyEvent event) {
    if (_prefixed) {
      _endPrefix();
      if (_prefix.accepts(event)) {
        // for the app
        return false;
      }
      _command(event);
      return true;
    }
    if (_prefix.accepts(event)) {
      _prefixed = true;
      _binding._view.show(_hint = RenderKeyHint(_binding._theme), _Slot.hint);
      return true;
    }
    final console = _console;
    return console != null && console.isOpen && _consoleKey(console, event);
  }

  /// Ctrl+G waits no more: the line of the commands goes. The inline
  /// region, a row at least, was not grown by it, and keeps its rows.
  void _endPrefix() {
    _prefixed = false;
    final hint = _hint;
    if (hint != null) {
      _hint = null;
      _binding._view.hide(hint, painted: hint.painted);
    }
  }

  /// Runs the command of [event], the key after the prefix, if it names
  /// one.
  void _command(KeyEvent event) {
    if (_restart.accepts(event)) {
      _askTool('restart');
      return;
    }
    if (event.code != KeyCode.char || event.modifiers != 0) {
      return;
    }
    switch (event.char) {
      case 'o':
        overlay = !overlay;
      case 'c':
        console.toggle();
      case 'r':
        rainbow = !rainbow;
      case 'l':
        relayout = !relayout;
      case 'w':
        overflow = !overflow;
      case 'f':
        const levels = LogLevel.values;
        console.level = levels[(console.level.index + 1) % levels.length];
      case 'y':
        console.copy(_binding.twkApp.terminal);
      case 's':
        _save(console);
      case 'x':
        console.clear();
      case 'h':
        _askTool('reload');
    }
  }

  /// Asks the tool that runs the app for a hot [what], `reload` or
  /// `restart`, or says in the log that none does.
  void _askTool(String what) {
    if (!AppBinding.postEvent('twk.$what')) {
      log(
        'no hot $what: the app runs without twk run',
        level: LogLevel.warning,
      );
    }
  }

  /// Makes the file a console save goes to ([tempFile]); a test sets it, on
  /// the binding's own debug aids, to have the making fail.
  @visibleForTesting
  String Function(String name) tempFileOf = tempFile;

  /// Saves what [console] lists and logs where, or why not.
  void _save(ConsoleController console) {
    final String path;
    try {
      path = tempFileOf('twk_console_$processId.log');
    } on Object catch (error, stack) {
      // no file to save to, whatever failed: a file system error, or an
      // Error of the FFI call that makes the directory private
      log(
        'console not saved: no file to save to',
        level: LogLevel.warning,
        error: error,
        stack: stack,
      );
      return;
    }
    unawaited(
      console
          .save(path)
          .then(
            (_) => log('console saved to $path'),
            onError: (Object error, StackTrace stack) => log(
              'console not saved to $path',
              level: LogLevel.warning,
              error: error,
              stack: stack,
            ),
          ),
    );
  }

  /// Takes [event] when it is a key of the open [console].
  bool _consoleKey(ConsoleController console, KeyEvent event) {
    if (event.modifiers != 0) {
      return false;
    }
    // a record shown whole: its lines; Escape back to the list
    if (console.shownRecord != null) {
      const page = 2 * _consoleRows - 2;
      final action = switch (event.code) {
        KeyCode.up => () => console.moveLine(-1),
        KeyCode.down => () => console.moveLine(1),
        KeyCode.pageUp => () => console.moveLine(-page),
        KeyCode.pageDown => () => console.moveLine(page),
        KeyCode.home => () => console.moveLine(-console.lineIndex),
        KeyCode.end => () => console.moveLine(1 << 30),
        KeyCode.enter => () => _openFrame(console.selectedLine?.frame),
        KeyCode.escape => console.hideRecord,
        _ => null,
      };
      action?.call();
      return action != null;
    }
    final action = switch (event.code) {
      KeyCode.up => console.selectPrevious,
      KeyCode.down => console.selectNext,
      KeyCode.pageUp => () => console.scrollBy(1 - _consoleRows),
      KeyCode.pageDown => () => console.scrollBy(_consoleRows - 1),
      KeyCode.end => console.scrollToEnd,
      KeyCode.enter when console.selected != null => console.showSelected,
      KeyCode.escape =>
        console.selected != null ? console.deselect : console.close,
      _ => null,
    };
    action?.call();
    return action != null;
  }

  /// What runs the command that opens a file of a stack ([editorCommand]):
  /// in the app's terminal while the app waits, or apart; returns its exit
  /// code, null for one run apart. Replaced by a test.
  @visibleForTesting
  static Future<int?> Function(EditorCommand command) runEditor = (c) async {
    if (c.inTerminal) {
      return runOnTerminal(c.executable, c.arguments);
    }
    await startApart(c.executable, c.arguments);
    return null;
  };

  /// Opens the file of [frame] at its line and column as `TWK_EDITOR`,
  /// `VISUAL` or `EDITOR` says ([editorCommand]): a terminal editor with
  /// the app suspended until it ends, another apart. What stops it — no
  /// file (a library of the SDK, a package the program does not resolve),
  /// none of the three set, the command failing — is said in the log.
  void _openFrame(RecordFrame? frame) {
    if (frame == null) {
      return;
    }
    final path = frame.path;
    if (path == null) {
      log(
        'no file to open for ${frame.uri}: the program does not say where '
        'it is',
        level: LogLevel.warning,
      );
      return;
    }
    final command = editorCommand(
      _binding.twkApp.environment,
      path,
      frame.line ?? 1,
      frame.column ?? 1,
    );
    if (command == null) {
      log(
        'to open code from the console, set TWK_EDITOR to a command with '
        '{file}, {line} and {column} (code -g {file}:{line}:{column}), or '
        'VISUAL or EDITOR to an editor',
        level: LogLevel.warning,
      );
      return;
    }
    final app = _binding.twkApp;
    final run = command.inTerminal
        ? app.suspend(() => runEditor(command))
        : runEditor(command);
    unawaited(
      run.then(
        (code) {
          if (code != null && code != 0) {
            log(
              '${command.executable} ended with $code',
              level: LogLevel.warning,
            );
          }
        },
        onError: (Object error, StackTrace stack) => log(
          'could not open $path with ${command.executable}',
          level: LogLevel.warning,
          error: error,
          stack: stack,
        ),
      ),
    );
  }

  /// Ends the aids with the app: what its log has pending is posted
  /// first, then the events and their listeners are off.
  void _dispose() {
    _flushLog();
    frameEvents = false;
    _overlay?.dispose();
    _console?.dispose();
  }
}

/// Where an error [AppBinding.onError] is told of happened.
enum ErrorOrigin {
  /// A widget's build, or a child created or updated: shown as an
  /// [ErrorWidget] in place of what it builds.
  build,

  /// A render object's layout: shown as a message in place.
  layout,

  /// A render object's paint: shown as a message in place.
  paint,

  /// The code of a widget handling an event (a key handler of a focus node,
  /// an [InputListener], a mouse [Listener]): ends the app as a
  /// [WidgetError].
  input,

  /// Any other error that ends the app: one nothing in a frame, a timer or
  /// a future of the app's zone caught, or a failure writing to the
  /// terminal.
  uncaught,
}

/// What [runApp]'s `onError` is: told of an [error] and its [stack], the
/// [origin] it happened at and, for all but [ErrorOrigin.uncaught], the
/// [path] of the widget it happened in (as [WidgetError.path]; null for
/// an uncaught one).
///
/// It is called in addition to what happens to the error (logged, shown in
/// place, or ending the app with the terminal restored), and cannot stop
/// the app from ending. An error it throws itself is logged, and not
/// reported again. An uncaught error is told once the terminal is
/// restored.
typedef ErrorReporter = void Function(
  Object error,
  StackTrace stack,
  ErrorOrigin origin,
  String? path,
);

/// An error the code of a widget threw that ended the app: [error], thrown
/// in the widget at [path]. Its [stackTrace] is that of [error].
final class WidgetError extends Error {
  /// The [error] thrown in the widget at [path].
  WidgetError(this.error, this.path);

  /// What the widget's code threw.
  final Object error;

  /// The widgets from the app's down to the one whose code threw, as
  /// `Column → Box → TextField`, a key after the type of a widget with one.
  final String path;

  /// The lines of the app's own code around the one [error] was thrown at,
  /// that line marked, under its file and line: of the first frame of
  /// [stackTrace] in neither the SDK, nor twk, nor a package from the pub
  /// cache, read from its file. Null where that file can't be read (a
  /// package the program doesn't resolve, as an AOT build resolves none;
  /// the web; a missing file), and before the error is thrown.
  String? get source => sourceExcerpt(stackTrace);

  /// The error, on a line of its own the widget it was thrown in, then the
  /// [source] where it can be read: what the VM prints of an error nothing
  /// caught, above the stack, once the app restored the terminal.
  @override
  String toString() => ['$error', 'in $path', ?source].join('\n');
}

/// Where a pick of a node on the screen is ([DebugAids.select]).
enum _Pick {
  off,

  /// The next press of the left button picks.
  armed,

  /// The press that picked is held: what the mouse does until its release
  /// is the pick's.
  held,
}

/// Where the view shows a panel of the debug aids, in the order they are
/// painted.
enum _Slot {
  /// The frame overlay, at the top right.
  overlay,

  /// The console, over the bottom rows, or below the app in the inline
  /// mode.
  console,

  /// The line of the debug keys while Ctrl+G waits, over the bottom row.
  hint,
}

/// What a service extension answers when it cannot answer: [code], one of
/// the errors of [ServiceExtensionResponse], and [message].
final class _ExtensionError implements Exception {
  const _ExtensionError.params(this.message)
    : code = ServiceExtensionResponse.invalidParams;

  const _ExtensionError.gone(this.message)
    : code = ServiceExtensionResponse.extensionError;

  final int code;
  final String message;

  ServiceExtensionResponse get response =>
      ServiceExtensionResponse.error(code, jsonEncode({'message': message}));
}

/// Gives [onEvent] the input events of the app it is in while it is
/// mounted, wherever it is in the tree: the keys that neither the debug
/// aids nor a focus node took ([AppBinding]), the mouse events that no
/// [Listener] took, pastes, focus and resizes. Each event goes to the
/// listener mounted last first, then to the others in turn until one of
/// them returns true, which takes it.
///
/// It gets the mouse events the terminal reports. The binding has a
/// terminal that can switch them ([MouseTrackingBackend], as a [Terminal]
/// is) report what the [Listener]s and [MouseRegion]s mounted with
/// callbacks need, the most any of them needs, and nothing while none is:
/// presses, releases and the wheel, or also drags, or all motion. A
/// terminal that cannot reports what it was opened with.
///
/// An error [onEvent] throws ends the app (a [WidgetError]), as does one an
/// [FocusNode.onKeyEvent], a [Listener] or a [MouseRegion] throws.
///
/// The size of the terminal, kept as it is resized:
///
/// ```dart
/// InputListener(
///   onEvent: (event) {
///     if (event is ResizeEvent) {
///       size.value = (event.width, event.height);
///     }
///     return false;
///   },
///   child: const Text('…'),
/// )
/// ```
///
/// See also:
///
///  * [Focus] and `KeyBindings`, for the keys of a part of the app.
///  * [Listener], for the mouse over a widget.
final class InputListener extends StatefulWidget {
  /// Gives [onEvent] the events of the app; shows [child].
  const InputListener({required this.onEvent, required this.child, super.key});

  /// Called with each event; returns whether it took the event.
  final bool Function(InputEvent event) onEvent;

  /// What is shown: the listener draws nothing of its own.
  final Widget child;

  @override
  State<InputListener> createState() => _InputListenerState();
}

final class _InputListenerState extends State<InputListener> {
  AppBinding? _binding;

  @override
  void initState() {
    super.initState();
    _binding = AppBinding.maybeOf(context)?.._ownListeners.add(this);
  }

  @override
  void dispose() {
    _binding?._ownListeners.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The widgets from the app's down to [context]'s, a key after the type of
/// a widget with one.
String _pathOf(BuildContext context) {
  final names = [_nameOf(context.widget)];
  context.visitAncestorElements((e) {
    if (e.widget is _Scope) {
      return false;
    }
    names.add(_nameOf(e.widget));
    return true;
  });
  return names.reversed.join(' → ');
}

String _nameOf(Widget widget) => switch (widget) {
  Widget(key: null, :final runtimeType) => '$runtimeType',
  Widget(:final key, :final runtimeType) => '$runtimeType-$key',
};

/// What finds the binding from below.
final class _Scope extends InheritedWidget {
  const _Scope(this.binding, {required super.child});

  final AppBinding binding;

  @override
  bool updateShouldNotify(_Scope oldWidget) =>
      !identical(binding, oldWidget.binding);
}

/// Puts the app under a [TerminalBrightness] of the binding's brightness.
final class _Brightness extends StatefulWidget {
  const _Brightness(this.binding, {required this.child});

  final AppBinding binding;

  final Widget child;

  @override
  State<_Brightness> createState() => _BrightnessState();
}

final class _BrightnessState extends State<_Brightness> {
  @override
  void initState() {
    super.initState();
    widget.binding._brightnessState = this;
  }

  @override
  void dispose() {
    if (identical(widget.binding._brightnessState, this)) {
      widget.binding._brightnessState = null;
    }
    super.dispose();
  }

  void _changed() => setState(() {});

  @override
  Widget build(BuildContext context) => TerminalBrightness(
    brightness: widget.binding._brightness,
    known: widget.binding._brightnessKnown,
    background: widget.binding._background,
    foreground: widget.binding._foreground,
    cursor: widget.binding._cursor,
    palette: widget.binding._palette,
    child: widget.child,
  );
}

/// The widget of the binding's root render object.
final class _View extends SingleChildRenderObjectWidget {
  const _View(this.binding, {super.child});

  final AppBinding binding;

  @override
  SingleChildRenderObjectElement createElement() => OneChildElement(this);

  @override
  RenderObject createRenderObject(BuildContext context) => binding._view;
}

/// The root of the render tree: its child at the size of the screen, or
/// of the inline region, which is as tall as the child asks to be; and
/// over it the outline of [highlight] and the debug panels the
/// [DebugAids] show, painted after it in this order: the frame overlay at
/// the top right, the console over the bottom rows, or in the inline mode
/// below the child, the region growing by it, and the line of the debug
/// keys over the bottom row ([_Slot]).
///
/// Full screen, a panel shown is laid out and painted on its own, and one
/// hidden has the smallest repaint boundary of the child that holds its
/// cells repaint: the rest of the app is left as it is. In the inline
/// mode either lays the region out again. Panels take no mouse events
/// here: the binding gives those over the console to it
/// (`DebugAids._takeMouse`) before the app's hit test.
///
/// While the app is read out ([read]) it shows the lines read in place of
/// the child, which is laid out [appRows] tall, or as tall as it asks to
/// be within them in the inline mode, and placed below the view, out of
/// its cells: what in it repaints on its own paints nothing.
final class _RenderView extends RenderObject with RenderObjectWithChildMixin {
  _RenderView({required this.inline});

  final bool inline;

  // the panels shown; whether the view has been laid out
  RenderObject? _overlay;
  RenderObject? _console;
  RenderObject? _hint;
  var _laidOut = false;

  /// The rows the child has while the app is read out.
  var appRows = 0;

  // the lines read, broken into rows of the screen's width; null while the
  // app is not read out
  List<String>? _lines;
  List<String>? _rows;
  // the width of each row; the rows of the focused line, [from, to), and
  // the first row shown
  final _widths = <int>[];
  var _focusFrom = 0;
  var _focusTo = 0;
  var _top = 0;
  final _scan = ClusterScan();

  /// Shows [lines], [focused] the index of the focused one, broken into
  /// rows of [width] cells measured by [segmenter]; or with [lines] null
  /// the child again. Returns whether they take fewer rows than before.
  bool read(
    List<String>? lines, {
    int? focused,
    int width = 0,
    TextSegmenter? segmenter,
  }) {
    final before = _rows?.length;
    if (lines == null) {
      if (_lines != null) {
        _lines = _rows = null;
        markNeedsLayout();
      }
      return false;
    }
    final old = _lines;
    final rows = <String>[];
    final widths = <int>[];
    var from = 0;
    var to = 0;
    for (var i = 0; i < lines.length; i++) {
      if (i == focused) {
        from = rows.length;
      }
      _wrap(lines[i], width, segmenter!, rows, widths);
      if (i == focused) {
        to = rows.length;
      }
    }
    final same = old != null && sameList(old, lines) && sameList(_rows!, rows);
    if (same && from == _focusFrom && to == _focusTo) {
      return false;
    }
    _lines = lines;
    _rows = rows;
    _widths
      ..clear()
      ..addAll(widths);
    _focusFrom = from;
    _focusTo = to;
    if (same) {
      markNeedsPaint();
    } else {
      markNeedsLayout();
    }
    return before != null && rows.length < before;
  }

  /// Adds [line] to [rows] as rows of at most [width] cells, each one's
  /// width to [widths]: broken at the blank that does not fit, or after
  /// the last one that does, or where it has none at the last cluster that
  /// fits.
  void _wrap(
    String line,
    int width,
    TextSegmenter segmenter,
    List<String> rows,
    List<int> widths,
  ) {
    final scan = _scan;
    var start = 0;
    var w = 0;
    // the last blank in the row, and the width before it
    var blank = -1;
    var beforeBlank = 0;
    var i = 0;
    while (i < line.length) {
      segmenter.scan(line, i, scan);
      final cw = scan.width;
      if (w + cw > width && i > start) {
        if (scan.first == 0x20) {
          rows.add(line.substring(start, i));
          widths.add(w);
          i = start = scan.end;
        } else if (blank > start) {
          rows.add(line.substring(start, blank));
          widths.add(beforeBlank);
          i = start = blank + 1;
        } else {
          rows.add(line.substring(start, i));
          widths.add(w);
          start = i;
        }
        w = 0;
        blank = -1;
        continue;
      }
      if (scan.first == 0x20) {
        blank = i;
        beforeBlank = w;
      }
      w += cw;
      i = scan.end;
    }
    rows.add(line.substring(start));
    widths.add(w);
  }

  /// The rows of the lines the view shows.
  int get _shownRows {
    final console = _console;
    return inline && console != null
        ? height - _heightOf(console, height)
        : height;
  }

  /// Moves the rows shown as little as it takes to show the focused line's
  /// first row, and as many of its others as fit.
  void _follow(int shown) {
    final rows = _rows!.length;
    if (_focusTo > _focusFrom) {
      if (_focusFrom < _top) {
        _top = _focusFrom;
      } else if (_focusTo > _top + shown) {
        final top = _focusTo - shown;
        _top = top < _focusFrom ? top : _focusFrom;
      }
    }
    if (_top > rows - shown) {
      _top = rows - shown;
    }
    if (_top < 0) {
      _top = 0;
    }
  }

  void _paintLines(PaintContext ctx) {
    final rows = _rows!;
    final canvas = ctx.canvas;
    final styles = canvas.styles;
    const plain = Pen(fg: Color.defaultColor, bg: Color.defaultColor);
    final pen = styles.pen(plain);
    final marked = styles.pen(
      const Pen(
        fg: Color.defaultColor,
        bg: Color.defaultColor,
        attrs: Attr.reverse,
      ),
    );
    final shown = _shownRows;
    _follow(shown);
    for (var y = 0; y < shown && _top + y < rows.length; y++) {
      final r = _top + y;
      canvas.text(
        0,
        y,
        rows[r],
        r >= _focusFrom && r < _focusTo ? marked : pen,
      );
    }
    // the cursor at the end of the focused line, or of the last one
    final last = _focusTo > _focusFrom ? _focusTo - 1 : rows.length - 1;
    final row = last - _top;
    final x = last < 0 ? 0 : _widths[last];
    ctx.presenter
      ..cursorVisible = true
      ..cursorX = x < width ? x : width - 1
      ..cursorY = row < 0 ? 0 : (row < shown ? row : shown - 1)
      ..cursorShape = CursorShape.terminalDefault;
  }

  RenderObject? _highlight;

  /// What is outlined over the child ([DebugAids.highlight]); null for
  /// none, and while it is detached.
  RenderObject? get highlight {
    final o = _highlight;
    return o?.owner == null ? null : o;
  }

  set highlight(RenderObject? o) {
    if (!identical(o, _highlight)) {
      _highlight = o;
      markNeedsPaint();
    }
  }

  /// Shows [panel] in [slot].
  void show(RenderObject panel, _Slot slot) {
    switch (slot) {
      case _Slot.overlay:
        _overlay = panel;
      case _Slot.console:
        _console = panel;
      case _Slot.hint:
        _hint = panel;
    }
    panel.parent = this;
    final o = owner;
    if (o != null) {
      panel.attach(o);
    }
    if (inline || !_laidOut) {
      markNeedsLayout();
    } else {
      _place(panel);
    }
  }

  /// Hides [panel], a panel shown; with [painted] false one not painted
  /// since it was shown, whose cells still hold what was under it.
  void hide(RenderObject panel, {bool painted = true}) {
    final at = panel.parentData;
    final (x, y, w, h) = (at.dx, at.dy, panel.width, panel.height);
    if (identical(panel, _overlay)) {
      _overlay = null;
    } else if (identical(panel, _console)) {
      _console = null;
    } else {
      _hint = null;
    }
    panel
      ..parent = null
      ..detach();
    if (inline || !_laidOut) {
      markNeedsLayout();
    } else if (painted) {
      _under(x, y, w, h).markNeedsPaint();
    }
  }

  @override
  void visitChildren(void Function(RenderObject child) visit) {
    super.visitChildren(visit);
    final overlay = _overlay;
    if (overlay != null) {
      visit(overlay);
    }
    final console = _console;
    if (console != null) {
      visit(console);
    }
    final hint = _hint;
    if (hint != null) {
      visit(hint);
    }
  }

  /// What the inline region asks: as tall as the child asks to be, or the
  /// lines read, or the overlay, or the line of the debug keys, and the
  /// console below.
  @override
  int computeMaxIntrinsicHeight(int width) {
    var h = _rows?.length ?? child?.getMaxIntrinsicHeight(width) ?? 0;
    final overlay = _overlay;
    if (overlay != null) {
      final o = overlay.getMaxIntrinsicHeight(width);
      h = o > h ? o : h;
    }
    final hint = _hint;
    if (hint != null) {
      final o = hint.getMaxIntrinsicHeight(width);
      h = o > h ? o : h;
    }
    final console = _console;
    return console == null ? h : h + console.getMaxIntrinsicHeight(width);
  }

  @override
  void performLayout(BoxConstraints c) {
    width = c.maxWidth;
    height = c.maxHeight;
    final console = _console;
    final child = this.child;
    if (child != null && _rows != null) {
      var h = appRows;
      if (inline) {
        final asks = child.getMaxIntrinsicHeight(width);
        h = asks < 1 ? 1 : (asks < h ? asks : h);
      }
      child
        ..layout(BoxConstraints.tight(width, h))
        ..parentData.dy = height;
    } else if (inline && console != null) {
      final h = _heightOf(console, height);
      child?.layout(BoxConstraints.tight(width, height - h));
      child?.parentData.dy = 0;
    } else {
      child?.layout(c);
      child?.parentData.dy = 0;
    }
    _laidOut = true;
    final overlay = _overlay;
    if (overlay != null) {
      _place(overlay);
    }
    if (console != null) {
      _place(console);
    }
    final hint = _hint;
    if (hint != null) {
      _place(hint);
    }
  }

  /// Lays [panel] out and puts it in its place.
  void _place(RenderObject panel) {
    final at = panel.parentData;
    if (!identical(panel, _overlay)) {
      // the console or the line of the debug keys, at the bottom
      final h = _heightOf(panel, height);
      panel.layout(BoxConstraints.tight(width, h));
      at
        ..dx = 0
        ..dy = height - h;
    } else {
      final w = panel.getMaxIntrinsicWidth(height);
      final fits = w < width ? w : width;
      panel.layout(BoxConstraints.tight(fits, _heightOf(panel, height)));
      at
        ..dx = width - fits
        ..dy = 0;
    }
  }

  /// As tall as [panel] asks to be, at most [most].
  int _heightOf(RenderObject panel, int most) {
    final h = panel.getMaxIntrinsicHeight(width);
    return h < most ? h : most;
  }

  /// The deepest repaint boundary of the child that holds the cells [x],
  /// [y], [w] × [h] of this view; the view when none does.
  RenderObject _under(int x, int y, int w, int h) {
    RenderObject found = this;
    var o = child;
    var ox = 0;
    var oy = 0;
    while (o != null) {
      final at = o.parentData;
      ox += at.dx;
      oy += at.dy;
      if (x < ox || y < oy || x + w > ox + o.width || y + h > oy + o.height) {
        break;
      }
      if (o.isRepaintBoundary) {
        found = o;
      }
      RenderObject? next;
      final (px, py) = (ox, oy);
      o.visitChildren((c) {
        final at = c.parentData;
        final cx = px + at.dx;
        final cy = py + at.dy;
        if (next == null &&
            x >= cx &&
            y >= cy &&
            x + w <= cx + c.width &&
            y + h <= cy + c.height) {
          next = c;
        }
      });
      o = next;
    }
    return found;
  }

  @override
  void paint(PaintContext ctx) {
    final child = this.child;
    if (_rows != null) {
      _paintLines(ctx);
    } else if (child != null) {
      paintChild(ctx, child);
    }
    final highlight = _highlight;
    if (highlight != null && _rows == null) {
      paintHighlight(ctx, highlight);
    }
    final overlay = _overlay;
    if (overlay != null) {
      paintChild(ctx, overlay);
    }
    final console = _console;
    if (console != null) {
      paintChild(ctx, console);
    }
    final hint = _hint;
    if (hint != null) {
      paintChild(ctx, hint);
    }
  }

  /// Whether the outline or a panel painted after [child] reaches the
  /// cells.
  @override
  bool paintsOver(RenderObject child, int x, int y, int w, int h) {
    if (identical(child, this.child)) {
      return _rows == null &&
          (_outlines(x, y, w, h) ||
              _reaches(_overlay, x, y, w, h) ||
              _reaches(_console, x, y, w, h) ||
              _reaches(_hint, x, y, w, h));
    }
    return identical(child, _overlay) && _reaches(_console, x, y, w, h) ||
        !identical(child, _hint) && _reaches(_hint, x, y, w, h);
  }

  /// Paints the outline and the panels after [child] that reach the cells.
  @override
  void paintOver(
    PaintContext ctx,
    RenderObject child,
    int x,
    int y,
    int w,
    int h,
  ) {
    final app = identical(child, this.child);
    final highlight = _highlight;
    if (app && _outlines(x, y, w, h)) {
      paintHighlight(ctx, highlight!);
    }
    final overlay = _overlay;
    if (app && _reaches(overlay, x, y, w, h)) {
      paintChild(ctx, overlay!);
    }
    final console = _console;
    if ((app || identical(child, overlay)) && _reaches(console, x, y, w, h)) {
      paintChild(ctx, console!);
    }
    final hint = _hint;
    if (!identical(child, hint) && _reaches(hint, x, y, w, h)) {
      paintChild(ctx, hint!);
    }
  }

  /// Whether the outline of [highlight] reaches the cells [x], [y], [w] ×
  /// [h].
  bool _outlines(int x, int y, int w, int h) {
    final o = _highlight;
    return o != null && highlightReaches(o, x, y, w, h);
  }

  /// Whether [panel], when shown, reaches the cells [x], [y], [w] × [h].
  static bool _reaches(RenderObject? panel, int x, int y, int w, int h) {
    if (panel == null) {
      return false;
    }
    final at = panel.parentData;
    return at.dx < x + w &&
        x < at.dx + panel.width &&
        at.dy < y + h &&
        y < at.dy + panel.height;
  }
}
