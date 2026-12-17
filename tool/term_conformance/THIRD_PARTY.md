# Third-party material

`ref/` holds test data of two projects, used as oracles for twk_term's
emulator (`doc/internals/terminal/ref-tests.md`). Neither is linked into
anything that ships: it is read by `tool/term_conformance`'s tests only.

`ref/upstream.json` records the repository and commit each was taken from;
`dart run tool/term_conformance/bin/ref_refresh.dart <alacritty> <libvterm>`
(checkouts of the two repositories) writes `ref/` again from them, and a test
holds the commits named below to those in `ref/upstream.json`.

## Alacritty

- What: the cases of `alacritty_terminal/tests/ref/` (45): for each a
  recording of what a program wrote (`ref/alacritty/<name>.rec`, unchanged)
  and the grid Alacritty's terminal ended with.
- Source: <https://github.com/alacritty/alacritty>, commit
  `3eb15387addf2861e07fbc02c3aa628725199333` (2026-12-10).
- Licence: Apache License 2.0 (Alacritty is Apache-2.0 or MIT); the text is
  `ref/alacritty/LICENSE-APACHE`.
- Changes (Apache-2.0, section 4b): the expected grid, a JSON file of one
  cell per object (`grid.json`, 46 MB for the 45 cases), is rewritten as one
  JSON array of runs of equal cells per row (`ref/alacritty/<name>.grid`),
  rows top to bottom, history first; named colors become palette indices,
  `config.json`'s history size and `size.json`'s size go into the first line.
  Nothing else is changed. The conversion is
  `lib/src/ref/alacritty_convert.dart`.
- Copyright: Copyright 2020 The Alacritty Project (the appendix of its licence text).

## libvterm

- What: the test scripts `t/*.test` (43 files), as they are:
  `ref/libvterm/*.test`.
- Source: <https://github.com/neovim/libvterm> (Neovim's fork of Paul
  Evans' libvterm), commit `934bc2fbf21800ac3458a499df8820ca5fb45fd3`
  (2025-11-20).
- Licence: MIT; the text is `ref/libvterm/LICENSE`.
- Copyright: Copyright (c) 2008 Paul Evans <leonerd@leonerd.org.uk>.
