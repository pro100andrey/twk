// The CodeView page.
part of 'rich.dart';

// ------------------------------------------------------------ CodeView

const Map<String, String> _sources = {
  'dart': _dartSource,
  'python': _pythonSource,
  'rust': _rustSource,
  'go': _goSource,
  'javascript': _javascriptSource,
  'typescript': _typescriptSource,
  'json': _jsonSource,
  'yaml': _yamlSource,
  'bash': _bashSource,
  'c': _cSource,
  'java': _javaSource,
  'ruby': _rubySource,
  'php': _phpSource,
  'sql': _sqlSource,
  'diff': _diffSource,
  'plain': _plainSource,
  'assembly': _assemblySource,
  'cpp': _cppSource,
  'csharp': _csharpSource,
  'groovy': _groovySource,
  'kotlin': _kotlinSource,
  'lua': _luaSource,
  'swift': _swiftSource,
  'cmake': _cmakeSource,
  'css': _cssSource,
  'dockerfile': _dockerfileSource,
  'gomod': _gomodSource,
  'html': _htmlSource,
  'ini': _iniSource,
  'dotenv': _dotenvSource,
  'ld': _ldSource,
  'makefile': _makefileSource,
  'markdown': _markdownSource,
  'toml': _tomlSource,
};

/// Each language twk_rich registers by its name, and plain text, which it
/// does not highlight: a language added to its registry is here.
final Map<String, Language> _languages = {
  for (final l in languages) l.name: l,
  'plain': Language.plain,
};

/// The names of the languages in order: the registry's, sorted, and plain
/// last.
final List<String> _languageNames = [
  for (final n in (_languages.keys.toList()..sort()))
    if (n != 'plain') n,
  'plain',
];

/// What `<name>Language` is called in twk_rich where it is not that.
const _languageIdentifiers = {'ld': 'linkerScript'};

// The lines changed since the last commit, as an editor marks them in its
// gutter: a CodeSign by line number, + added and ~ changed; the number of
// the line in the source, from 1.
const _changed = {
  'dart': {14: '~', 18: '+'},
  'python': {8: '~', 13: '+', 14: '+'},
  'rust': {10: '~'},
  'go': {13: '~', 14: '~'},
  'javascript': {13: '~', 16: '+'},
  'typescript': {14: '~', 22: '+'},
  'json': {3: '~', 17: '+', 18: '+'},
  'yaml': {14: '+', 21: '~'},
  'bash': {6: '~', 18: '+', 19: '+'},
  'c': {10: '~', 22: '+'},
  'java': {9: '~', 25: '+'},
  'ruby': {16: '~', 21: '+'},
  'php': {18: '~', 24: '+'},
  'sql': {13: '~', 22: '+'},
  'diff': {9: '~'},
  'plain': {7: '~', 16: '+'},
  'assembly': {9: '~', 15: '+'},
  'cpp': {9: '~', 18: '+'},
  'csharp': {14: '~', 16: '+'},
  'groovy': {10: '~', 18: '+'},
  'kotlin': {10: '~', 17: '+'},
  'lua': {10: '~', 19: '+'},
  'swift': {13: '~', 19: '+'},
  'cmake': {8: '~', 16: '+'},
  'css': {7: '~', 20: '+'},
  'dockerfile': {5: '~', 13: '+'},
  'gomod': {3: '~', 7: '+'},
  'html': {5: '~', 15: '+'},
  'ini': {4: '~', 15: '+'},
  'dotenv': {3: '~', 12: '+'},
  'ld': {6: '~', 19: '+'},
  'makefile': {11: '~', 20: '+'},
  'markdown': {7: '~', 18: '+'},
  'toml': {7: '~', 17: '+'},
};

/// The CodeView page's first line number less 1: what the gutter's
/// numbers are past the source's own.
int _past(Options o) => o(_codeViewFirst) - 1;

/// The rows CodeView takes of the source of [o] in a Scrollbar [w] wide:
/// each line broken as twk's Text breaks it in what the gutter leaves.
int _codeRowsIn(Options o, int w) {
  final lines = _sources[o(_codeViewLang)]!.split('\n');
  final digits = '${_past(o) + lines.length}'.length;
  final gutter =
      (o(_codeViewSigns) ? 2 : 0) + (o(_codeViewNumbers) ? digits + 1 : 0);
  final width = math.max(1, w - 1 - gutter);
  final wrap = TextWrap.values.byName(o(_codeViewWrap));
  var rows = 0;
  for (final line in lines) {
    // tabs to the next multiple of 4, as CodeView expands them
    final text = StringBuffer();
    for (final c in line.split('')) {
      text.write(c == '\t' ? ' ' * (4 - text.length % 4) : c);
    }
    rows += RenderParagraph([
      ('$text', const Pen()),
    ], wrap: wrap).getMaxIntrinsicHeight(width);
  }
  return rows;
}

/// The CodeView page's `lang` option: a drop-down of every language.
final _codeViewLang = SelectOption<String>(
  'lang',
  'language',
  values: _languageNames,
  initial: 'dart',
);

/// The CodeView page's `numbers` option.
const _codeViewNumbers = SwitchOption(
  'numbers',
  'line numbers',
  initial: true,
);

/// The CodeView page's `signs` option.
const _codeViewSigns = SwitchOption('signs', 'changes');

/// The CodeView page's `wrap` option.
const _codeViewWrap = ChoiceOption<String>(
  'wrap',
  'wrap',
  values: ['none', 'word', 'grapheme'],
  initial: 'word',
);

/// The CodeView page's `width` option.
final _codeViewWidth = SliderOption(
  'width',
  'width',
  min: 24,
  max: 80,
  initial: 56,
  format: (v) => '$v cells',
);

/// The CodeView page's `rows` option.
const _codeViewRows = ChoiceOption<int?>(
  'rows',
  'rows',
  values: [null, 10],
  labels: ['all', '10'],
);

/// The CodeView page's `first` option.
const _codeViewFirst = ChoiceOption<int>(
  'first',
  'first line',
  values: [1, 120],
);

/// The CodeView page's `goto` option.
const _codeViewGoto = ChoiceOption<String>(
  'goto',
  'to line $_goto',
  values: ['none', 'least', 'middle'],
  labels: ['none', 'least', '½'],
);

/// The CodeView page's `lit` option.
const _codeViewLit = ChoiceOption<String>(
  'lit',
  'highlight',
  values: ['none', '14', '13–16'],
);

/// The CodeView page's `find` option.
const _codeViewFind = SwitchOption('find', 'find');

final _codeView = GalleryPage(
  group: _group,
  title: 'CodeView',
  options: [
    _codeViewLang,
    _codeViewNumbers,
    _codeViewSigns,
    _codeViewWrap,
    _codeViewWidth,
    _codeViewRows,
    // an excerpt of a file: its lines numbered from where it starts, the
    // signs and the controller's lines by those numbers
    _codeViewFirst,
    // the controller's: scrollToLine, highlightLines, searchQuery
    _codeViewGoto,
    _codeViewLit,
    _codeViewFind,
  ],
  build: (context, o) => inRoom((rw, rh) {
    final theme = Theme.of(context);
    final w = math.min(o(_codeViewWidth).toInt(), rw);
    final lang = o(_codeViewLang);
    final view = _controlled(o)
        // a new State, and with it a controller asked anew, for each set
        // of options
        ? _CodeWithController(o, key: ValueKey(_codeKey(o)))
        : _codeViewOf(theme, o, lang, null);
    return SizedBox(
      width: w,
      height: _codeHeight(o, w, rh),
      child: Scrollbar(style: theme.border, child: view),
    );
  }),
  heightIn: (o, room) => _codeHeight(
    o,
    math.min(o(_codeViewWidth).toInt(), room.width),
    room.height,
  ),
  codeIn: (o, room) {
    final (rw, rh) = codeRoomOf(room);
    final w = math.min(o(_codeViewWidth).toInt(), rw);
    final lang = o(_codeViewLang);
    final source = _sources[lang]!.split('\n');
    final h = _codeHeight(o, w, rh);
    final ctl = _controlled(o);
    // Go is indented with tabs: a string with \t in it, which CodeView
    // expands to the next multiple of tabWidth (4)
    final tabs = source.any((l) => l.contains('\t'));
    final src = tabs
        ? [
            "const _source = '''",
            for (final l in source)
              l
                  .replaceAll(r'\', r'\\')
                  .replaceAll(r'$', r'\$')
                  .replaceAll('\t', r'\t'),
            "''';",
          ]
        : ["const _source = r'''", ...source, "''';"];
    final past = _past(o);
    final args = [
      if (ctl) 'controller: _code',
      // plain text, the default: no language
      if (lang != 'plain')
        'language: ${_languageIdentifiers[lang] ?? lang}Language',
      if (o(_codeViewNumbers)) 'lineNumbers: true',
      if (past > 0) 'firstLineNumber: ${past + 1}',
      if (o(_codeViewSigns)) 'signs: changes',
      if (o.nameOf(_codeViewWrap) != 'none')
        'wrap: .${o.nameOf(_codeViewWrap)}',
    ];
    // the controller, asked before the view is laid out: what it asks is
    // made as the view is first laid out
    final asks = [
      if (o(_codeViewFind))
        "  ..searchQuery = const DocSearchQuery('${_queries[lang]}')",
      if (o(_codeViewGoto) == 'least') '  ..scrollToLine(${past + _goto})',
      if (o(_codeViewGoto) == 'middle')
        '  ..scrollToLine(${past + _goto}, alignment: 0.5)',
      if (o(_codeViewLit) == '14') '  ..highlightLines([${past + 14}])',
      if (o(_codeViewLit) == '13–16')
        '  ..highlightRange(${past + 13}, ${past + 16})',
    ];
    final view = [
      '        child: CodeView(',
      '          _source,',
      for (final a in args) '          $a,',
      '        ),',
    ];
    return [
      ...src,
      '',
      if (ctl) ...[
        if (o(_codeViewFind))
          '// n and N go round what it finds while the view has the focus',
        if (asks.isEmpty)
          'final _code = CodeController();'
        else ...[
          'final _code = CodeController()',
          ...asks.sublist(0, asks.length - 1),
          '${asks.last};',
        ],
        '',
        '@override',
        'void dispose() {',
        '  _code.dispose();',
        '  super.dispose();',
        '}',
        '',
      ],
      '@override',
      'Widget build(BuildContext context) {',
      '  final theme = Theme.of(context);',
      if (o(_codeViewSigns)) ...[
        '  // the lines changed since the last commit, by their numbers',
        '  final changes = {',
        for (final MapEntry(:key, :value) in _changed[lang]!.entries)
          codeLine([
            "    ${past + key}: CodeSign('$value', style: ",
            "${value == '+' ? 'theme.success' : 'theme.warning'}),",
          ]),
        '  };',
      ],
      '  return SizedBox(',
      '    width: $w,',
      '    height: $h,',
      '    child: Scrollbar(',
      '      style: theme.border,',
      ...[for (final l in view) l.substring(2)],
      '    ),',
      '  );',
      '}',
    ].join('\n');
  },
);

/// The line the CodeView page's controller scrolls to.
const _goto = 18;

/// What the CodeView page's controller finds in each language, in lower
/// case: smartcase ignores the case.
const _queries = {
  'dart': 'count',
  'python': 'task',
  'rust': 'word',
  'go': 'greet',
  'javascript': 'repos',
  'typescript': 'shape',
  'json': 'commits',
  'yaml': 'sdk',
  'bash': 'target',
  'c': 'greet',
  'java': 'greet',
  'ruby': 'greet',
  'php': 'greet',
  'sql': 'greetings',
  'diff': 'greet',
  'plain': 'release',
  'assembly': 'msg',
  'cpp': 'counts',
  'csharp': 'waiting',
  'groovy': 'owner',
  'kotlin': 'summarize',
  'lua': 'stack',
  'swift': 'tasks',
  'cmake': 'greeter',
  'css': 'accent',
  'dockerfile': 'server',
  'gomod': 'cobra',
  'html': 'greet',
  'ini': 'greeter',
  'dotenv': 'greeter',
  'ld': 'flash',
  'makefile': 'build',
  'markdown': 'greet',
  'toml': 'greeting',
};

/// Whether the CodeView page's options give the view a controller.
bool _controlled(Options o) =>
    o(_codeViewGoto) != 'none' || o(_codeViewLit) != 'none' || o(_codeViewFind);

/// The options that make the CodeView page's controller, as a key.
String _codeKey(Options o) => [
  for (final k in <PageOption<Object?>>[
    _codeViewLang,
    _codeViewNumbers,
    _codeViewFirst,
    _codeViewSigns,
    _codeViewWrap,
    _codeViewWidth,
    _codeViewRows,
    _codeViewGoto,
    _codeViewLit,
    _codeViewFind,
  ])
    o.nameOf(k),
].join('/');

/// The CodeView page's height: its rows, as far as the room and the rows
/// option let it be.
int _codeHeight(Options o, int w, int rh) {
  final rows = o(_codeViewRows);
  final h = math.min(_codeRowsIn(o, w), rh);
  return rows == null ? h : math.min(h, rows);
}

/// The CodeView page's view of [lang], given [controller].
CodeView _codeViewOf(
  ThemeData theme,
  Options o,
  String lang,
  CodeController? controller,
) => CodeView(
  _sources[lang]!,
  controller: controller,
  language: _languages[lang]!,
  lineNumbers: o(_codeViewNumbers),
  firstLineNumber: _past(o) + 1,
  signs: o(_codeViewSigns)
      ? {
          for (final MapEntry(:key, :value) in _changed[lang]!.entries)
            _past(o) + key: CodeSign(
              value,
              style: value == '+' ? theme.success : theme.warning,
            ),
        }
      : null,
  wrap: TextWrap.values.byName(o(_codeViewWrap)),
);

/// The CodeView page's view with a controller, made and asked as the
/// options say.
final class _CodeWithController extends StatefulWidget {
  const _CodeWithController(this.o, {super.key});

  final Options o;

  @override
  State<_CodeWithController> createState() => _CodeWithControllerState();
}

final class _CodeWithControllerState extends State<_CodeWithController> {
  late final CodeController _code = () {
    final o = widget.o;
    final past = _past(o);
    final code = CodeController();
    if (o(_codeViewFind)) {
      code.searchQuery = DocSearchQuery(_queries[o(_codeViewLang)]!);
    }
    switch (o(_codeViewGoto)) {
      case 'least':
        code.scrollToLine(past + _goto);
      case 'middle':
        code.scrollToLine(past + _goto, alignment: 0.5);
    }
    switch (o(_codeViewLit)) {
      case '14':
        code.highlightLines([past + 14]);
      case '13–16':
        code.highlightRange(past + 13, past + 16);
    }
    return code;
  }();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _codeViewOf(
    Theme.of(context),
    widget.o,
    widget.o(_codeViewLang),
    _code,
  );
}

const _dartSource = r'''
import 'package:twk/twk.dart';

/// Counts the presses of the space bar.
final class Counter extends StatefulWidget {
  const Counter({super.key, this.start = 0});

  final int start;

  @override
  State<Counter> createState() => _CounterState();
}

final class _CounterState extends State<Counter> {
  late var _count = widget.start;

  @override
  Widget build(BuildContext context) => KeyBindings(
    {'space': () => setState(() => _count++)},
    child: Text('Pressed $_count times, ${_count.isEven ? 'even' : 'odd'}'),
  );
}''';

const _pythonSource = '''
from dataclasses import dataclass, field


@dataclass(frozen=True)
class Task:
    """A task on the board, and who it waits on."""
    title: str
    done: bool = False
    owners: list[str] = field(default_factory=list)


def summary(tasks: list[Task]) -> str:
    waiting = [t for t in tasks if not t.done]
    names = sorted({o for t in waiting for o in t.owners})
    return f"{len(waiting)} open of {len(tasks)}, waiting on {', '.join(names) or 'nobody'}"


if __name__ == "__main__":
    print(summary([Task("Ship it", owners=["user"]), Task("Docs", True)]))''';

const _rustSource = '''
use std::collections::HashMap;

/// The words of a text by how often they come, the most first.
fn word_counts(text: &str) -> Vec<(&str, usize)> {
    let mut counts: HashMap<&str, usize> = HashMap::new();
    for word in text.split_whitespace() {
        *counts.entry(word).or_insert(0) += 1;
    }
    let mut pairs: Vec<_> = counts.into_iter().collect();
    pairs.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(b.0)));
    pairs
}

fn main() {
    let text = "the cat and the hat and the bat";
    for (word, n) in word_counts(text).iter().take(3) {
        println!("{word:>5} {n}");
    }
}''';

const _goSource = '''
package main

import (
\t"fmt"
\t"strings"
)

// Greeter greets places by name, in a language of its own.
type Greeter struct {
\tHello string
}

func (g Greeter) Greet(names ...string) string {
\treturn fmt.Sprintf("%s, %s!", g.Hello, strings.Join(names, " and "))
}

func main() {
\tg := Greeter{Hello: "Привіт"}
\tfmt.Println(g.Greet("Kyiv", "Lviv"))
}''';

const _javascriptSource = r'''
// The most starred repositories of a user, the forks left out.
const API = "https://api.github.com";

async function topRepos(user, count = 3) {
  const res = await fetch(`${API}/users/${user}/repos`);
  if (!res.ok) {
    throw new Error(`GitHub said ${res.status}`);
  }
  const repos = await res.json();
  return repos
    .filter((r) => !r.fork)
    .sort((a, b) => b.stargazers_count - a.stargazers_count)
    .slice(0, count)
    .map(({ name, stargazers_count: stars }) => ({ name, stars }));
}

const user = process.argv[2] ?? "dart-lang";
for (const { name, stars } of await topRepos(user)) {
  console.log(`${name.padEnd(24)} ★ ${stars}`);
}''';

const _typescriptSource = r'''
/** A shape, by its kind. */
type Shape =
  | { kind: "circle"; radius: number }
  | { kind: "rect"; width: number; height: number };

interface Labeled<T> {
  readonly label: string;
  value: T;
}

function area(shape: Shape): number {
  switch (shape.kind) {
    case "circle":
      return Math.PI * shape.radius ** 2;
    case "rect":
      return shape.width * shape.height;
  }
}

const shapes: Labeled<Shape>[] = [
  { label: "plate", value: { kind: "circle", radius: 12 } },
  { label: "door", value: { kind: "rect", width: 90, height: 200 } },
];
export const areas = shapes.map(({ label, value }) => `${label}: ${area(value).toFixed(1)}`);''';

const _jsonSource = '''
{
  "name": "twk-gallery",
  "version": "0.4.0",
  "private": true,
  "description": "Every widget of twk, live, with the Dart that builds it",
  "keywords": ["terminal", "tui", "dart"],
  "scripts": {
    "start": "dart run bin/gallery.dart",
    "test": "dart test",
    "golden": "TWK_UPDATE_GOLDENS=1 dart test test/goldens_test.dart"
  },
  "engines": { "dart": ">=3.10.0" },
  "contributors": [
    { "name": "user", "email": "user@example.com", "commits": 1412 },
    { "name": "bot", "email": null, "commits": 87 }
  ],
  "ratio": 0.9425,
  "stable": false,
  "pages": 141
}''';

const _yamlSource = r'''
# The checks, as CI runs them on each push.
name: ci
on:
  push:
    branches: [main]
  pull_request:

jobs:
  test:
    runs-on: ${{ matrix.os }}
    strategy:
      matrix:
        os: [ubuntu-latest, macos-latest, windows-latest]
        sdk: [stable, beta]
    steps:
      - uses: actions/checkout@v4
      - uses: dart-lang/setup-dart@v1
        with:
          sdk: ${{ matrix.sdk }}
      - run: dart pub get
      - run: dart analyze --fatal-infos
      - name: Tests
        run: dart test --reporter expanded
        timeout-minutes: 15
        continue-on-error: false''';

const _bashSource = r'''
#!/usr/bin/env bash
# Builds the gallery for each platform, and says how big each came out.
set -euo pipefail

readonly out="${OUT_DIR:-build}"
targets=(linux-x64 linux-arm64 macos-arm64)

mkdir -p "$out"
for target in "${targets[@]}"; do
  echo "building for $target…"
  if ! dart compile exe bin/gallery.dart \
      --target-os "${target%%-*}" -o "$out/gallery-$target"; then
    echo "failed: $target" >&2
    exit 1
  fi
done

# the sizes, the largest first
du -h "$out"/gallery-* | sort -rh | while read -r size file; do
  printf '%-28s %s\n' "$(basename "$file")" "$size"
done
echo "done in ${SECONDS}s"''';

const _cSource = r'''
/* Greets each name given, in the language asked for. */
#include <stdio.h>
#include <string.h>

#define MAX_NAME 64

typedef struct {
  const char *code;
  const char *hello;
} Greeting;

static const Greeting greetings[] = {
  {"en", "Hello"},
  {"uk", "Привіт"},
  {"ja", "こんにちは"},
};

static const char *hello_in(const char *code) {
  for (size_t i = 0; i < sizeof greetings / sizeof *greetings; i++) {
    if (strcmp(greetings[i].code, code) == 0) {
      return greetings[i].hello;
    }
  }
  return "Hello";
}

int main(int argc, char **argv) {
  const char *code = argc > 1 ? argv[1] : "en";
  char name[MAX_NAME];
  while (scanf("%63s", name) == 1) {
    printf("%s, %s!\n", hello_in(code), name);
  }
  return 0;
}''';

const _javaSource = '''
package dev.twk.greet;

import java.util.List;
import java.util.Map;
import java.util.stream.Collectors;

/** Greets people by name, in a language of their own. */
public final class Greeter {
  private static final Map<String, String> HELLO =
      Map.of("en", "Hello", "uk", "Привіт", "ja", "こんにちは");

  private final String language;

  public Greeter(String language) {
    this.language = language;
  }

  public String greet(String name) {
    var hello = HELLO.getOrDefault(language, "Hello");
    return hello + ", " + name + "!";
  }

  public List<String> greetAll(List<String> names) {
    return names.stream()
        .map(this::greet)
        .collect(Collectors.toList());
  }

  public static void main(String[] args) {
    var greeter = new Greeter(args.length > 0 ? args[0] : "en");
    greeter.greetAll(List.of("Ada", "Linus")).forEach(System.out::println);
  }
}''';

const _rubySource = '''
# frozen_string_literal: true

# Greets people by name, in a language of their own.
module Greet
  HELLO = {
    en: 'Hello',
    uk: 'Привіт',
    ja: 'こんにちは'
  }.freeze

  class Greeter
    attr_reader :language

    def initialize(language = :en)
      @language = language
    end

    def greet(name)
      hello = HELLO.fetch(language, 'Hello')
      "#{hello}, #{name}!"
    end

    def greet_all(*names)
      names.map { |name| greet(name) }
    end
  end
end

puts Greet::Greeter.new(:uk).greet_all('Ada', 'Linus')''';

const _phpSource = r'''
<?php
declare(strict_types=1);

namespace Twk\Greet;

const HELLO = [
    'en' => 'Hello',
    'uk' => 'Привіт',
    'ja' => 'こんにちは',
];

final class Greeter
{
    public function __construct(private string $language = 'en')
    {
    }

    public function greet(string $name): string
    {
        $hello = HELLO[$this->language] ?? 'Hello';
        return "$hello, {$name}!";
    }

    /** @return string[] */
    public function greetAll(string ...$names): array
    {
        return array_map(fn (string $n) => $this->greet($n), $names);
    }
}

echo implode("\n", (new Greeter('uk'))->greetAll('Ada', 'Linus'));''';

const _sqlSource = '''
-- The people greeted most, with the language each is greeted in.
CREATE TABLE greetings (
  id        INTEGER PRIMARY KEY,
  person    TEXT NOT NULL,
  language  TEXT NOT NULL DEFAULT 'en',
  greeted   TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);

INSERT INTO greetings (person, language)
VALUES ('Ada', 'en'), ('Linus', 'uk'), ('Ada', 'ja');

CREATE INDEX greetings_person ON greetings (person);

SELECT person,
       COUNT(*) AS times,
       MAX(greeted) AS last_greeted
  FROM greetings
 WHERE language IN ('en', 'uk')
 GROUP BY person
HAVING COUNT(*) > 1
 ORDER BY times DESC, person
 LIMIT 10;

UPDATE greetings
   SET language = 'uk'
 WHERE person = 'Linus';''';

const _diffSource = r'''
diff --git a/bin/greet.dart b/bin/greet.dart
index 3b18e51..a9c0d2f 100644
--- a/bin/greet.dart
+++ b/bin/greet.dart
@@ -3,4 +3,5 @@ import 'dart:io';
 /// Greets [name] on the terminal.
-String greet(String name) {
-  return 'Hello, ' + name + '!';
+String greet(String name, {String language = 'en'}) {
+  final hello = {'en': 'Hello', 'uk': 'Привіт'}[language];
+  return '$hello, $name!';
 }
@@ -17,7 +18,8 @@ List<String> readNames(String path) {
 void main(List<String> args) {
   final names = readNames(args.first);
+  final language = args.length > 1 ? args[1] : 'en';
   for (final name in names) {
-    print(greet(name));
+    print(greet(name, language: language));
   }
   print('Greeted ${names.length} names.');
 }''';

const _plainSource = '''
Release checklist

Before the tag
  1. Every package's tests pass on stable and beta.
  2. The goldens match: no file under test/goldens changed.
  3. The benchmark is no slower than the last release's.
  4. CHANGELOG.md says what changed, in the words a user reads.

The tag
  Bump the version in each pubspec.yaml, the same in all of them,
  commit "Release 0.4.0", and tag it v0.4.0.

After it
  - Publish the packages in order: twk_core first, then twk, then
    the rest, each after the one it depends on.
  - Announce it where the users are.
  - Open the milestone of the next one.

Owners: the release is cut by whoever merged last; nobody waits on
anybody else to start it.''';
