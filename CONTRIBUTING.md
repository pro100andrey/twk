# Contributing to twk

## The repository

One pub workspace: the root's `pubspec.yaml` (`twk_workspace`, no package
of its own to publish) lists every package under `packages/` — the core
is `packages/twk_core` — and every tool's package under `tool/`,
resolved together by one `dart pub get` at the root into one
`pubspec.lock`. The templates under `packages/twk_dev/templates/` stay
out: scaffolds of apps of their own that `twk create` copies out of the
repository, each with its own `dart pub get` and lock.

The conventions code, docs and tests are written to are in
[doc/internals/quality/README.md](doc/internals/quality/README.md).

What is here besides `packages/`:

* `tool/`: the checks (`tool/xtask.dart`, the tasks of `xtask.yaml`), the
  frame benchmark (`tool/bench.dart`, its scenarios in
  `tool/frame_scenarios/`, the allocation profiler in `tool/alloc/`),
  end to end runs in a pseudo-terminal (`tool/pty_run.py`, its output
  replayed into the test emulator by `tool/replay.dart`), the web builds
  (`tool/web_check.dart`), the docs and coverage reports
  (`tool/doc_snippets/`, `tool/coverage/`) and the generator of the
  core's Unicode tables (`tool/gen_unicode.dart`);
* `test/tool/`: the tests of those tools;
* `editors/vscode/`: a VS Code extension, a preview: twk apps run and
  debugged in a terminal of its own, with hot reload and an inspector
  (packaged as a `.vsix`, not published);
* `doc/`: the documentation, its index `doc/README.md`; `doc/guides/`,
  the guides, their Dart the files of `packages/twk/example/guides/`
  (`packages/twk/test/example/guides_test.dart` holds them together).
* `doc/widgets/`: the widget catalog, written from the gallery
  (`packages/gallery/tool/catalog.dart`).
* `skills/twk/`: the skill that teaches a coding agent twk; its
  `references/` are written from `doc/widgets/` and `doc/guides/`
  (`tool/skill_references`), its Dart compiled by
  `packages/twk/test/skill_test.dart`. twk_dev packs it for `twk agents`
  (`packages/twk_dev/tool/pack_skill.dart` into
  `lib/src/agents/skill.g.dart`, as it packs the templates), and a change
  to the skill fails twk_dev's `test/agents_test.dart` until
  `dart run tool/pack_skill.dart` is run in `packages/twk_dev`.
* `doc/internals/`: the conventions code, docs and tests are written to
  (`quality/`), the performance surveys against other terminal
  libraries (`perf/`) and the public names of the published packages
  (`api/`, written by `tool/api_names/`).

```bash
dart pub get                                       # the whole workspace
dart run tool/xtask.dart quick                     # pub get, analyze, format
dart run tool/xtask.dart handover -j auto          # every check of a handover
dart run tool/xtask.dart --list                    # the checks, by gate
dart run packages/twk_core/example/chat_demo.dart  # the core's demo
dart run packages/gallery/bin/gallery.dart         # the widget gallery
```

[CONTRIBUTING.md](CONTRIBUTING.md) says what each check is and when the
benchmark is owed; the core's design
([packages/twk_core/doc/design/](packages/twk_core/doc/design/README.md)),
[§2](packages/twk_core/doc/design/testing.md) and
[§4](packages/twk_core/doc/design/running.md), how the end to end runs and
the benchmark work.

## Checks

The checks are tasks in `xtask.yaml`, run by
[xtask](https://pub.dev/packages/xtask), a dev dependency (nothing to
install): `dart run tool/xtask.dart <gate or task>`, or `xtask <gate or
task>` with xtask activated (`dart pub global activate xtask`), which
hands the run to `tool/xtask.dart`. `--list` prints them by gate,
`--graph <gate>` what a gate pulls in, `--dry-run <name>` the commands it
would run, `--why <task>` what reaches a task.

```bash
dart run tool/xtask.dart quick              # while working: pub get, analyze, format
dart run tool/xtask.dart handover -j auto   # before a pull request: must pass
dart run tool/xtask.dart bench              # when the frame path changed (below)
```

- `-j auto` runs the checks that don't depend on each other at once; it
  prints each task's output whole when it ends. Without `-j` they run one
  at a time.
- `handover` is: `xtask.yaml` valid; `dart format` changing nothing; the
  workspace's `dart pub get` and each template's; in every package
  `dart analyze --fatal-infos` and, where it has `test/`, `dart test`;
  the root's analyze (`pro_lints/recommended`, strict casts, inference
  and raw types, and twk_lints' plugin) and its tests (`test/tool/`, the
  tools' tests);
  every ```` ```dart ```` example of a `///` comment in `lib/` analyzed
  in its package (`doc-snippets`); each page of the gallery's Code tab
  run in twk's tester and held to what its stage shows (`gallery-code`),
  the gallery's golden screens being its `dart test`, drawn as the SVGs of
  `packages/gallery/doc/shots/` and failed where those are stale
  (`gallery-shots`), and written into the widget catalog, `doc/widgets/`,
  failed where it is stale (`catalog`), and from the catalog and the guides
  the twk skill's references, `skills/twk/references/` (`tool/skill_references`),
  failed where they are stale (`skill-references`); the public names of the seven
  published packages, top-level, as their libraries export them (the
  analyzer's element model), one `library kind name` line each in
  `doc/internals/api/<package>.txt`, failed where those are stale or a name
  too general for an export has no exception
  (`tool/api_names/banned_names.txt`, each exception with its reason; an
  exception that matches nothing fails too) (`api-names`); and the chat demo
  end to end in a pseudo-terminal, fullscreen and inline, its output
  then through the test emulator (`e2e-fullscreen`, `e2e-inline`). The
  end to end is what a change to anything that reads from or writes to
  the terminal has to pass.
- `wasm-alloc`, in `handover` and `ci`, is the check `bench` cannot make, as
  `bench` runs the VM: twk_term's emulator compiled with dart2wasm
  (`tool/wasm_alloc/bin/probe.dart`, through its public API; the loads that
  make the emulator's image events, and the widget's frame with images, are
  in `bin/images_probe.dart`, apart because dart2wasm keeps the events of a
  program that assigns `onEvent`: `WA_PROBE`, `lib/harness.dart`) and run under
  node on 15 standard loads, generated in `tool/wasm_alloc/lib/loads.dart`
  (text, SGR, scrolling, regions, erasing, CJK, emoji, titles and links, a
  skipped DCS, a UI's frames), the bytes V8's GC log says a later pass over
  a load allocated (the first two fill the scrollback and grow the tables;
  between forced collections; five passes are measured and the least
  counts, as the first of them carries what the engine allocates tiering
  up, more of it on a loaded machine), per byte of input, held to a budget each in
  `tool/wasm_alloc/lib/budgets.dart`. About 5 s, most of it the compile;
  skipped, saying so, where node is not on the `PATH` or logs collections in the old `key=value` format (node 26 does it as JSON, 22 does not),
  and where the Dart SDK is older than the one the budgets were measured
  with (`budgetSdk` in `budgets.dart`: an older dart2wasm allocates where it
  does not; CI's 3.13.7, the oldest the packages support, skips it). A budget is
  today's number plus 15 %, and a ratchet: a slice that allocates less runs
  `dart run tool/wasm_alloc/bin/wasm_alloc.dart --tighten` (twice, the runs
  agreeing), puts the lines it prints into `budgets.dart` and says the gain
  in its commit; a budget goes up only with its reason beside it. Where it
  fails it prints the bytes per kind of sequence (`--kinds` prints them
  alone, `--only=a,b` limits the loads); what it exists for are dart2wasm's
  allocations the VM does not make (a `fillRange` or `setRange` boxing per
  element, a closure called with an int, a `Map<int, _>` or `List<int>` on a
  hot path). Its tests are the package's own (`tool-test`), one of them
  compiles the probe.
- `terminfo-check`, in `handover` and `ci`, holds twk_term's emulator to what
  its `TERM=xterm-256color` promises: each capability of `infocmp -1 -x
  xterm-256color` (checked in as `tool/term_conformance/lib/src/terminfo_table.dart`
  with the ncurses that printed it; `dart run
  tool/term_conformance/bin/gen_table.dart` writes it again) is sent to the
  emulator through its public API, its parameters expanded as `tparm` does,
  and its effect on cells, cursor, modes, scroll region and attributes
  checked; each key capability against `sendKey`'s bytes, each reply
  capability (`u6`, `u8`, `rv`, `xr`) against the emulator's answer. A few
  seconds. A capability that fails is a bug (a tm task, named in the list) or
  an intended difference (with its reason) in
  `tool/term_conformance/lib/src/terminfo_known.dart`; that list only
  shrinks: a failure not in it fails the check, and so does an entry that
  passes. `doc/internals/terminal/terminfo.md` is written from the run
  (`dart run tool/term_conformance/bin/terminfo_check.dart --write`) and
  failed where it is stale. The tool package's tests (`tool-test`) include
  that every capability has a check, and that a wrong value of 28 of them
  fails its check.
- `features-check`, in `handover` and `ci`, holds the table of what
  twk_term's emulator speaks to its tests. Each sequence, mode, query and
  protocol is a row of `tool/term_conformance/lib/src/features_table.dart`
  with a status (supported, ignored on purpose, answered as not supported,
  not spoken) and the tests that hold it, each named `file :: full name` as
  `dart test --reporter json` lists it; the check runs the package's suite
  (without the `process` tests, some seconds) and fails on a row that names
  a test the run does not have or that did not pass, on a supported or
  answered-as-not-supported row that names none, on a row not spoken that
  says neither why nor in which report (`esctest:` a category of
  `esctest/known.tsv`, `census:` a key of the census, `doc:` a document of
  `doc/internals/terminal/`), and on a `packages/twk_term/doc/emulation.md`
  whose tables and "Not spoken" list (between the `features:` and
  `not-spoken:` markers) are not what the rows say. To fix it: a feature
  added or taken out is a row added or changed in the table, with the test
  that holds it (a test renamed is its rows' names changed); `dart run
  tool/term_conformance/bin/features.dart --write` writes the lists again,
  and the file is committed with the change. The table's own tests are the
  tool package's (`tool-test`).
- `alloc-follow`, in `handover` on Linux, runs the allocation profiler's
  `log-follow` scenario under a minute's bound: a followed file's cancel
  under a clock nobody moves, which nothing else runs.
- The VS Code extension (`editors/vscode`) is in `handover` too: its
  `npm ci`, the twk terminal widget compiled with dart2wasm
  (`vscode-terminal`, the Dart SDK only), its compile (tsc), its unit tests,
  the widget run in a headless Chrome through the extension's own loader
  (`vscode-webview`) and its `.vsix` (`vscode-package`, vsce, the file list
  checked; nothing is published), run in a copy of their own under
  `.dart_tool/vscode/`. These need node and npm on the `PATH` (the webview
  check Chrome as well) and are skipped, saying so, without them.
- The extension's release build is `vscode-release`, in no gate: that
  `.vsix` as `build/vscode/twk-vscode-<version>.vsix`, for uploading by
  hand, refused while the CHANGELOG's first section is not the version or
  the sources are uncommitted. It is never skipped: without node it fails.
- No test waits on the wall clock: apps and timers run on a fake clock
  the test moves (`t.pump`, `clock.elapse`, `clock.elapseUntil`), real
  events are awaited with twk_test's `waitFor`/`waitUntil`. twk_lints'
  `wall_time_in_tests` fails the analysis on a `Future.delayed`, `sleep`,
  `Timer` or `Stream.periodic` under `test/`; an
  `// ignore: twk_lints/wall_time_in_tests` takes its reason on the
  comment above it, and only where real time is what is measured.
- `--keep-going` reports every failure instead of stopping at the first.
  `--only` runs the per-package steps in some packages only:
  `dart run tool/xtask.dart handover -j auto --only 'packages=packages/twk/*,packages/twk_core/*'`.
  A single task runs by its name (`dart run tool/xtask.dart pkg-test`),
  and what follows `--` goes to its command.
- When the frame path changed, the code a frame or input runs through
  (the core's `canvas.dart`, `surface.dart`, `presenter.dart`, `style.dart`,
  `fill.dart`, `byte_sink.dart`, `screen.dart`, `app.dart`, `render/`,
  `unicode/`, `input/parser.dart`, `terminal/outbox.dart`): `bench`, the
  frame benchmark, against the commit the work started from
  (`BENCH_BASELINE=<rev>`), with its report in the pull request. It fails
  when a scenario writes more bytes per frame, retires more than 2 % more
  user-space instructions per frame (`instructions:u`, counted by
  `perf_event_open` over a fixed number of frames: a count of the thread's
  own work, so a loaded machine or the code's placement does not move it;
  where the kernel refuses the counter the report says so and the times
  judge alone), or is slower by more than 5 % with instructions not within
  1 % of the baseline's. A time loss over the same instructions (within
  1 %) and the same bytes is `layout`: AOT times of unchanged code move by
  up to 10 % between builds with where loops fall across cache lines and
  branch-predictor slots, so it is reported, with the ratios of `cycles:u`
  and L1i misses per frame beside it, and not failed; unless the L1d read
  misses added a frame (over 100, at 20 cycles each) explain a quarter or
  more of the cycles:u lost: a bigger footprint loses time over the same
  instructions too, and that is `time`, failed. Where the kernel has no L1d
  event the layout rule is the instructions' alone. The report's last
  column, `decided by`, says per scenario which criterion decided it
  (`bytes`, `instructions`, `time`, `layout`, `time, not counted`, `ok
  (instructions)`, `ok (time)`); `tool/bench_judge.dart` is that rule.
  It pins itself to one CPU
  (`BENCH_CPU`) and keeps the other heavy
  steps off it where `taskset` is there, under a lock (`BENCH_LOCK`,
  `/tmp/twk/bench.lock`) two benchmarks on one machine never share; run
  it on a quiet machine. Not pinned, its times are reported, not failed.
- `ci` is all of it, the benchmark last and alone, and two more:
  `browser-test`, twk_web's tests in Chrome (`CHROME_EXECUTABLE`, else the
  first of `google-chrome-stable`, `google-chrome`, `chromium` on the
  `PATH`; skipped without one), which needs the network. Its packages'
  tests are all but the slowest's: those of `twk_ssh`, `twk_dev` and `twk`
  are `ci-tests`, which CI runs in a second Linux job beside it.
- CI (`.github/workflows/ci.yml`) runs `ci` and `ci-tests` on Linux, side
  by side, and `ci-os` on macOS and Windows: on macOS every package's
  tests and the end to end runs, on Windows the tests of `twk_core`,
  `twk` and `twk_test`; the
  benchmark is Linux's (`platforms:` in `xtask.yaml`). Each step of a workflow
  runs one gate: `workflows-check` (`--check-ci`), in `handover`, refuses
  anything else, so a check is added to `xtask.yaml`, never to the
  workflow.
- The public names are files, `doc/internals/api/<package>.txt`, so that
  every public name added, renamed or removed shows in the diff of the
  pull request that does it: `api-names` writes them again, and fails
  where that changed a file (commit the new files with the change). Before
  each release up to 1.0, the diff of these files over the cycle is read;
  at 1.0 they freeze, additions only. A name too general for an export
  (`Link`, `Status`, `log`, ...) fails the task unless
  `tool/api_names/banned_names.txt` has an `allow <package> <name> -- <reason>`
  line for it; an `allow` line that matches no name fails as well, so the
  list does not rot. The packages' `exports_test` stays for what it
  does, which is another thing: the names say nothing of it.
- On demand, not in a gate: `undocumented` and `coverage` write reports
  to `doc/internals/quality/` (not committed); `-- <package>...` makes
  those packages' only. `pub-check` says whether the seven packages of a
  release are ready for pub.dev: `publish_to`, the errors of `dart pub
  publish --dry-run`, every file git tracks in `lib/` and `bin/` in the
  archive it lists, and pana's score with what lost points (pana
  activated with `dart pub global activate pana`; skipped without it;
  a package with `screenshots:`, twk, failed without libwebp's `cwebp`,
  `webpinfo` and `gif2webp` on the `PATH`, which pana converts them with; a
  package that depends on one of this repository's not on pub.dev yet is
  not scored). `publish-core`, `publish-twk`, `publish-test`,
  `publish-lints`, `publish-term`, `publish-rich` and `publish-dev`
  publish them, each after those it depends on and its own package's
  `check-<name>`, which pana scores there, once they are on pub.dev (a
  package it cannot score fails it), `publish-dev` all seven in order,
  once `dart pub login` has: the version named in the changelog, the
  package as HEAD has it, then the upload, waited for until pub.dev
  serves it, and the version tagged `<name>-v<version>` at HEAD, the tag
  pushed and released on GitHub with its changelog entry (`gh` on the
  `PATH`, else the release is left out, said so). A version pub.dev serves
  already is skipped, and not tagged, so a run again after one failed
  takes up where it stopped. `tag-release` tags a version published before
  at the commit it went out from: `dart run tool/xtask.dart tag-release --
  packages/twk_core <commit>` (HEAD where none is given); run again, it
  makes only what is missing, and it never moves a tag.
- A package that depends on riverpod, bloc, analyzer or dartssh2 needs
  the network on its first `dart pub get`. `packages/twk_ssh`'s tests run
  OpenSSH's `ssh` and `ssh-keygen` where they are on the `PATH`.
