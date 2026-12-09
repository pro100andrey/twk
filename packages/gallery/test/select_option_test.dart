// The drop-down option (SelectOption) on the CodeView page: it steps with
// the keys of a choice, opens its list in the app's Overlay, and offers
// every language twk_rich registers, each drawn highlighted and found by
// its query.
import 'package:gallery/gallery.dart';
import 'package:test/test.dart';
import 'package:twk/twk.dart' show MouseKind;
import 'package:twk_rich/twk_rich.dart' show languages;
import 'package:twk_test/twk_test.dart';

import 'support/gallery.dart';

/// The names of the languages in the CodeView page's drop-down.
final List<String> names =
    (galleryPages.firstWhere((p) => p.title == 'CodeView').options.first
            as SelectOption<String>)
        .names;

/// The foregrounds and the backgrounds of the cells with a character in
/// the code of the CodeView page at 120x36, its stage's columns and rows.
({Set<int> fg, Set<int> bg}) codeColours(TwkTester t) {
  final fg = <int>{};
  final bg = <int>{};
  for (var y = 11; y < 32; y++) {
    for (var x = 31; x < 88; x++) {
      final c = t.cell(x, y);
      if (c.text != ' ') {
        fg.add(c.fg);
      }
      bg.add(c.bg);
    }
  }
  return (fg: fg, bg: bg);
}

void main() {
  test('the values are the languages of the registry and plain, by name', () {
    expect(names.toSet(), {for (final l in languages) l.name, 'plain'});
    expect(names, hasLength(languages.length + 1));
    expect(names.last, 'plain');
    expect(
      names.sublist(0, names.length - 1),
      [
        ...names.sublist(0, names.length - 1),
      ]..sort(),
    );
  });

  test('left, right, home and end step round; enter and space open', () {
    const o = SelectOption('k', 'k', values: ['a', 'b', 'c']);
    expect(o.rowsIn(40), 2);
    expect(o.stepped(0, 'left'), 2);
    expect(o.stepped(2, 'right'), 0);
    expect(o.stepped(1, 'home'), 0);
    expect(o.stepped(1, 'end'), 2);
    expect(o.stepped(1, 'space'), isNull);
    expect(o.stepped(1, 'enter'), isNull);
    expect(o.stepped(1, 'up'), isNull);
    expect(o.rawNamed('c'), 2);
    expect(o.nameOf(1), 'b');
    expect(o.hints, contains(('enter', 'open')));
  });

  for (final size in const [(120, 36), (80, 24)]) {
    group('at ${size.$1}x${size.$2}', () {
      Future<void> focused(TwkTester t) =>
          open(t, '#/rich/codeview?t=2000&focus=o:lang', size: size);

      testTwk('the arrows step the language, home and end go to the ends, '
          'the hints say so', (t) async {
        await focused(t);
        expect(screen(t), matches(RegExp(r'▎\s*language')));
        expect(screen(t), contains('dart'));
        expect(t.lines.last, contains('→ next'));
        expect(t.lines.last, contains('enter open'));
        await keys(t, 'right');
        expect(screen(t), contains('diff'));
        expect(screen(t), contains('diff --git'));
        await keys(t, 'end');
        expect(screen(t), contains('plain'));
        await keys(t, 'right');
        expect(screen(t), contains('assembly'));
        await keys(t, 'left');
        expect(screen(t), contains('plain'));
        expect(problems(t), isEmpty);
      });

      testTwk('enter opens the list over the page, typing filters it, '
          'enter chooses; the arrows leave the value while it is open', (
        t,
      ) async {
        await focused(t);
        await keys(t, 'enter');
        // the list opens on the language it has, the rows before it above
        expect(screen(t), contains('csharp'));
        expect(screen(t), contains('cmake'));
        expect(t.lines.last, contains('enter choose'));
        expect(t.lines.last, contains('esc close'));
        await keys(t, 'right,end,home');
        expect(screen(t), contains('csharp'));
        expect(screen(t), contains('Counter'), reason: 'dart still');
        await type(t, 'rust');
        expect(screen(t), contains('rust'));
        await keys(t, 'enter');
        expect(screen(t), isNot(contains('csharp')));
        expect(screen(t), contains('word_counts'));
        expect(screen(t), matches(RegExp(r'▎\s*language')));
        expect(t.lines.last, contains('enter open'));
        await keys(t, 'enter,escape');
        expect(screen(t), isNot(contains('csharp')));
        expect(screen(t), contains('word_counts'));
        expect(problems(t), isEmpty);
      });

      testTwk('the list ends above the hint bar and the mouse chooses', (
        t,
      ) async {
        await focused(t);
        await keys(t, 'space');
        expect(t.lines.last, contains('enter choose'));
        expect(t.lines.last, isNot(contains('dart')));
        final y = rowOf(t, 'cmake');
        final x = t.lines[y].indexOf('cmake');
        await mouse(t, MouseKind.down, x, y);
        await mouse(t, MouseKind.up, x, y);
        await t.pump(const Duration(milliseconds: 500));
        expect(screen(t), contains('project(greeter'));
      });
    });
  }

  testTwk('every language is drawn highlighted, its query finds '
      'something', (t) async {
    for (final name in names) {
      final route = '#/rich/codeview?t=2000&o=lang:$name;numbers:off';
      await open(t, route);
      final plain = codeColours(t);
      await open(t, '$route;find:on');
      final found = codeColours(t);
      if (name != 'plain') {
        expect(
          plain.fg.length,
          greaterThan(1),
          reason: '$name is drawn in one colour: not highlighted',
        );
      }
      expect(
        found.bg.difference(plain.bg),
        isNotEmpty,
        reason: '$name: its query finds nothing',
      );
    }
  });
}
