/// The options of the alloc tools and the lines of their report.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'profiler.dart';

final class AllocOptions {
  AllocOptions({
    required this.width,
    required this.height,
    required this.frames,
    required this.top,
    required this.only,
    required this.json,
    this.cpu = false,
    this.trace = const [],
    this.traceFrames = 5,
    this.peak = 0,
    this.toggle = 0,
    this.probe = 0,
    this.linear = false,
  });

  /// Parses `--size=COLSxROWS` (200x60), `--frames=N` (a scenario's own
  /// count by default), `--top=N` (8 classes a scenario), `--only=A,B` and
  /// `--json=PATH`; `--cpu` adds where the time went, from the VM's CPU
  /// samples; `--trace=A,B` where the objects of classes A and B were
  /// allocated, by stack (the VM's allocation tracing); `--trace-frames=N`
  /// the frames of a stack shown (5 by default); `--peak=N` the heap's and
  /// the process's peak over N single steps of each scenario that names
  /// the size of what it copies; `--toggle=N` the time of N expansions and
  /// N folds of the 100k-item array of the 50 MB JSON document, no frame
  /// drawn (`json-toggle-100k`).
  factory AllocOptions.parse(List<String> args) {
    var width = 200;
    var height = 60;
    int? frames;
    var top = 8;
    Set<String>? only;
    String? json;
    var cpu = false;
    var trace = const <String>[];
    var traceFrames = 5;
    var peak = 0;
    var toggle = 0;
    var probe = 0;
    var linear = false;
    for (final a in args) {
      final eq = a.indexOf('=');
      final key = eq < 0 ? a : a.substring(0, eq);
      final value = eq < 0 ? '' : a.substring(eq + 1);
      switch (key) {
        case '--size':
          final m = RegExp(r'^(\d+)x(\d+)$').firstMatch(value);
          if (m == null) {
            throw FormatException('bad --size: $value');
          }
          width = int.parse(m[1]!);
          height = int.parse(m[2]!);
        case '--frames':
          frames = int.parse(value);
        case '--top':
          top = int.parse(value);
        case '--only':
          only = value.split(',').toSet();
        case '--json':
          json = value;
        case '--cpu':
          cpu = true;
        case '--trace':
          trace = value.split(',');
        case '--trace-frames':
          traceFrames = int.parse(value);
        case '--peak':
          peak = int.parse(value);
        case '--toggle':
          toggle = int.parse(value);
        case '--probe':
          probe = int.parse(value);
        case '--linear':
          linear = true;
        default:
          throw FormatException('unknown option: $a');
      }
    }
    return AllocOptions(
      width: width,
      height: height,
      frames: frames,
      top: top,
      only: only,
      json: json,
      cpu: cpu,
      trace: trace,
      traceFrames: traceFrames,
      peak: peak,
      toggle: toggle,
      probe: probe,
      linear: linear,
    );
  }

  final int width;
  final int height;
  final int? frames;
  final int top;
  final Set<String>? only;
  final String? json;
  final bool cpu;

  /// The classes whose allocations are traced (`--trace`).
  final List<String> trace;

  /// How many frames of the program a traced stack shows (`--trace-frames`).
  final int traceFrames;

  /// How many single steps the peak is measured over (`--peak`); 0 is off.
  final int peak;

  /// How many expansions and folds are timed (`--toggle`); 0 is off.
  final int toggle;

  /// How many single steps are timed one by one and have the scenario's
  /// counters read over them (`--probe`); 0 is off.
  final int probe;

  /// Whether the Markdown streams are measured late in their input, at
  /// 1x and 4x of it (`--linear`).
  final bool linear;

  bool wants(String name) => only == null || only!.contains(name);
}

/// Prints the scenarios' lines as they are measured and, at the end, writes
/// them all as JSON.
final class AllocReport {
  AllocReport(this.opts) {
    stdout.writeln(
      '${'scenario'.padRight(18)} ${'unit'.padRight(6)}'
      '${'B/unit'.padLeft(10)}${'obj/unit'.padLeft(10)}'
      '${'B out/fr'.padLeft(10)}${'fr/unit'.padLeft(8)}'
      '${'scav/kst'.padLeft(9)}${'old/kst'.padLeft(8)}'
      '${'gc ms/kst'.padLeft(10)}${'max ms'.padLeft(7)}'
      '${'µs/unit'.padLeft(10)}',
    );
  }

  final AllocOptions opts;
  final _json = <Map<String, Object?>>[];

  /// Where [steps] steps (of [perStep] units each) allocated the traced
  /// classes: the [AllocOptions.top] stacks of each, with the objects a
  /// unit.
  void traces(
    List<({String cls, int count, String stack})> found,
    int steps, {
    int perStep = 1,
  }) {
    final units = steps * perStep;
    for (final cls in opts.trace) {
      final of = found.where((t) => t.cls == cls).take(opts.top).toList();
      stdout.writeln('    $cls allocated at (objects a unit, $units units):');
      if (of.isEmpty) {
        stdout.writeln('      nowhere');
      }
      for (final t in of) {
        stdout.writeln(
          '      ${(t.count / units).toStringAsFixed(2).padLeft(7)}  '
          '${t.stack}',
        );
      }
    }
  }

  /// The classes with the most bytes live in the heap, after the peak.
  void live(List<({String cls, int bytes, int count})> top) {
    stdout.writeln('      live heap by class, after a collection:');
    for (final c in top.take(opts.top)) {
      stdout.writeln(
        '        ${(c.bytes / 1e6).toStringAsFixed(1).padLeft(7)} MB '
        '${c.count.toString().padLeft(9)} objects  ${c.cls}',
      );
    }
  }

  /// Over [steps] single steps of [name]: the median time of a step in
  /// microseconds (JIT) and what its counters ([before], [after]) grew by a
  /// step.
  void probed(
    String name, {
    required int steps,
    required double medianMicros,
    required Map<String, int> before,
    required Map<String, int> after,
  }) {
    final counters = [
      for (final k in after.keys)
        // a counter of a part (`line K`) is shown where it changed
        if (!k.startsWith('line ') || after[k] != before[k])
          '$k ${before[k]}->${after[k]} (${((after[k]! - (before[k] ?? 0)) / steps).toStringAsFixed(3)}/step)',
    ];
    stdout.writeln(
      '    probe over $steps steps: median ${medianMicros.toStringAsFixed(1)} '
      'us a step (JIT)${counters.isEmpty ? '' : '; ${counters.join('; ')}'}',
    );
    _json.add({
      'scenario': name,
      'probe': {
        'steps': steps,
        'medianMicros': medianMicros,
        'before': before,
        'after': after,
      },
    });
  }

  /// One scenario: [s] over its steps, each [perStep] [unit]s; [frames]
  /// and [bytesOut] what was written over its [Sample.steps] (null where
  /// nothing is).
  void add(
    String name,
    Sample s, {
    String unit = 'frame',
    int perStep = 1,
    int? frames,
    int? bytesOut,
  }) {
    final units = s.frames * perStep;
    final gcUnits = s.gcFrames * perStep;
    final steps = s.steps * perStep;
    // collections per 1000 steps
    final k = 1000 / s.gcFrames;
    final out = bytesOut == null || frames == null || frames == 0
        ? '-'
        : (bytesOut / frames).toStringAsFixed(0);
    String f(num v, int width, [int digits = 0]) =>
        v.toStringAsFixed(digits).padLeft(width);
    stdout
      ..writeln(
        '${name.padRight(18)} ${unit.padRight(6)}'
        '${f(s.bytes / units, 10)}${f(s.objects / units, 10, 1)}'
        '${out.padLeft(10)}'
        '${frames == null ? '-'.padLeft(8) : f(frames / steps, 8, 2)}'
        '${f(s.scavenges * k, 9, 1)}${f(s.markSweeps * k, 8, 1)}'
        '${f(s.gcMicros / 1000 * k, 10, 1)}${f(s.maxPauseMicros / 1000, 7, 2)}'
        '${f(s.micros / gcUnits, 10, 1)}',
      )
      ..writeln(
        [
          for (final c in s.classes.take(opts.top)) _class(c, units),
          if (s.vmBytes > 0) '(vm) ${(s.vmBytes / units).toStringAsFixed(0)}B',
        ].join('  ').replaceAll(RegExp('^'), '    '),
      );
    if (s.cpuSamples > 0) {
      String pc(int n) => '${(100 * n / s.cpuSamples).toStringAsFixed(0)}%';
      final bySelf = List.of(s.cpu)..sort((a, b) => b.self.compareTo(a.self));
      final self = [
        for (final c in bySelf.take(opts.top)) '${c.name} ${pc(c.self)}',
      ];
      // what runs every step (the harness, the loop) says nothing
      final inclusive = [
        for (final c
            in s.cpu
                .where((c) => c.inclusive < s.cpuSamples * 0.97)
                .take(opts.top * 2))
          '${c.name} ${pc(c.inclusive)}',
      ];
      stdout
        ..writeln('    cpu ${s.cpuSamples} samples, self: ${self.join('  ')}')
        ..writeln('    inclusive: ${inclusive.join('  ')}');
    }
    _json.add({
      'scenario': name,
      'unit': unit,
      'perStep': perStep,
      'size': '${opts.width}x${opts.height}',
      'framesWritten': ?frames,
      'bytesWritten': ?bytesOut,
      ...s.toJson(top: opts.top),
    });
  }

  /// The peak memory over single steps of scenario [name] that copy
  /// [payload] bytes ([peaks], one per step): the median of each measure
  /// and its ratio to [payload].
  void peaks(String name, List<PeakSample> peaks, int payload) {
    String mb(num b) => (b / 1e6).toStringAsFixed(1).padLeft(7);
    String x(num b) => (b / payload).toStringAsFixed(2).padLeft(6);
    final heapUsed = median([for (final p in peaks) p.heapUsedGrowth]);
    final heapCap = median([for (final p in peaks) p.heapCapacityGrowth]);
    final heapUsedAbs = median([for (final p in peaks) p.heapUsedPeak]);
    final rss = [for (final p in peaks) ?p.rssGrowth];
    final rssAbs = [for (final p in peaks) ?p.rssPeak];
    stdout
      ..writeln(
        '    peak over ${peaks.length} steps, copied text '
        '${mb(payload).trim()} MB (VM service: the heap after each '
        'collection of the step and a reading after it, a collection the '
        'resolution; RSS: the kernel high-water VmHWM, a page):',
      )
      ..writeln(
        '      heap in use    +${mb(heapUsed)} MB = ${x(heapUsed)} x '
        '(peak ${mb(heapUsedAbs).trim()} MB)',
      )
      ..writeln(
        '      heap capacity  +${mb(heapCap)} MB = ${x(heapCap)} x',
      )
      ..writeln(
        rss.isEmpty
            ? '      RSS            not available'
            : '      RSS high-water +${mb(median(rss))} MB = '
                  '${x(median(rss))} x (peak ${mb(median(rssAbs)).trim()} MB)',
      )
      ..writeln(
        '      collections during a step: '
        '${median([for (final p in peaks) p.collections])} (median)',
      );
    _json.add({
      'scenario': name,
      'peak': {
        'steps': peaks.length,
        'copiedBytes': payload,
        'heapUsedGrowthBytes': heapUsed,
        'heapCapacityGrowthBytes': heapCap,
        'heapUsedPeakBytes': heapUsedAbs,
        'rssGrowthBytes': rss.isEmpty ? null : median(rss),
        'heapUsedGrowthOverCopied': heapUsed / payload,
        'heapCapacityGrowthOverCopied': heapCap / payload,
        'rssGrowthOverCopied': rss.isEmpty ? null : median(rss) / payload,
      },
    });
  }

  /// The times in ns of expansions ([expand]) and folds ([fold]) of one
  /// container, each a toggle's own, against a [target] in µs.
  void toggles(
    String name, {
    required List<int> expand,
    required List<int> fold,
    required int overhead,
    required double target,
  }) {
    String us(int ns) => (ns / 1000).toStringAsFixed(1);
    final e = median(expand);
    final f = median(fold);
    final ok = e / 1000 < target;
    stdout
      ..writeln(
        '$name  toggle alone, no frame, JIT (the tool runs no AOT): '
        'expand median ${us(e)} us (min ${us(expand.reduce(math.min))}, '
        'max ${us(expand.reduce(math.max))}, n=${expand.length}), fold '
        'median ${us(f)} us (n=${fold.length}); an empty clock.run costs '
        '${us(overhead)} us of it',
      )
      ..writeln(
        '    target < ${target.toStringAsFixed(0)} us for an expansion: '
        '${ok ? 'met' : 'MISSED'}',
      );
    _json.add({
      'scenario': name,
      'toggle': {
        'expandMedianNanos': e,
        'foldMedianNanos': f,
        'expandMinNanos': expand.reduce(math.min),
        'expandMaxNanos': expand.reduce(math.max),
        'n': expand.length,
        'emptyRunNanos': overhead,
        'targetMicros': target,
        'met': ok,
      },
    });
  }

  /// Prints whether a scenario meant to be still ([name]) was: at most
  /// [maxBytes] a unit allocated and no frame written ([frames] written
  /// over its steps). False where it was not.
  bool expectQuiet(
    String name,
    Sample s, {
    required int perStep,
    required int frames,
    int maxBytes = 64,
  }) {
    final perUnit = s.bytes / (s.frames * perStep);
    final ok = perUnit <= maxBytes && frames == 0;
    stdout.writeln(
      '    quiet: ${ok ? 'ok' : 'FAILED'} '
      '(${perUnit.toStringAsFixed(1)} B a unit, at most $maxBytes; '
      '$frames frames written, none expected)',
    );
    return ok;
  }

  /// Prints whether the style table of a scenario ([name]) was as long
  /// after its steps ([after] ids) as before them ([before]): a pen or a
  /// style made again for each frame, never freed, grows it. False where it
  /// grew.
  bool expectStylesStable(
    String name, {
    required int before,
    required int after,
  }) {
    final ok = after <= before;
    stdout.writeln(
      '    styles: ${ok ? 'ok' : 'FAILED'} '
      '($before style ids before the steps, $after after; no growth '
      'expected)',
    );
    return ok;
  }

  static String _class(ClassAllocs c, int units) {
    final b = (c.bytes / units).toStringAsFixed(0);
    final o = (c.objects / units).toStringAsFixed(1);
    return '${c.name} ${b}B/$o';
  }

  void end() {
    if (opts.json case final path?) {
      File(path).writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(_json),
      );
    }
  }
}

/// The median of [values] (the upper of the two middle ones when even).
int median(List<int> values) {
  if (values.isEmpty) {
    throw ArgumentError('no values');
  }
  final sorted = List.of(values)..sort();
  return sorted[sorted.length ~/ 2];
}
