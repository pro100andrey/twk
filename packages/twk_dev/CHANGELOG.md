# Changelog

## Unreleased

Fixed:

- `twk agents` and `twk doctor` no longer say a pub workspace's root "does not
  depend on twk" when one of its members does: the members listed under
  `workspace:` are read too, glob entries (`packages/*`) expanded.

## 0.4.0

Added:

- `twk mcp`: an MCP server on stdio (JSON-RPC protocol versions `2025-06-18`,
  `2025-03-26` and `2024-11-05`) that lets a coding agent drive a twk app
  through `twk_driver`: `start_app`, `screen`, `tree`, `find`, `press`, `type`,
  `tap`, `wait_for`, `elapse`, `hot_reload`, `logs` and `stop_app`. The app
  runs on driven time and stops cleanly when input ends or on SIGINT/SIGTERM,
  with calls bounded by the session patience. A `{"node": 42}` finder is
  accepted alone or inside composite finders. See `doc/mcp.md`.
- `twk decode <file>...` names what a recording (`.cast`) or the files
  `TWK_TRACE_INPUT` and `TWK_TRACE_OUTPUT` write hold, a row for each text
  run, control character, escape sequence, key, mouse event (including SGR-Pixels
  coordinates and `mouse moved` when no button is held), resize (`size
  80x24 → 100x30`) and frame timing (`full repaint` and ms after resize), with
  its time; `--frames`, `--only=output|input`, and `--grep=<regexp>` filter
  output, merging multiple files by time with strings escaped. The names match
  the VS Code extension's sequence log.
- `twk completion <bash|zsh|fish>` prints the shell's completion script for
  `twk` (subcommands, options, directory completion for `-C`, and `.cast`/
  `.tape`/`.dart` file completion).
- `twk doctor [-C <dir>] [--json]`: the terminal as twk probes it (TERM, name
  and version, colours, DEC 2026 and its source, notifications and desktop
  D-Bus check, kitty keyboard, graphics, links, cell size, probe timings), the
  project's twk package versions and sources (`locked`, `path`, `workspace`),
  Dart SDK, active `.dart_tool/twk` files, and skill staleness checks.
- `twk record --replay=<file>` (with `--replay-speed=<factor>|asap` and
  `--replay-then=handover|end`) replays recorded keystrokes into a command
  while filtering terminal query answers, and `--marker-key=ctrl+]` records
  markers (refusing conflicting control keys).
- `twk play` controls (Space, Left/Right, Home, `]`/`[`, `q`, Ctrl+C) with
  synchronized frame playback and status line.
- `twk test-from-cast <file.cast> [--out=<file>]` generates regression tests
  from recordings with golden screen files (`matchesScreenFile`), updated with
  `TWK_UPDATE_GOLDENS=1`.
- `twk tape --check`, plus `Wait Widget <Type>`, `Wait Text "<text>"`,
  `Click "<text>"` and `Click Key "<id>"` driven by app frames and hit testing.
- `twk inspect`: `g` opens the selected widget's source location in `$TWK_EDITOR`
  / `$VISUAL` / `$EDITOR`.
- `twk run` watches `lib/` of path/workspace dependencies (`package_config.json`,
  disablable via `--no-watch-deps`; a deleted or moved one is logged and
  dropped), plus `--debug=<aids>`, `--screen-reader`
  and `--plain`. `doc/run.md` documents recording `twk run` sessions.
- `twk create`: adds `ssh` (`twk_ssh`), `web` (`twk_web`), `riverpod`
  (`twk_riverpod`) and `bloc` (`twk_bloc`) templates, and adds a POSIX
  `driverTest` to `--template=app`.

Changed:

- `twk run` enables asserts by default (`--enable-asserts`; disable with
  `--no-asserts`).
- `twk tape` runs on `twk_driver`'s `Session` and `TapeClock`.

Fixed:

- `twk run` writes its VM-service file exclusively via
  `LocalAddress.writePrivate` (`0600` file, `0700` directory on creation) and
  cleans up safely on stop or write failure without uncaught errors.
- `twk play`, `twk tape` and `twk record` do not watch SIGTERM and SIGHUP on
  Windows, where watching them throws.
- `twk play` with no key read (stdin not a terminal), played to its end on a
  terminal, turns off what the recording left on (the alternate screen, a
  hidden cursor, mouse reports), as a stop does; written to a file, the end
  stays the recording's own.
- `twk agents` reports unchanged files as kept (and says `would write` /
  `would change` under `--dry-run`), leaves symlinked manifests as the
  project's own, and validates target paths up front before writing.
- `twk tape` clears `NO_COLOR` and `FORCE_COLOR` from the outer shell unless
  set in the tape's own `env`, so tape output is consistent across machines.
- `twk logs` and `twk create` treat a pseudo-terminal of no size as a
  terminal while leaving `/dev/null` non-interactive.

## 0.3.0

Added:

- `twk create` asks, in a terminal, for what its flags did not say: the template
  and the files for coding agents. `--agents=agents-md,skill` says them,
  `--agents=none` says none. Without a terminal it asks nothing and takes the
  defaults. `createApp`, `askCreate` and `canAsk` are the steps apart.
- `twk agents` writes the twk skill into a project's `.agents/skills/twk` and
  `.claude/skills/twk`, and a block between two markers into its `AGENTS.md`. Run
  again, it updates what a newer twk_dev changed. A manifest, `.twk-agents.json`,
  lists what it wrote: files not as it wrote them, and links, stay and are named.
  `--directory` names the project, `--dry-run` writes nothing. `agentsPlan` is the
  same as a function.

Changed:

- `twk create` makes a project take twk, twk_dev, twk_lints and twk_test at
  `^0.3.0`.

## 0.2.0

- Takes twk, twk_core and twk_term at 0.2.0, which have breaking
  changes, and `twk create` makes a project take twk, twk_dev, twk_lints
  and twk_test from pub at `^0.2.0`.

## 0.1.0

The first release.

- `twk create`: an app from a template (`app`, `dashboard`, `form`,
  `inline`), depending on twk, with twk_test and twk_lints.
- `twk run`: the app hot reloaded on save, its terminal kept.
- `twk inspect` and `twk logs`: the widget tree of a running app, and its
  log, over the VM service.
- `twk shell`: the terminal a twk app's editor extension talks to.
- `twk record`, `twk play` and `twk tape`: a session recorded as an
  asciicast, played back, or scripted and drawn as SVG; and
  `Cast.writes`, what a recording did to its terminal, which twk_test's
  `screenFrames` plays into the screens it showed, for a test.
