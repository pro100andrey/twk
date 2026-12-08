// AllocOptions.parse: the flags of the allocation tool's command line.
import 'package:test/test.dart';
import 'package:twk_alloc/profiler.dart';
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

  test('--peak and --toggle are counts, off by default', () {
    final off = AllocOptions.parse([]);
    expect(off.peak, 0);
    expect(off.toggle, 0);
    final on = AllocOptions.parse(['--peak=5', '--toggle=300']);
    expect(on.peak, 5);
    expect(on.toggle, 300);
    expect(() => AllocOptions.parse(['--peak=x']), throwsFormatException);
  });

  test('--probe is a count and --linear a switch, off by default', () {
    final off = AllocOptions.parse([]);
    expect(off.probe, 0);
    expect(off.linear, isFalse);
    final on = AllocOptions.parse(['--probe=120', '--linear']);
    expect(on.probe, 120);
    expect(on.linear, isTrue);
    expect(() => AllocOptions.parse(['--probe=x']), throwsFormatException);
  });

  test('median is the middle of the sorted values, the upper of two', () {
    expect(median([5, 1, 9]), 5);
    expect(median([4, 1, 3, 2]), 3);
    expect(() => median([]), throwsArgumentError);
  });

  test('PeakSample growth is the peak over the base, null without an RSS', () {
    final p = PeakSample(
      heapUsedBase: 10,
      heapCapacityBase: 20,
      heapUsedPeak: 35,
      heapCapacityPeak: 50,
      collections: 1,
      rssBase: null,
      rssPeak: null,
    );
    expect(p.heapUsedGrowth, 25);
    expect(p.heapCapacityGrowth, 30);
    expect(p.rssGrowth, isNull);
  });
}
