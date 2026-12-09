// The names of the output traces a driver test leaves under
// .dart_tool/twk_test/traces/: told apart across the isolates of a process.
import 'dart:isolate';

import 'package:test/test.dart';
import 'package:twk_test/src/driver.dart' show nextTraceName;

void main() {
  test('trace names differ per run and per isolate of one process', () async {
    final mine = [nextTraceName('x/app.dart'), nextTraceName('x/app.dart')];
    // a fresh isolate counts from 0 again, as a test file's isolate does
    final other = await Isolate.run(() => nextTraceName('x/app.dart'));
    expect({...mine, other}, hasLength(3));
    expect(other, startsWith('app.dart-'));
  });
}
