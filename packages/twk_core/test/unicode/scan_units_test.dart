// scanSingle and scanUnits are scan's fast paths and, in the legacy mode,
// its whole scan, over code units instead of a String: where they answer,
// the answer is scan's, for every BMP code unit followed by every kind of
// follower, surrogates, marks and joiners among them, and for random text.
import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';

String _show(ClusterScan s) =>
    '${s.end} ${s.first} ${s.length} ${s.width} ${s.uncertain} ${s.firstGcb} '
    '${s.joinsNext}';

void _dirty(ClusterScan s) => s
  ..end = -7
  ..first = -7
  ..length = -7
  ..width = -7
  ..uncertain = true
  ..firstGcb = -7
  ..joinsNext = true;

void _agree(TextSegmenter seg, String text) {
  final u = Uint16List.fromList(text.codeUnits);
  final want = ClusterScan();
  seg.scan(text, 0, want);
  final got = ClusterScan();
  final ok = seg.scanUnits(u, 0, u.length, got);
  if (seg.mode == TextMode.legacy) {
    expect(ok, isTrue, reason: 'legacy: always');
  }
  if (ok) {
    expect(_show(got), _show(want), reason: text.codeUnits.join(','));
  }
}

void main() {
  const followers = <int>[
    -1, // nothing
    0x41, 0x7F, 0xA0, 0xAD, 0x300, 0x301, 0x200D, 0x200B, 0x20E3, 0x903,
    0xFE0F, 0x1100, 0x4E2D, 0x3042, 0x2764, 0xD83D, 0xDE00, 0xDC00, 0xD800,
  ];

  for (final mode in TextMode.values) {
    for (final ambiguous in [1, 2]) {
      test(
        'every BMP code unit and a follower, as scan ($mode, $ambiguous)',
        () {
          final seg = TextSegmenter(mode: mode, ambiguousWidth: ambiguous);
          for (var c = 0; c <= 0xFFFF; c++) {
            for (final f in followers) {
              _agree(seg, String.fromCharCodes([c, if (f >= 0) f]));
            }
          }
        },
      );

      test('astral code points, joins and pieces of one, as scan ($mode, '
          '$ambiguous)', () {
        final seg = TextSegmenter(mode: mode, ambiguousWidth: ambiguous);
        const texts = [
          '\u{1F600}',
          '\u{1F600}a',
          '\u{1F1E6}\u{1F1E7}',
          '\u{1F468}‍\u{1F469}‍\u{1F467}',
          'é̂',
          '\u{1D7D8}́',
          '\u{E0100}',
          'a\u{E0100}',
          '­́',
          '­a',
          '\r\n',
          '\ń',
          '\uD83D',
          '\uDE00',
          '\uD83Da',
          '中️',
          '❤️‍\u{1F525}',
        ];
        for (final t in texts) {
          _agree(seg, t);
        }
      });

      test(
        'random text and every start of it, as scan ($mode, $ambiguous)',
        () {
          final seg = TextSegmenter(mode: mode, ambiguousWidth: ambiguous);
          final rnd = Random(7);
          const pool = <int>[
            0x41,
            0x20,
            0xE9,
            0x301,
            0x200D,
            0xFE0F,
            0x4E2D,
            0x1F600,
            0x1F1E6,
            0x1F468,
            0x2764,
            0x903,
            0x1100,
            0x11A8,
            0xAD,
            0x0A,
            0x0D,
            0x7F,
            0x1D7D8,
            0xE0100,
            0xD800,
            0xDC00,
          ];
          for (var round = 0; round < 3000; round++) {
            final n = 1 + rnd.nextInt(8);
            final s = String.fromCharCodes([
              for (var i = 0; i < n; i++) pool[rnd.nextInt(pool.length)],
            ]);
            final u = Uint16List.fromList(s.codeUnits);
            // a window of a longer list: only [start, end) counts
            final wide = Uint16List(u.length + 6)
              ..fillRange(0, u.length + 6, 0x301)
              ..setRange(3, 3 + u.length, u);
            for (var i = 0; i < s.length; i++) {
              final want = ClusterScan();
              seg.scan(s, i, want);
              final got = ClusterScan();
              final ok = seg.scanUnits(wide, 3 + i, 3 + s.length, got);
              if (mode == TextMode.legacy) {
                expect(ok, isTrue);
              }
              if (ok) {
                expect(
                  _show(got),
                  _show(want..end += 3),
                  reason: '${s.codeUnits} at $i',
                );
              }
            }
          }
        },
      );

      test('scanSingle leaves the scan as it was where it says no, and where '
          'it says yes holds all of scan but the end ($mode, $ambiguous)', () {
        final seg = TextSegmenter(mode: mode, ambiguousWidth: ambiguous);
        for (var c = 0; c <= 0xFFFF; c++) {
          for (final f in followers) {
            final got = ClusterScan();
            _dirty(got);
            final yes = seg.scanSingle(c, f, got);
            if (!yes) {
              expect(_show(got), _show(ClusterScan()..also(_dirty)));
              continue;
            }
            final text = String.fromCharCodes([c, if (f >= 0) f]);
            final want = ClusterScan();
            seg.scan(text, 0, want);
            expect(got.end, -7, reason: "the end is the caller's");
            expect(want.end, 1);
            expect(_show(got..end = 1), _show(want));
          }
        }
      });
    }
  }

  test('scanUnits in the graphemes mode answers for a cluster of one code '
      'unit and for nothing longer', () {
    final seg = TextSegmenter();
    final u = Uint16List.fromList('é'.codeUnits);
    expect(seg.scanUnits(u, 0, 2, ClusterScan()), isFalse);
    expect(seg.scanUnits(u, 0, 1, ClusterScan()), isTrue);
  });
}

extension on ClusterScan {
  ClusterScan also(void Function(ClusterScan) f) {
    f(this);
    return this;
  }
}
