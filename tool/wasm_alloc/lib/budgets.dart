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

/// The Dart SDK, major and minor, whose dart2wasm the budgets were measured
/// with: the one the extension's widget is built with. An older SDK's
/// dart2wasm allocates where this one does not (3.13.7's, CI's pin for the
/// minimum the packages support, over twenty times the budget on sgr-rgb),
/// so the gate measures only on this SDK or a newer one and is skipped, and
/// says so, on an older (`sdkTooOld`). Moved up with the budgets measured
/// again on the new SDK, in one commit.
const budgetSdk = (3, 14);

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
  // The loads from here on are `bin/images_probe.dart`'s, a program of their
  // own: they need the emulator's events, which dart2wasm drops from a
  // program where none is assigned, and with them in the program of the
  // others `titles-links` measured 8.10 and `frame-ui-frames` 0.09 (up from
  // 5.47 and 0.07), which their budgets then had to follow.
  // The decoders' own: the emulator's payload copy, then a whole image of
  // RGBA (4 bytes a pixel) from a sixel of about a byte a pixel, or from
  // kitty's base64 RGB (1.33 bytes of text a pixel's 3 of data): the output
  // is the cost, not a per-byte slip (a loop allocating would show above it).
  'decode-sixel': 16.38,
  'decode-kitty': 5.45,
  // The widget's frame builder over the emulator (probe.dart: a ScreenView
  // update and every row built after each 8 KiB, the theme set again every
  // fourth frame). StyleColors.clear() keeps its tables: with it regrowing
  // them, sgr-256 measured 23.66 and sgr-rgb 8.07. What is left of the two
  // is the styles resolved again after each clear (a color per style a
  // frame holds, some 25 bytes each under dart2wasm, not yet explained) and,
  // without the theme set, 2.64 and 1.91 a frame's rows built (dart2wasm).
  'frame-text-screen': 0.05,
  'frame-sgr-256': 7.12,
  'frame-sgr-rgb': 2.49,
  'frame-ui-frames': 0.07,
  // The frame with images in view (images_probe.dart): the view's placements
  // found and laid out after each chunk, over the frame builder's own (a
  // sixel stream of about a byte a pixel; 2.41 measured, the frame's rows
  // built after each 8 KiB with the styles the images' colours make).
  'frame-images': 2.77,
};

/// The budget a measurement of [perByte] would get: [margin] over it, to the
/// cent upward, at least [floor].
double budgetFor(double perByte) {
  final raw = perByte * margin;
  final cents = (raw * 100 - 1e-6).ceil() / 100;
  return cents < floor ? floor : cents;
}
