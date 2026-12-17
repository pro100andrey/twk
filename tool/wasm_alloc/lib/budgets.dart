/// What each load may allocate under dart2wasm: bytes per byte of input.
///
/// A RATCHET. The numbers are what the emulator allocated when the gate was
/// written (2026-12-17, twk_term at perf-port after the first slices of
/// termcore-port), each rounded up by [margin] so that a run's noise (a
/// scavenge's accounting, a string the host logs) does not fail it; a load
/// that allocates more than its budget fails `wasm-alloc` in `handover` and
/// `ci`. They only go down:
///
/// 1. a slice that lowers a load's allocation runs
///    `dart run tool/wasm_alloc/bin/wasm_alloc.dart --tighten`, which prints
///    the budgets today's build would get (never above these), after two
///    runs that agree;
/// 2. the printed lines replace the ones below, in the slice's commit, with
///    the slice's measured gain in its message.
///
/// A budget raised needs its reason on the line, here, and in the handover.
library;

/// The slack over a measurement a budget keeps, as a factor.
const margin = 1.15;

/// The smallest budget, bytes per byte: a load already near zero is held to
/// this, so that a gate does not fail on a few bytes of the host's own.
const floor = 0.05;

/// Bytes allocated per byte of input, by load. Every load of `loadNames` has
/// one (a test holds it to that).
const budgets = <String, double>{
  'text-screen': 0.05,
  'sgr-256': 0.08,
  'sgr-rgb': 0.07,
  'scroll-short': 0.05,
  'scroll-lines': 0.05,
  'region-bottom': 0.05,
  'region-top': 0.05,
  'cursor-motion': 0.05,
  'erase': 0.09,
  'cjk': 0.05,
  'emoji': 0.05,
  'mixed-scripts': 0.05,
  // Stays high: the load's titles and URIs all differ on purpose (the
  // same-bytes cache never hits), so each costs its decoded String and,
  // with a listener, its event.
  'titles-links': 6.29,
  'sixel': 0.05,
  'ui-frames': 0.05,
};

/// The budget a measurement of [perByte] would get: [margin] over it, to the
/// cent upward, at least [floor].
double budgetFor(double perByte) {
  final raw = perByte * margin;
  final cents = (raw * 100 - 1e-6).ceil() / 100;
  return cents < floor ? floor : cents;
}
