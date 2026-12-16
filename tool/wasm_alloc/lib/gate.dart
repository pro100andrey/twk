/// The gate's verdict: measures against budgets, as text.
library;

import 'budgets.dart';
import 'gc_log.dart';

/// One load's line of the table.
class Row {
  Row(this.measure, this.budget);

  final Measure measure;

  /// Null where the load has no budget: a load added without one fails.
  final double? budget;

  bool get over => budget == null || measure.perByte > budget!;
}

/// The verdict on some measures against budgets (the file's, by default).
class Verdict {
  Verdict(
    Iterable<Measure> measures, {
    Map<String, double> budgets = budgets,
    this.problems = const [],
  }) : rows = [for (final m in measures) Row(m, budgets[m.name])];

  final List<Row> rows;
  final List<String> problems;

  bool get passed => problems.isEmpty && rows.every((r) => !r.over);

  List<Row> get failures => [
    for (final r in rows)
      if (r.over) r,
  ];

  /// The table, then a line for each load over its budget, each problem.
  String render() {
    final b = StringBuffer()
      ..writeln(
        '${'load'.padRight(16)}${'B/byte'.padLeft(9)}${'budget'.padLeft(9)}'
        '${'MB fed'.padLeft(9)}',
      );
    for (final r in rows) {
      final budget = r.budget == null ? '-' : r.budget!.toStringAsFixed(2);
      b.writeln(
        '${r.measure.name.padRight(16)}'
        '${r.measure.perByte.toStringAsFixed(2).padLeft(9)}'
        '${budget.padLeft(9)}'
        '${(r.measure.bytes / (1 << 20)).toStringAsFixed(2).padLeft(9)}'
        '${r.over ? '  OVER' : ''}',
      );
    }
    for (final r in failures) {
      b.writeln(
        r.budget == null
            ? 'wasm-alloc: ${r.measure.name} has no budget (lib/budgets.dart)'
            : 'wasm-alloc: ${r.measure.name} allocates '
                  '${r.measure.perByte.toStringAsFixed(2)} B per byte, '
                  'budget ${r.budget!.toStringAsFixed(2)}',
      );
    }
    for (final p in problems) {
      b.writeln('wasm-alloc: $p');
    }
    if (passed) {
      for (final r in rows) {
        final now = budgetFor(r.measure.perByte);
        if (now < r.budget! * 0.85) {
          b.writeln(
            'wasm-alloc: ${r.measure.name} could be tightened to '
            '${now.toStringAsFixed(2)} (--tighten)',
          );
        }
      }
    }
    return b.toString();
  }
}

/// The lines of `budgets` that today's [measures] would write, each budget
/// the lower of the old and the new: a ratchet only goes down.
String tighten(
  Iterable<Measure> measures, {
  Map<String, double> old = budgets,
}) {
  final b = StringBuffer();
  for (final m in measures) {
    final now = budgetFor(m.perByte);
    final was = old[m.name];
    final next = was == null || now < was ? now : was;
    final note = was != null && now < was
        ? '  // was ${was.toStringAsFixed(2)}'
        : '';
    b.writeln("  '${m.name}': ${next.toStringAsFixed(2)},$note");
  }
  return b.toString();
}

/// The table of the kinds' report: bytes per repetition and per byte, the
/// most allocating first.
String renderKinds(Iterable<Measure> measures, int reps) {
  final sorted = measures.toList()
    ..sort((a, b) => b.perByte.compareTo(a.perByte));
  final b = StringBuffer()
    ..writeln(
      '${'sequence'.padRight(16)}${'B/byte'.padLeft(9)}'
      '${'B/rep'.padLeft(9)}',
    );
  for (final m in sorted) {
    b.writeln(
      '${m.name.padRight(16)}${m.perByte.toStringAsFixed(2).padLeft(9)}'
      '${(m.allocated / reps).toStringAsFixed(1).padLeft(9)}',
    );
  }
  return b.toString();
}
