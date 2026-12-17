// The frame benchmark's verdict on one scenario (`tool/bench.dart`): a pure
// function over the numbers measured for the two builds, so what decides a
// scenario, and why, is stated and tested in one place.
//
// Time between two AOT builds moves by up to 10 % with where the code is
// placed (loops across cache lines, branch-predictor slots), whatever the
// change was, while the instructions retired over a fixed number of frames
// do not move with placement. So a time loss with the same instructions is
// a layout effect, reported as such and not failed; a time loss with more
// instructions is work, and fails.

/// A ratio of times above this is slower.
const timeSlower = 1.05;

/// A ratio of instruction counts above this fails the gate: 2 %.
const instructionsMore = 1.02;

/// Instruction counts within this of each other (1 %, both ways) are the
/// same work: a time loss over them is the code's placement.
const instructionsSame = 0.01;

/// What decided a scenario.
enum Criterion {
  /// It writes more bytes per frame.
  bytes('bytes'),

  /// It retires more than 2 % more instructions per frame.
  instructions('instructions'),

  /// Slower by more than 5 %, with the instructions not within 1 % of the
  /// baseline's (or not counted), and the times counting.
  time('time'),

  /// Slower by more than 5 % with the instructions within 1 % and the same
  /// bytes: the work is the same, the code sits elsewhere.
  layout('layout'),

  /// Slower by more than 5 %, but the times do not count (the machine was
  /// busy, or the run not pinned): measure again when it is quiet.
  timeUnreliable('time, not counted'),

  /// Nothing worse, the instructions (counted) having judged it.
  okInstructions('ok (instructions)'),

  /// Nothing worse, the times alone having judged it (no instruction count).
  okTime('ok (time)');

  const Criterion(this.label);

  /// How the report names it.
  final String label;
}

/// The verdict on one scenario: what decided it and whether that fails the
/// run.
typedef Verdict = ({Criterion criterion, bool fails});

/// Judges one scenario from the ratios `after / before` of its time
/// ([time]) and, where counted, of its instructions per frame
/// ([instructions]); [moreBytes] says it writes more bytes per frame, and
/// [timesCount] that the run was pinned with the core's sibling idle.
///
/// Order: more bytes fail; more than [instructionsMore] times the
/// instructions fail, whatever the time and the machine; a time above
/// [timeSlower] is then `layout` where the instructions are within
/// [instructionsSame] of the baseline's, otherwise `time` (failed only where
/// [timesCount]); everything else passes.
Verdict judgeScenario({
  required double time,
  required double? instructions,
  required bool moreBytes,
  required bool timesCount,
}) {
  if (moreBytes) {
    return (criterion: Criterion.bytes, fails: true);
  }
  if (instructions != null && instructions > instructionsMore) {
    return (criterion: Criterion.instructions, fails: true);
  }
  if (time > timeSlower) {
    if (instructions != null &&
        (instructions - 1).abs() <= instructionsSame + 1e-9) {
      return (criterion: Criterion.layout, fails: false);
    }
    return timesCount
        ? (criterion: Criterion.time, fails: true)
        : (criterion: Criterion.timeUnreliable, fails: false);
  }
  return (
    criterion: instructions == null
        ? Criterion.okTime
        : Criterion.okInstructions,
    fails: false,
  );
}
