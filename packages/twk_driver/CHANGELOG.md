# Changelog

## 0.5.0

Changed:

- Depends on `twk`, `twk_core` and `twk_term` `^0.5.0`.
- The real-time inventory (`DESIGN.md`) lists the timers of the log-file
  scan and of a followed `LogController.file`'s poll.

## 0.4.0

The first release.

- `Session` runs and drives a `twk` app as a real process in a
  pseudo-terminal: `press`, `pressKey`, `type`, `paste`, `resize`, `tap`,
  `find`, `waitForScreen` and `waitFor`, each input returning at the frame
  that handled it (`type('')` and `paste('')` return immediately; `close` is
  idempotent).
- Ports: `Session.start` composes `TerminalPort`, `ScreenPort`,
  `AppServicePort` and `ProcessPort` (`Session.compose` and `Session.attach`
  accept custom adapters). `PtyCommandPort` runs arbitrary non-twk CLI
  programs in a pty, and `ScreenView.updating` reports active DEC 2026 updates.
- Driven time (`Session.start(driven: true)` by default): the app runs under
  `TWK_DRIVEN` with a `DrivenClock` controlled via `Session.clock` and
  `waitFor(test, budget, io)`. Quiet apps fail immediately (`QuietApp`),
  concurrent waits track independent deadlines, throwing predicates fail
  their wait, and spin-looping self-re-arming timers are detected early.
- App log & diagnostics: steps and `ExitResult`/`AppEnded` capture `twk.log`
  records, with `Session.log` and `Session.logCount` exposing recent output.
- Trace recording (`Session.start(trace: TraceOptions(path))`): writes
  `<path>.cast` (asciicast with per-step markers) and `<path>.trace.jsonl`
  (action, finder, hit test, frames, widget tree and log per step), plus
  `ByteLog`. `Cast`, `CastEvent`, `CastHeader` and `CastWriter` are
  re-exported from `twk_dev`.
- `treeText` formats `ext.twk.tree` responses as indented text, and
  `VmAppClient` / `AppClient` provide direct VM-service access.
- `PtyProcessPort` and `PtyCommandPort` isolate launched processes from outer
  `NO_COLOR` and `FORCE_COLOR` shell variables.
