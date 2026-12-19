/// Measuring a font in the browser: what the canvas says of its glyphs and
/// its line, made the whole device pixels of a cell.
library;

import 'package:web/web.dart' as web;

import '../model/metrics.dart';
import '../model/resolved_font.dart';

/// Measures [font] at the device pixel ratio [dpr].
///
/// The advance is that of `M` at the font's size in device pixels, the line
/// the font's own ascent and descent, scaled by [TerminalFont.lineHeight];
/// [TerminalFont.letterSpacing] is added to the advance. A font not loaded
/// yet is measured as the fallback the browser draws it in: the caller
/// measures again when the font arrives (`document.fonts`).
ResolvedFont resolveFont(TerminalFont font, double dpr) {
  final context =
      web.HTMLCanvasElement().getContext('2d')! as web.CanvasRenderingContext2D;
  final probe = ResolvedFont(
    font: font,
    metrics: Metrics(advance: 1, lineHeight: 1, dpr: dpr),
    advance: 1,
    baseline: 0,
  );
  context.font = probe.css();
  final m = context.measureText('M');
  final advance = m.width;
  var ascent = m.fontBoundingBoxAscent;
  var descent = m.fontBoundingBoxDescent;
  if (!(ascent + descent > 0)) {
    ascent = font.size * dpr * 0.9;
    descent = font.size * dpr * 0.3;
  }
  final metrics = Metrics(
    advance: advance / dpr + font.letterSpacing,
    lineHeight: (ascent + descent) / dpr * font.lineHeight,
    dpr: dpr,
  );
  final baseline = ((metrics.cellHeight - (ascent + descent)) / 2 + ascent)
      .roundToDouble();
  return ResolvedFont(
    font: font,
    metrics: metrics,
    advance: advance,
    baseline: baseline,
  );
}
