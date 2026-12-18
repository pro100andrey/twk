/// Which glyphs a font draws in color, so that the atlas keeps them as they
/// are rather than as a mask the foreground tints.
library;

/// Whether the cluster [text] is an emoji presentation: it asks for it
/// (U+FE0F), it is a flag, or it is [wide] and made of pictographs.
///
/// A rule on the text, not a look at the pixels drawn: the answer is needed
/// before the glyph is rasterised, and the font a fallback picks does not
/// change it. A narrow symbol with no U+FE0F (a text arrow, a dingbat) is a
/// mask.
bool isColorGlyph(String text, {required bool wide}) {
  for (final r in text.runes) {
    if (r == 0xFE0F || (r >= 0x1F1E6 && r <= 0x1F1FF)) {
      return true;
    }
    if (wide && _pictograph(r)) {
      return true;
    }
  }
  return false;
}

bool _pictograph(int r) =>
    (r >= 0x231A && r <= 0x23FF) ||
    (r >= 0x25FD && r <= 0x25FE) ||
    (r >= 0x2600 && r <= 0x27BF) ||
    (r >= 0x2B1B && r <= 0x2B55) ||
    (r >= 0x1F000 && r <= 0x1FAFF);
