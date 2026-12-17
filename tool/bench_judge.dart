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
//
// A time loss over the same instructions is the code's placement only while
// the data side did not cause it: a footprint that grew (a packed word turned
// into two, a ring, a bigger table) loses time over the same instructions
// too, by L1 data-cache misses, and that is a cost of the change, not of
// where its loops fell. The cycles lost a frame are compared with what the
// L1d read misses added a frame cost ([l1dMissCycles] each): where they are
// [dataShareOfLoss] of the loss or more (and more than [dataMissesFloor] a
// frame, so a scenario of a few misses is not judged by noise), the loss is
// `time`. Loops that moved add no data misses.

/// A ratio of times above this is slower.
const timeSlower = 1.05;

/// A ratio of instruction counts above this fails the gate: 2 %.
const instructionsMore = 1.02;

/// Instruction counts within this of each other (1 %, both ways) are the
/// same work: a time loss over them is the code's placement.
const instructionsSame = 0.01;

/// Cycles one L1d read miss is taken to cost: between an L2 hit (14) and an
/// L3 hit (some 50). A miss to memory costs far more, so a loss by those is
/// explained only in part, and a few misses are not taken for a big loss.
const l1dMissCycles = 20;

/// The share of the cycles lost a frame the added L1d misses must explain
/// to make the loss the data's, not the placement's.
const dataShareOfLoss = 0.25;

/// L1d read misses a frame the rise must also exceed to count: fewer are
/// noise.
const dataMissesFloor = 100;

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
  /// bytes, the data misses not up (or not counted): the work is the same,
  /// the code sits elsewhere.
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

/// The verdict on one scenario: what decided it, and whether it broke each
/// of the two rules the report names a scenario under, whichever of them
/// decided `criterion`: it writes more bytes (`bytes`), it retires more
/// instructions (`instructions`). Whether the run fails is the report's
/// reading (`tool/xtask/bench.dart`): the time criteria fail only where the
/// times count.
typedef Verdict = ({Criterion criterion, bool bytes, bool instructions});

/// Judges one scenario from the ratios `after / before` of its time
/// ([time]) and, where counted, of its instructions per frame
/// ([instructions]); [moreBytes] says it writes more bytes per frame, and
/// [timesCount] that the run was pinned with the core's sibling idle.
/// [dataMissesAdded] is how many more L1d read misses a frame there are and
/// [cyclesAdded] how many more cycles:u, where counted.
///
/// Order: more bytes fail; more than [instructionsMore] times the
/// instructions fail, whatever the time and the machine; a time above
/// [timeSlower] is then `layout` where the instructions are within
/// [instructionsSame] of the baseline's and the data misses not the loss's
/// cause (see above), otherwise `time` (failed only
/// where [timesCount]); everything else passes. Where the data misses were
/// not counted the layout rule is the instructions' alone.
Verdict judgeScenario({
  required double time,
  required double? instructions,
  required bool moreBytes,
  required bool timesCount,
  int? dataMissesAdded,
  int? cyclesAdded,
}) {
  final instructionsUp =
      instructions != null && instructions > instructionsMore;
  final bytes = moreBytes;
  if (moreBytes) {
    return (
      criterion: Criterion.bytes,
      bytes: bytes,
      instructions: instructionsUp,
    );
  }
  if (instructionsUp) {
    return (
      criterion: Criterion.instructions,
      bytes: bytes,
      instructions: instructionsUp,
    );
  }
  if (time > timeSlower) {
    final dataUp =
        dataMissesAdded != null &&
        cyclesAdded != null &&
        dataMissesAdded > dataMissesFloor &&
        cyclesAdded > 0 &&
        dataMissesAdded * l1dMissCycles >= dataShareOfLoss * cyclesAdded;
    if (instructions != null &&
        (instructions - 1).abs() <= instructionsSame + 1e-9 &&
        !dataUp) {
      return (
        criterion: Criterion.layout,
        bytes: bytes,
        instructions: instructionsUp,
      );
    }
    return timesCount
        ? (
            criterion: Criterion.time,
            bytes: bytes,
            instructions: instructionsUp,
          )
        : (
            criterion: Criterion.timeUnreliable,
            bytes: bytes,
            instructions: instructionsUp,
          );
  }
  return (
    criterion: instructions == null
        ? Criterion.okTime
        : Criterion.okInstructions,
    bytes: bytes,
    instructions: instructionsUp,
  );
}
