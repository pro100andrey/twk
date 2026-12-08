/// The footnotes of a document, numbered by the order of their first
/// references: [numberFootnotes].
library;

import 'dart:collection' show ListQueue;

import 'nodes.dart';
import 'streamed.dart';

/// The section of the footnotes that [blocks] refer to, in the order of
/// their first reference, null where none is; [definitions] has the
/// definitions by [normalizeLabel] of their label.
///
/// A reference in the body of a footnote counts after those of the blocks,
/// and after the footnotes numbered before it. A label without a definition
/// is not numbered, and stays the text of its reference.
///
/// Worked by a queue of the labels met and a map of the labels numbered:
/// a definition is looked into once, however many references name it, and
/// is never expanded where it is met, so that `[^a]: [^b] [^b]`, a cycle or
/// a long chain costs what the references and the definitions are, and no
/// stack.
MdFootnoteSection? numberFootnotes(
  List<MdBlock> blocks,
  Map<String, MdFootnoteDefinition> definitions,
) {
  if (definitions.isEmpty) {
    return null;
  }
  final queue = ListQueue<String>();
  void met(String label) {
    footnoteSteps++;
    queue.add(normalizeLabel(label));
  }

  _refsInBlocks(blocks, met);
  final numbered = <String, int>{};
  final entries = <MdFootnoteEntry>[];
  while (queue.isNotEmpty) {
    final key = queue.removeFirst();
    footnoteSteps++;
    if (numbered.containsKey(key)) {
      continue;
    }
    final definition = definitions[key];
    if (definition == null) {
      continue;
    }
    final number = numbered[key] = entries.length + 1;
    entries.add(MdFootnoteEntry(definition.label, number, definition.children));
    _refsInBlocks(definition.children, met);
  }
  return entries.isEmpty ? null : MdFootnoteSection(entries);
}

void _refsInBlocks(List<MdBlock> blocks, void Function(String) met) {
  for (final block in blocks) {
    footnoteSteps++;
    switch (block) {
      case MdParagraph(:final children) || MdHeading(:final children):
        _refsInInlines(children, met);
      case MdBlockQuote(:final children) ||
          MdAlert(:final children) ||
          MdCustomBlock(:final children):
        _refsInBlocks(children, met);
      case MdList(:final items):
        for (final item in items) {
          _refsInBlocks(item.children, met);
        }
      case MdTable(:final header, :final rows):
        for (final cell in header) {
          _refsInInlines(cell, met);
        }
        for (final row in rows) {
          for (final cell in row) {
            _refsInInlines(cell, met);
          }
        }
      case MdDefinitionList(:final items):
        for (final item in items) {
          _refsInInlines(item.term, met);
          for (final definition in item.definitions) {
            _refsInBlocks(definition, met);
          }
        }
      case MdCodeBlock() ||
          MdThematicBreak() ||
          MdMathBlock() ||
          MdFootnoteSection():
        break;
    }
  }
}

void _refsInInlines(List<MdInline> inlines, void Function(String) met) {
  for (final inline in inlines) {
    footnoteSteps++;
    switch (inline) {
      case MdFootnoteRef(:final label):
        met(label);
      case MdEmphasis(:final children) ||
          MdStrong(:final children) ||
          MdStrikethrough(:final children) ||
          MdLink(:final children) ||
          MdImage(:final children) ||
          MdReference(:final children) ||
          MdCustomInline(:final children):
        _refsInInlines(children, met);
      case MdText() ||
          MdCode() ||
          MdSoftBreak() ||
          MdHardBreak() ||
          MdMathInline():
        break;
    }
  }
}

/// The numbers of the footnotes of a document whose [blocks] end with its
/// [MdFootnoteSection], by [normalizeLabel] of their labels; null for a
/// document with no section, which has none numbered: one still streaming
/// in, or one that refers to no footnote it defines.
Map<String, int>? footnoteNumbersOf(List<MdBlock> blocks) {
  if (blocks.isEmpty || blocks.last is! MdFootnoteSection) {
    return null;
  }
  return {
    for (final entry in (blocks.last as MdFootnoteSection).entries)
      normalizeLabel(entry.label): entry.number,
  };
}
