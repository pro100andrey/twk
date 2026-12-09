# Implicit links between parts

The rule: a link between two parts is explicit, a parameter or an object
passed at the edge, unless the ambient form is the point. This is the list
of the links in `packages/*/lib` and `tool/*/lib` that are not explicit:
zone values, `IOOverrides`, the process's environment, static and
top-level mutable fields, Expandos and Symbol keys. For each it says where
the link is set and where it is read, and the reason it is the ambient
form. A new one is added here with its reason, or made a parameter.

Paths are under `packages/` unless they start with `tool/`. A place is
named by its symbol (`Class.member`, a top-level name) and its file, not
by a line, so that the list drifts less; `rg` finds the symbol.

| # | link | set → read | why it is ambient |
| --- | --- | --- | --- |
| 1 | the `TWK_*` environment | the shell → `TwkApp` (`twk_core/lib/src/app.dart`), `AppBinding` (`twk/lib/src/binding/app_binding.dart`), the terminal layer (`twk_core/lib/src/terminal/`), `DrivenStart` and `editorCommand` (`twk/lib/src/`), `defaultBlockMode` (`twk_rich/lib/src/image/blocks.dart`) | read at the edge, given as a parameter |
| 2 | `log()` finds its app's sink | `LogSink.run`, `TwkApp` (`twk_core/lib/src/app.dart`) → `log()` (`twk_core/lib/src/log.dart`) | like `print` |
| 3 | (gone) `Cli.current` | was a zone value of `Cli.run` | removed: the `Cli` is passed |
| 4 | `runningTester` | `testTwk` (`twk_test/lib/src/tester.dart`) → `runningTester`, read by the finders (`twk_test/lib/src/finders.dart`) | a `Matcher` gets no tester |
| 5 | fake time: FakeClock and SyncClock zones | `FakeClock.run` (`twk_test/lib/src/fake_clock.dart`), `SyncClock` (`tool/alloc/lib/sync_clock.dart`) | replacing timers is what a zone is for |
| 6 | the tester's stderr through `IOOverrides` | `TwkTester` (`twk_test/lib/src/tester.dart`, `IOOverrides.runZoned`) → `printError` (`twk_core/lib/src/platform/io.dart`), called by `TwkApp` | catches the app's own `stderr` |
| 7 | test seams kept in statics | the tests → `AppBinding.runEditor`, `AppBinding.postEvent` (`twk/lib/src/binding/app_binding.dart`) | stand in for process-wide things |
| 8 | the service extensions' registry of running apps | `AppBinding._runningApps`, `_registered` (`twk/lib/src/binding/app_binding.dart`) | the service is global |
| 9 | `TWK_UPDATE_GOLDENS` and `updateScreenFilesOverride` | the shell → `updateScreenFilesVariable` (`twk_test/lib/src/screen_file.dart`) | package:test passes no flags |
| 10 | state kept in an `Expando` beside its object | see the entry | same package, visible API |
| 11 | statics private to one file, set and read there | see the entry | a hooks API, guards, speed |
| 12 | Symbol keys `#pointerShape`, `#progress` | `TerminalStatus._pointerKey`, `_progressKey` (`twk/lib/src/binding/terminal_status.dart`) → `TerminalStateBackend.setTerminalState` (`twk_core/lib/src/terminal/terminal.dart`) | the caller owns the key |
| 13 | counters a test reads | lib increments, tests read | never read by the library |
| 14 | the gallery pages' top-level state | `gallery/lib/src/pages/overlays/` (`contextmenu.dart`, `modalbarrier.dart`, `windowlayer.dart`), `rich/qrcode.dart` (`qrEncodes`) | app code |

## The entries

- **1, the `TWK_*` environment.** `TwkApp` and `AppBinding` take
  `Map<String, String>? environment`; null is the process's, with the
  terminal's settings over it (`TwkApp.environment`,
  `TwkApp._environmentOn`, `TerminalBackend.settingNames`). Every
  variable twk reads, and who reads it:
  - `TWK_DEBUG`: `TwkApp.debugNames` once (the core's names, `debugNamesRead`),
    the rest through `DebugAids` (`AppBinding`'s `_binding.twkApp.debugNames`);
    `TWK_SCREEN_READER`: `AppBinding._readerAsked`. Both are in
    `settingNames`, so a terminal that serves an app may set them.
  - `TWK_LOG` (the log file's path): `TwkApp`'s default `LogSink`;
    `TWK_EDITOR` (the editor's command): `editorCommand`
    (`twk/lib/src/debug/editor.dart`), called by `AppBinding` with
    `twkApp.environment`. Not in `settingNames`: a file to write and a
    command to run are not the terminal's to name.
  - `TWK_GRAPHICS`, `TWK_PLAIN`, `TWK_TRACE_INPUT`, `TWK_TRACE_OUTPUT`:
    the terminal layer, read there from the environment it is given
    (`twk_core/lib/src/terminal/terminal.dart`, `plain.dart`).
  - `TWK_SHELL`: `LocalAddress.shellVariable` (`terminal/address.dart`),
    which `Terminal.open` (`terminal/socket.dart`) takes ahead of the
    project's address file; a `twk shell` passes it to the app it starts.
  - `TWK_DRIVEN`: `drivenVariable`, read by `DrivenStart.of`
    (`twk/lib/src/binding/driven_start.dart`) for `runApp` and the `Cli`'s
    system terminal; set by `twk_driver`'s session
    (`twk_driver/lib/src/session.dart`) in the environment of the process
    it starts. The binding never reads it.
  - `TWK_IMAGE_BLOCKS`: `defaultBlockMode`
    (`twk_rich/lib/src/image/blocks.dart`), from the environment given.
  - `TWK_UPDATE_GOLDENS`: entry 9.

  `runApp` and the console's session pass nothing and read the process's.
  `TwkTester.pumpWidget` and `tool/alloc` (`tool/alloc/lib/app_run.dart`)
  pass `const {}`, so a variable the developer exported changes no test.
  `twk_dev` reads `TWK_DEBUG` and `TWK_SCREEN_READER` from the process
  because it is an edge (`run.dart`, `inspect.dart`). The core's own tests
  that make a `TwkApp` directly give no `environment` and read the
  process's.
- **2, `log()` for app code.** `log()` is a top-level function like
  `print`, called with no handle. The zone `LogSink.run` and `TwkApp` start
  catches `print` (`printToLog`, `twk_core/lib/src/log.dart`) and holds
  the sink under `logSinkKey` (a zone value, which the core does not
  export), where `log()` reads it. The library's own warnings are not this
  link: a render object reports through `PipelineOwner.onLog`
  (`twk_core/lib/src/render/pipeline.dart`), set by `TwkApp`, by
  `HeadlessTerminal`'s tree (`twk_core/lib/src/headless.dart`) and by the
  console's `widgetLines` (`twk/lib/src/cli/lines.dart`, `cli.dart`), and
  fall back to `log()` only where no route is set.
- **3, `Cli.current`: gone.** `Cli.run` hands the body its `cli`, and a
  program passes it on to its helpers; no zone value or default `Cli` is left.
- **4, `runningTester`.** It exists so that `expect(find.text('x'),
  findsOneWidget)` works: package:test's convention, flutter_test's `find`
  works the same way. Outside `testTwk`, `Finder.evaluate` throws a
  `StateError` rather than finding nothing.
- **5, FakeClock and SyncClock.** Neither holds a zone value. The app's
  clock is passed explicitly (`clock: clock.clock`); the zone only
  replaces timers and microtasks, as fake_async does.
- **6, `IOOverrides` for stderr.** `TwkTester.stderrLines` is what the
  app wrote to stderr, including its own `stderr.writeln`, which only an
  override catches. The core's report at exit goes through `printError`
  the same way. A parameter would catch only the core's.
- **7, `AppBinding.runEditor` and `AppBinding.postEvent`, `LocalAddress.chmod`, `Screen.sweepFloor`.** They stand in
  for spawning the editor, the VM service's event stream, POSIX `chmod(2)`
  failures, and frame-count sweeps. Each is `@visibleForTesting`, and tests
  restore it in `tearDown`
  (`editor_test.dart`, `hot_reload_test.dart`, `service_extensions_test.dart`
  under `twk/test/`; `address_test.dart` and `style_sweep_test.dart` under
  `twk_core/test/`).
- **8, `_runningApps`, `_registered`, `_active`, and `_restart*`.** VM service
  extensions are registered once per isolate, from the root zone (`Zone.root.run`
  in `AppBinding`'s `registerServiceExtensions`), so the "app that started last"
  registry is global because the service is. `DisposalTracker._active`
  (`twk/lib/src/foundation/change_notifier.dart`) tracks live tracked notifiers
  for a test (`twk_test` sets it at test start and clears it in `dispose`).
  `_restartKeep`, `_restartGeneration`, and `_restartReplacing`
  (`twk/lib/src/platform/hot_restart.dart`) coordinate root-isolate lifetime
  across VM service hot restarts. `_tempDirectory`
  (`twk/lib/src/platform/io.dart`) caches the process temp dir across `tempFile`
  calls (`@visibleForTesting` reset).
- **9, `TWK_UPDATE_GOLDENS`.** An environment variable is how golden files
  are refreshed (`TWK_UPDATE_GOLDENS=1 dart test`, `updateScreenFilesVariable`),
  and `updateScreenFilesOverride` is its test seam.
- **10, Expandos.** Each keeps the state of one object beside it, in the
  same package, read through a visible API. `rg 'Expando<'` over
  `packages/*/lib` lists them; by package:
  - `twk`: `GlobalKey._owners` (`framework/framework.dart`), `renderElements`
    (`foundation/render_elements.dart`), `_Arena._arenas`
    (`gestures/gesture_detector.dart`), `TerminalStatus._ofApp`
    (`binding/terminal_status.dart`), `Style._penIds` (`style/style.dart`),
    `_warned`, `_caches` and a local `owners` (`style/marks.dart`), and
    file-private ones in `gestures/selection.dart` (`_mine`, `_taken`),
    `gestures/mouse.dart` (`_listenersOver`), `text/widgets.dart`
    (`_merged`, `_linkTaps`), `overlay/toast.dart` (`_toasts`),
    `animation/effect.dart` (`_blendings`), `editing/caret.dart`
    (`_holders`, `_rests`), `debug/inspector.dart` (`_ids`),
    `provider/inherited_provider.dart` (`_dependencies`),
    `cli/progress.dart` (a local `labels`).
  - the core: `PipelineOwner.textOrder` is an extension over `_textOrders`
    (`twk_core/lib/src/render/text.dart`; `_anyVisual` is a fast-path latch
    that changes no result), and debug-only ones that avoid a field in a
    release build: `_reported` (`render/overflow_indicator.dart`), `_hinted`
    (`render/flex.dart`), `RenderObject._debugStates`
    (`render/object.dart`).
  - elsewhere: `twk_rich` (`bigtext/big_text.dart` `_glyphs`,
    `markdown/markdown_view.dart` `_headingTexts`, `_made`, `_rowsMade`);
    `twk_test/lib/vt.dart` (`_lengths`); `gallery/lib/src/page.dart`
    (`_hintsOf`); and the analysis plugin's caches in `twk_lints/lib/src/`:
    `_inTests` (`test_directory.dart`), `MountedFlow._flows` and
    `_closureWrites` (`mounted_flow.dart`), `_twkClasses`
    (`twk_types.dart`).
- **11, file-private statics.** `HookElement._current`
  (`twk/lib/src/hooks/hook.dart`) is how a hook finds its element,
  which is what a hooks API is. `_inSelector`
  (`twk/lib/src/provider/inherited_provider.dart`) is an assert guard.
  `Element._attachingAt`, `_visiting`, `_unmountError`/`_unmountStack`
  (`twk/lib/src/framework/framework.dart`), `RenderObject._attaching` and
  `_cutTop`/`_cutBottom`/`_cutAt` (`twk_core/lib/src/render/object.dart`)
  pass a value to a tear-off without a closure per element: a speed
  choice inside one walk. Scratch buffers (`TextStops`, `GrowingInts`,
  segmenters) in `twk/lib/src/editing/` and `animation/` are reused the
  same way.
- **12, Symbol keys.** The key belongs to the caller of
  `setTerminalState`; nothing else reads it. The only risk is two callers
  picking the same Symbol; the core uses an `Object()` for its own key
  (`_bidiMode` in `twk_core/lib/src/terminal/terminal.dart`).
- **13, counters.** The library only increments them: `TextBuffer.joins`
  (`twk/lib/src/editing/text_buffer.dart`), `LogView.renderVisits` and
  `LogView.selectionLines` (`twk/lib/src/scroll/log_view.dart`) are
  `@visibleForTesting`; `LocalAddress._writes`
  (`twk_core/lib/src/terminal/address.dart`) numbers exclusive temp filenames
  per process; `comparedUnits` (`twk_rich/lib/src/markdown/appended.dart`, not
  exported) and `qrEncodes` (`gallery/lib/src/pages/rich/qrcode.dart`) are
  top-level. A test reading them cannot change behaviour.
- **14, the gallery pages.** State of a demo page kept across visits of
  its route, which its Code tab reads: `_copied` (`overlays/contextmenu.dart`),
  `_pressed` and `_dismissed` (`overlays/modalbarrier.dart`), `_closed` and
  `_count` (`overlays/windowlayer.dart`), `qrEncodes`
  (`rich/qrcode.dart`), each in the one file of the page. It is
  not a library link.

## Terminal capabilities

The window title and notifications are not an implicit link: the core
declares `WindowBackend` next to `SuspendableBackend`,
`TerminalStateBackend` and `MouseTrackingBackend`
(`twk_core/lib/src/terminal/terminal.dart`), and twk
checks for the interface, not for a concrete class
(`TerminalStatus` in `twk/lib/src/binding/terminal_status.dart`; the
binding's `_backend` checks in `app_binding.dart`). A backend that wraps another implements the
interface and forwards; one that does not gets nothing.
