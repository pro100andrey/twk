// tool/catalog.dart: the widget catalog's front matter, packages, links
// and cards.
import 'dart:io';

import 'package:gallery/testing.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../tool/catalog.dart';

void main() {
  test('front matter: each value a JSON string, nulls left out', () {
    expect(
      frontMatter({'title': 'Rich "text"', 'pages': 3, 'gone': null}),
      '---\ntitle: "Rich \\"text\\""\npages: 3\n---\n',
    );
  });

  test('every group is said something of, and every page has its package', () {
    for (final group in catalog) {
      expect(groupAbout, contains(group.title));
      for (final page in group.pages) {
        expect(
          ['twk', 'twk_rich', 'twk_term'],
          contains(packageOf(group, page)),
        );
      }
    }
  });

  test('the API is linked for a class a published library exports, and '
      "nothing else's", () {
    expect(
      apiLink('twk', 'Button'),
      'https://pub.dev/documentation/twk/latest/twk/Button-class.html',
    );
    expect(apiLink('twk', 'Window title'), isNull);
    expect(apiLink('twk', 'NoSuchWidget'), isNull);
    expect(
      apiLink('twk_rich', 'MarkdownView'),
      'https://pub.dev/documentation/twk_rich/latest/twk_rich/'
      'MarkdownView-class.html',
    );
    expect(apiLink('twk_rich', 'NoSuchWidget'), isNull);
    expect(apiLink('gallery', 'Button'), isNull);
    expect(
      apiLink('twk', 'HookBuilder'),
      'https://pub.dev/documentation/twk/latest/hooks/HookBuilder-class.html',
    );
    expect(
      apiLink('twk', 'Cli'),
      'https://pub.dev/documentation/twk/latest/cli/Cli-class.html',
    );
    expect(
      apiLink('twk_rich', 'Image'),
      'https://pub.dev/documentation/twk_rich/latest/image/Image-class.html',
    );
    expect(
      apiLink('twk', 'Viewport'),
      'https://pub.dev/documentation/twk/latest/twk/Viewport-class.html',
    );
  });

  test('cards, two a row, the last row filled out', () {
    const card = (link: 'a.md', title: 'A', image: 'a.svg', text: 'x | y');
    const shown = r'[![A](a.svg)](a.md)<br>**[A](a.md)**<br>x \| y';
    expect(
      cards([card, card, card]),
      '| | |\n| --- | --- |\n'
      '| $shown | $shown |\n'
      '| $shown |  |\n\n',
    );
  });

  group('syncTree', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('twk_sync'));
    tearDown(() => dir.deleteSync(recursive: true));

    String at(String path) => File(p.join(dir.path, path)).readAsStringSync();

    test('writes what differs, removes what is stale, with its empty '
        'directories, and touches no unchanged file', () {
      File(p.join(dir.path, 'keep.md')).writeAsStringSync('same');
      File(p.join(dir.path, 'edit.md')).writeAsStringSync('old');
      File(p.join(dir.path, 'old', 'deep', 'gone.md'))
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
      final keep = File(p.join(dir.path, 'keep.md'));
      final before = keep.statSync().modified;
      final files = {'keep.md': 'same', 'edit.md': 'new', 'sub/add.md': 'a'};
      expect(
        syncTree(dir, files)..sort(),
        [
          'edit.md',
          p.join('old', 'deep', 'gone.md'),
          p.join('sub', 'add.md'),
        ]..sort(),
      );
      expect(at('edit.md'), 'new');
      expect(at(p.join('sub', 'add.md')), 'a');
      expect(keep.statSync().modified, before);
      expect(Directory(p.join(dir.path, 'old')).existsSync(), isFalse);
      expect(syncTree(dir, files), isEmpty);
    });

    test('a directory that is not there is made', () {
      final out = Directory(p.join(dir.path, 'new'));
      expect(syncTree(out, {'a.md': 'a'}), ['a.md']);
      expect(File(p.join(out.path, 'a.md')).readAsStringSync(), 'a');
    });
  });
}
