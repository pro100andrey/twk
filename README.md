# twk

Flutter's widget model for terminal apps in Dart: widgets, layout, the mouse,
hot reload, and tests that run the real app, with no sleeps and no flakes.

![The widget gallery: the Table page in the dark theme](packages/gallery/doc/shots/screens/table-dark.svg)

## What it looks like

A widget is the one you know from Flutter, and its test runs it for real:

```dart
final class _CounterState extends State<Counter> {
  var _n = 0;

  @override
  Widget build(BuildContext context) => KeyBindings({
    'up': () => setState(() => _n++),
  }, child: Text('Count: $_n'));
}

testTwk('Up counts', (t) async {
  await t.pumpWidget(const Counter(), size: (20, 3));
  await t.press('up up up');
  await t.pump();
  expect(t, containsLine('Count: 3'));
});
```

## Getting started

```sh
dart pub global activate twk_dev
twk create my_app
cd my_app
dart pub get
dart run twk_dev:twk run bin/main.dart
```

`twk create` asks which app to write: with the notes app, the default, that
is a list of notes running in your terminal. Edit a file in `my_app/lib/` and
save: the app shows the change and keeps its state. Ctrl+Q quits.

To see every widget, clone this repository and run the gallery:

```sh
dart pub get
dart run packages/gallery/bin/gallery.dart
```

## For coding agents

A model that does not know twk writes Flutter's API from memory, and twk's
names, units and defaults differ. The repository carries a skill for it,
[`skills/twk/`](skills/twk/SKILL.md): where twk differs from Flutter, the
catalog of widgets with every option, and the guides.

In a project that uses twk, `dart run twk_dev:twk agents` writes the skill
(the one that comes with the twk_dev you have, no network) to
`.agents/skills/twk` and `.claude/skills/twk`, and a block pointing to it to
`AGENTS.md`, keeping the rest of that file; run again, it updates them. See
[twk_dev](packages/twk_dev/README.md#for-coding-agents).

Or take the skill from here by hand: copy `skills/twk` to `.agents/skills/twk`
(or `.claude/skills/twk` for Claude Code) in your project:

```sh
git clone --depth 1 https://github.com/pro100andrey/twk /tmp/twk
mkdir -p .agents/skills
cp -r /tmp/twk/skills/twk .agents/skills/twk
```

## Documentation

- [Guides](doc/README.md): from a first app to testing.
- [Widget catalog](doc/widgets/README.md): every widget, with its pictures and
  the Dart that builds it.

## Packages

On pub.dev:

| package | what it is |
|---|---|
| [`twk`](packages/twk/README.md) | the widgets: layout, text, input, scrolling, overlays and themes |
| [`twk_core`](packages/twk_core/README.md) | the rendering core under them, usable alone |
| [`twk_rich`](packages/twk_rich/README.md) | Markdown, syntax highlighting, diffs, JSON trees, QR codes and images |
| [`twk_test`](packages/twk_test/README.md) | tests that run the real app on a terminal in memory |
| [`twk_driver`](packages/twk_driver/README.md) | drives an app as a real process in a pseudo-terminal: real keys, the screen through an emulator, the widget tree through the VM service |
| [`twk_dev`](packages/twk_dev/README.md) | the `twk` command: `create`, `run` with hot reload, `inspect`, `logs`, `doctor` (what the terminal does and whether the project's twk versions agree), `mcp` (an MCP server that lets a coding agent run, see and drive an app) and more |
| [`twk_lints`](packages/twk_lints/README.md) | lints and editor assists for twk apps |
| [`twk_term`](packages/twk_term/README.md) | a terminal in a widget: run a shell or any program in your app |

In this repository:

| package | what it is |
|---|---|
| [`gallery`](packages/gallery/README.md) | every widget on a page of its own, live |
| [`twk_web`](packages/twk_web/README.md) | an app in a web page, on the twk terminal widget |
| [`twk_ssh`](packages/twk_ssh/README.md) | apps served over SSH |
| [`twk_riverpod`](packages/twk_riverpod/README.md) | Riverpod for twk apps |
| [`twk_bloc`](packages/twk_bloc/README.md) | Bloc for twk apps |

## Contributing

[CONTRIBUTING.md](CONTRIBUTING.md) says how the repository is laid out and
what the checks are.

## License

MIT, copyright 2026 Andrii Ivanov: [LICENSE](LICENSE), and the same file
in each package. The third-party material bundled here keeps its own
licence, listed in [NOTICE](NOTICE): the Unicode data of the core's
tables, the CommonMark and GFM spec examples twk_rich's Markdown tests
run, the Nord and Catppuccin palettes of twk's themes, and the parts of
twk_rich's JPEG decoder that follow libjpeg and jpgjs.
