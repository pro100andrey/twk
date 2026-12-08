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
