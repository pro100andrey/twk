import 'dart:io';

import 'package:test/test.dart';
import 'package:twk_term_conformance/src/cli.dart';

void main() {
  group('syncDocument', () {
    late Directory dir;
    late String path;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('twk-cli-');
      path = '${dir.path}/sub/doc.md';
    });
    tearDown(() => dir.deleteSync(recursive: true));

    String? sync(String text, {required bool write}) => syncDocument(
      path,
      text,
      write: write,
      shown: 'doc.md',
      says: 'the checks say',
      command: 'regen',
    );

    test('a missing or different file fails, naming the command', () {
      expect(
        sync('a', write: false),
        'doc.md is not what the checks say: '
        'run regen --write',
      );
      File(path)
        ..createSync(recursive: true)
        ..writeAsStringSync('b');
      expect(sync('a', write: false), isNotNull);
      expect(File(path).readAsStringSync(), 'b');
    });

    test('write makes the directory and the file, and then it matches', () {
      expect(sync('a', write: true), isNull);
      expect(File(path).readAsStringSync(), 'a');
      expect(sync('a', write: false), isNull);
    });
  });
}
