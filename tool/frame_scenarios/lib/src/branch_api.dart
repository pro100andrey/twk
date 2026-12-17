/// What the scenarios use that an older core may lack, in one place: a
/// baseline build of the benchmark (`tool/bench.dart --baseline=REF`)
/// replaces this file with `branch_api_baseline.dart`, which says the core
/// of REF has none of it, and the scenarios that need it drop out of that
/// build.
// ignore_for_file: avoid_dynamic_calls
library;

import 'dart:typed_data';

import 'package:twk_core/twk_core.dart';

/// The glyph word of cell [i] of [s], and the raw style id of it.
///
/// Dynamic: this file is compiled against the baseline's core too, whose
/// surface has `cells` and `styles` and no `glyphAt`.
int cellGlyphAt(Surface s, int i) {
  final dynamic d = s;
  try {
    return d.glyphAt(i) as int;
    // the baseline's surface has no such method: that is what is asked
    // ignore: avoid_catching_errors
  } on NoSuchMethodError {
    return d.cells[i] as int;
  }
}

/// See [cellGlyphAt].
int cellRawStyleAt(Surface s, int i) {
  final dynamic d = s;
  try {
    return d.styleAt(i) as int;
    // the baseline's surface has no such method: that is what is asked
    // ignore: avoid_catching_errors
  } on NoSuchMethodError {
    return d.styles[i] as int;
  }
}

/// Whether [RenderParagraph] takes the `ellipsis` it cuts with.
const hasParagraphEllipsis = true;

/// Whether the core plays a kitty animation on a terminal that does
/// ([TerminalCaps.kittyAnimation], [ImageAnimation]).
const hasKittyAnimation = true;

/// A terminal of kitty's protocol that plays its animations.
const kittyAnimationCaps = TerminalCaps(
  graphics: GraphicsProtocol.kitty,
  kittyAnimation: true,
);

/// kitty images of [frames], [pixelWidth] × [pixelHeight] pixels each, kept
/// on the terminal while not shown ([ImageKeep]), as an `Image` draws an
/// animation's frames one by one.
List<TerminalImage> keptKittyFrames(
  List<Uint8List> frames, {
  required int pixelWidth,
  required int pixelHeight,
}) {
  final keep = ImageKeep();
  return [
    for (final f in frames)
      TerminalImage(
        GraphicsProtocol.kitty,
        f,
        pixelWidth: pixelWidth,
        pixelHeight: pixelHeight,
        keep: keep,
      ),
  ];
}

/// A kitty image of [first] then [rest], shown for [delays] each.
TerminalImage animatedKittyImage(
  Uint8List first,
  List<Uint8List> rest,
  List<Duration> delays, {
  required int pixelWidth,
  required int pixelHeight,
}) => TerminalImage(
  GraphicsProtocol.kitty,
  first,
  pixelWidth: pixelWidth,
  pixelHeight: pixelHeight,
  animation: ImageAnimation(rest, delays),
);

/// Whether the scenarios of a [RenderParagraph] that keeps its paint
/// (`keepsPaint`) are listed. Off: in the benchmark's executable they shift
/// the times of scenarios that have nothing to do with them (the decoding
/// of keys by 5 %, typing into 40k characters by 8 %: where the compiler
/// puts the code), which the plain path is held to main's by. Set it to
/// true to measure them, `wrap-kept` against `wrap`.
const hasKeepsPaint = false;

/// A [RenderParagraph] of [spans] cut off with [ellipsis] at [maxLines],
/// keeping its paint when [keepsPaint], or by itself when [autoKeepsPaint].
RenderParagraph cutParagraph(
  List<(String, Pen)> spans, {
  required int? maxLines,
  required String ellipsis,
  bool keepsPaint = false,
  bool autoKeepsPaint = false,
}) => RenderParagraph(
  spans,
  overflow: maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
  maxLines: maxLines,
  ellipsis: ellipsis,
  keepsPaint: keepsPaint,
  autoKeepsPaint: autoKeepsPaint,
);

/// What [styles] holds of the style a cell of [Surface.styleAt] has, [raw]:
/// its colors and underline color as packed ints, its attributes and link.
({int fg, int bg, int attrs, int underline, String? link}) cellStyleOf(
  StyleTable styles,
  int raw,
) => (
  fg: styles.fgOf(StyleId(raw)).value,
  bg: styles.bgOf(StyleId(raw)).value,
  attrs: styles.attrsOf(StyleId(raw)),
  underline: styles.underlineColorOf(StyleId(raw)).value,
  link: styles.linkOf(StyleId(raw)),
);

/// Constraints of up to [width] × [height] cells, on a core whose
/// constructor takes its bounds as `maxWidth` and `maxHeight`, as `maxW` and
/// `maxH` (the core before `parity-renames`) or, an older one, by position:
/// the call is dynamic, so that this file builds against all.
BoxConstraints constraintsUpTo(int width, int height) {
  const Function make = BoxConstraints.new;
  try {
    return Function.apply(make, const [], {
      #maxWidth: width,
      #maxHeight: height,
    }) as BoxConstraints;
    // the only way to tell a core by its constructor
    // ignore: avoid_catching_errors
  } on NoSuchMethodError {
    try {
      return Function.apply(make, const [], {#maxW: width, #maxH: height})
          as BoxConstraints;
      // an older core than the one before `parity-renames`
      // ignore: avoid_catching_errors
    } on NoSuchMethodError {
      return Function.apply(make, [0, width, 0, height]) as BoxConstraints;
    }
  }
}
