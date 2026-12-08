/// The blocks of an extension as the blocks of CommonMark and GFM that a
/// view without a renderer of its own for them shows.
library;

import 'nodes.dart';

final _lowered = Expando<List<MdBlock>>('lowered block');

/// What [block], one of the blocks of an extension that a view has no
/// renderer of its own for (a formula, a custom block; an alert, a
/// definition list and the footnotes it shows as blocks of their own),
/// looks like in blocks of the base syntax: a formula a block of code of
/// the info `math`, a custom block its children, or its text as code where
/// it has none. Made once for a block.
List<MdBlock> lowerBlock(MdBlock block) => _lowered[block] ??= _lower(block);

List<MdBlock> _lower(MdBlock block) => switch (block) {
  MdMathBlock(:final lines) => [
    MdCodeBlock(lines.join('\n'), info: 'math', fenced: true),
  ],
  MdCustomBlock(:final children, :final raw) =>
    children.isNotEmpty ? children : [MdCodeBlock(raw, fenced: true)],
  _ => throw StateError('$block has a renderer of its own'),
};

/// The name an alert of [kind] shows above its blocks.
String alertTitle(MdAlertKind kind) => switch (kind) {
  MdAlertKind.note => 'Note',
  MdAlertKind.tip => 'Tip',
  MdAlertKind.important => 'Important',
  MdAlertKind.warning => 'Warning',
  MdAlertKind.caution => 'Caution',
};

/// The text of [block] without its styles, as a copy takes it where the
/// block is a widget that is not mounted: its paragraphs, code and cells,
/// one line to a line of the block, the blocks of a container one after
/// another.
String blockText(MdBlock block) {
  final out = <String>[];
  _text(block, out);
  return out.join('\n');
}

void _text(MdBlock block, List<String> out) {
  void all(List<MdBlock> blocks) {
    for (final child in blocks) {
      _text(child, out);
    }
  }

  switch (block) {
    case MdParagraph(:final children) || MdHeading(:final children):
      out.add(plainOf(children));
    case MdCodeBlock(:final code):
      out.add(code.endsWith('\n') ? code.substring(0, code.length - 1) : code);
    case MdThematicBreak():
      break;
    case MdBlockQuote(:final children) || MdAlert(:final children):
      all(children);
    case MdList(:final items):
      for (final item in items) {
        all(item.children);
      }
    case MdTable(:final header, :final rows):
      out.add(header.map(plainOf).join('\t'));
      for (final row in rows) {
        out.add(row.map(plainOf).join('\t'));
      }
    case MdDefinitionList(:final items):
      for (final item in items) {
        out.add(plainOf(item.term));
        for (final definition in item.definitions) {
          all(definition);
        }
      }
    case MdFootnoteSection(:final entries):
      for (final entry in entries) {
        all(entry.children);
      }
    case MdMathBlock(:final lines):
      out.add(lines.join('\n'));
    case MdCustomBlock(:final children, :final raw):
      if (children.isEmpty) {
        out.add(raw);
      } else {
        all(children);
      }
  }
}
