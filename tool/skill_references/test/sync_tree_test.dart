import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:twk_skill_references/sync_tree.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('twk_sync'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('writes what differs, removes what is stale, with its empty '
      'directories, and touches no unchanged file', () {
    final keep = File(p.join(dir.path, 'keep.md'))..writeAsStringSync('same');
    File(p.join(dir.path, 'edit.md')).writeAsStringSync('old');
    File(p.join(dir.path, 'old', 'deep', 'gone.md'))
      ..createSync(recursive: true)
      ..writeAsStringSync('x');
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
    expect(File(p.join(dir.path, 'edit.md')).readAsStringSync(), 'new');
    expect(File(p.join(dir.path, 'sub', 'add.md')).readAsStringSync(), 'a');
    expect(keep.statSync().modified, before);
    expect(Directory(p.join(dir.path, 'old')).existsSync(), isFalse);
    expect(syncTree(dir, files), isEmpty);
  });

  test('a directory that is not there is made', () {
    final out = Directory(p.join(dir.path, 'new'));
    expect(syncTree(out, {'a.md': 'a'}), ['a.md']);
    expect(File(p.join(out.path, 'a.md')).readAsStringSync(), 'a');
  });
}
