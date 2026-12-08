// AllocOptions.parse: the flags of the allocation tool's command line.
import 'package:test/test.dart';
import 'package:twk_alloc/report.dart';

void main() {
  test('--trace-frames is how deep a traced stack is, 5 by default', () {
    expect(AllocOptions.parse(['--trace=_List']).traceFrames, 5);
    final o = AllocOptions.parse(['--trace=_List', '--trace-frames=12']);
    expect(o.traceFrames, 12);
    expect(o.trace, ['_List']);
  });

  test('an unknown flag is refused', () {
    expect(
      () => AllocOptions.parse(['--trace-frame=3']),
      throwsFormatException,
    );
  });
}
