// tool/bench.dart's `dart pub get` in the baseline's worktree.
import 'dart:io';

import 'package:test/test.dart';

import '../../tool/bench.dart';

void main() {
  ProcessResult result(int code, {String out = '', String err = ''}) =>
      ProcessResult(0, code, out, err);

  test('offline resolution that works is the only run', () async {
    final ran = <List<String>>[];
    final said = <String>[];
    final ok = await pubGetBaseline(
      'base',
      run: (argv, dir) async {
        ran.add(argv.sublist(1));
        return result(0);
      },
      say: said.add,
    );
    expect(ok, isTrue);
    expect(ran, [
      ['pub', 'get', '--offline'],
    ]);
    expect(said, isEmpty);
  });

  test(
    'a failed offline resolution is tried online once, and said so',
    () async {
      final ran = <List<String>>[];
      final said = <String>[];
      final ok = await pubGetBaseline(
        'base',
        run: (argv, dir) async {
          ran.add(argv.sublist(1));
          return argv.contains('--offline')
              ? result(1, out: 'out-1', err: 'err-1')
              : result(0);
        },
        say: said.add,
      );
      expect(ok, isTrue);
      expect(ran, [
        ['pub', 'get', '--offline'],
        ['pub', 'get'],
      ]);
      expect(said.single, allOf(contains('online'), contains('err-1')));
    },
  );

  test("a failure online too prints pub's stdout and stderr", () async {
    final said = <String>[];
    final ok = await pubGetBaseline(
      'base',
      run: (argv, dir) async => result(1, out: 'the-out', err: 'the-err'),
      say: said.add,
    );
    expect(ok, isFalse);
    expect(said.last, allOf(contains('the-out'), contains('the-err')));
  });
}
