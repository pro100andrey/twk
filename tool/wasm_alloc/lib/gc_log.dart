/// What the probe's output says: V8's `--trace-gc-nvp` lines among the
/// probe's marks, read as bytes allocated per unit of work.
library;

import 'dart:convert';

/// The bytes V8 allocated while the probe fed a load once more: [bytes] of
/// input.
class Measure {
  const Measure(
    this.name,
    this.bytes,
    this.allocated, [
    this.samples = const [],
  ]);

  final String name;

  /// The input fed.
  final int bytes;

  /// Everything V8 reports allocated from `#BEGIN` to `#END`, the forced
  /// collection that ends the span among them: the span is bracketed by
  /// collections, so the total is the span's own, not the heap's. Where the
  /// load was measured in several passes, the LEAST of them: the emulator's
  /// own allocation is the same in each, and what a pass has over the least
  /// is the engine's (a tier-up, a compile finishing under load), which
  /// lands in one pass and not the next.
  final int allocated;

  /// Each pass's total, in order, where there were several.
  final List<int> samples;

  /// Bytes allocated per byte of input.
  double get perByte => bytes == 0 ? 0 : allocated / bytes;
}

/// The result of reading the output: what was measured, and what looked
/// wrong in it (a JS error, a load that began and did not end).
class GcLog {
  const GcLog(this.measures, this.problems);

  final List<Measure> measures;
  final List<String> problems;
}

/// Reads the probe's stdout (and stderr) [lines]. A name that spans more than
/// once (a load measured in passes) is one [Measure], of its least span.
///
/// A GC line is `[pid:isolate:0] N ms: GC: {json}` (the nvp format of node
/// 26, one JSON object; node 22 prints `key=value` pairs, which this does
/// not read, see `readsGcFormat`); its `allocated` is the bytes allocated
/// since the collection before. Only lines between a `#BEGIN name bytes
/// chunks` and its `#END name check` count.
GcLog readGcLog(Iterable<String> lines) {
  final spans = <String, List<int>>{};
  final sizes = <String, int>{};
  final problems = <String>[];
  String? name;
  var bytes = 0;
  var allocated = 0;
  var collections = 0;
  for (final line in lines) {
    if (line.startsWith('#BEGIN ')) {
      if (name != null) {
        problems.add('$name began and did not end');
      }
      final parts = line.split(' ');
      name = parts[1];
      bytes = int.parse(parts[2]);
      allocated = 0;
      collections = 0;
    } else if (line.startsWith('#END ')) {
      if (name == null) {
        problems.add('an end without a begin: $line');
      } else if (collections == 0) {
        problems.add('$name: no collection logged (--trace-gc-nvp missing?)');
      } else {
        (spans[name] ??= []).add(allocated);
        sizes[name] = bytes;
      }
      name = null;
    } else if (name != null) {
      final at = line.indexOf('GC: {');
      if (at >= 0) {
        final json = jsonDecode(line.substring(at + 4)) as Map<String, Object?>;
        allocated += (json['allocated'] as num? ?? 0).toInt();
        collections++;
      }
    }
    if (line.contains('Error') && !line.startsWith('#')) {
      problems.add(line.trim());
    }
  }
  if (name != null) {
    problems.add('$name began and did not end');
  }
  final measures = [
    for (final e in spans.entries)
      Measure(
        e.key,
        sizes[e.key]!,
        e.value.reduce((a, b) => a < b ? a : b),
        e.value,
      ),
  ];
  return GcLog(measures, problems);
}
