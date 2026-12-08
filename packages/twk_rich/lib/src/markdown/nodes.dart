/// The tree a Markdown document parses into: [MdBlock]s holding [MdInline]
/// content, all of them plain values.
library;

import '../highlight/highlight.dart' show Highlighter;
import 'streamed.dart';
import 'syntax.dart' show MdBlockExtension, MdInlineExtension;

/// A block of a Markdown document: [MdParagraph], [MdHeading],
/// [MdCodeBlock], [MdThematicBreak], [MdBlockQuote], [MdList] or [MdTable];
/// with a syntax that has them, [MdAlert], [MdDefinitionList],
/// [MdMathBlock], [MdFootnoteSection] and [MdCustomBlock].
///
/// Blocks are values: two are equal when they are of one kind and hold equal
/// content.
sealed class MdBlock {
  const MdBlock();
}

/// A paragraph.
final class MdParagraph extends MdBlock {
  /// A paragraph of [children].
  const MdParagraph(this.children);

  /// The inline content.
  final List<MdInline> children;

  @override
  bool operator ==(Object other) =>
      other is MdParagraph && _equalInlines(other.children, children);

  @override
  int get hashCode => Object.hash(MdParagraph, _hashInlines(children));

  @override
  String toString() => 'MdParagraph($children)';
}

/// A heading, of [level] 1 to 6.
final class MdHeading extends MdBlock {
  /// A heading of [level] showing [children].
  const MdHeading(this.level, this.children);

  /// 1 for the topmost heading to 6.
  final int level;

  /// The inline content.
  final List<MdInline> children;

  @override
  bool operator ==(Object other) =>
      other is MdHeading &&
      other.level == level &&
      _equal(other.children, children);

  @override
  int get hashCode => Object.hash(MdHeading, level, _hash(children));

  @override
  String toString() => 'MdHeading($level, $children)';
}

/// A block of code: fenced, with an info string, or indented.
final class MdCodeBlock extends MdBlock {
  /// A block of [code], indented unless [fenced], with [info] after its
  /// opening fence, none by default; [lineage] is what the block shares
  /// with its other versions in a stream, none for a block of its own.
  const MdCodeBlock(
    String code, {
    this.info = '',
    this.fenced = false,
    this.lineage,
  }) : _code = code,
       _lines = null,
       source = null,
       firstLine = 0,
       continued = false,
       _count = null;

  /// A block of the code of [lines], which a stream of Markdown makes of a
  /// block that is still open: [code] is joined when it is asked for.
  MdCodeBlock.streamed(CodeLines lines, {this.info = '', this.fenced = false})
    : _code = '',
      _lines = lines,
      lineage = lines.backing,
      source = null,
      firstLine = 0,
      continued = false,
      _count = null;

  /// The lines from [firstLine] on, [count] of them, of [source]: the lines
  /// of a block of code that went before, as a stream's
  /// `SettlePolicy.eagerLines` gives them, with the colors the lines have
  /// in the whole block, which the highlighter's state at each has.
  /// [continued] says the lines go on the lines of a block before them.
  MdCodeBlock.segment(
    Highlighter this.source,
    this.firstLine,
    int count, {
    this.info = '',
    this.fenced = true,
    this.continued = false,
  }) : _code = '',
       _lines = null,
       lineage = null,
       _count = count;

  /// What the versions of one block of a stream, as it is open and when it
  /// settles, have the same of, and no other block has: a view that keeps
  /// work of the block, such as the highlighting of its lines, finds the
  /// last version's again by it, and does the lines added since. Null for a
  /// block that is not a version of another; not part of what the block
  /// equals.
  final Object? lineage;

  final String _code;
  final CodeLines? _lines;

  /// The highlighter a block of lines of a block before it has its lines
  /// from, at [firstLine]; null for a block of its own code.
  final Highlighter? source;

  /// The line of [source] the first of the lines is.
  final int firstLine;

  /// Whether the lines go on those of a block before it, which an app that
  /// puts a blank row between blocks leaves out before them: they are a
  /// part of one block of code.
  final bool continued;

  final int? _count;

  /// The lines of code, each ending in a line feed.
  String get code {
    if (source case final source?) {
      return [
        for (var k = 0; k < _count!; k++) '${source.line(firstLine + k)}\n',
      ].join();
    }
    return _lines?.text ?? _code;
  }

  /// How many lines [code] has.
  int get lineCount {
    if (_count case final count?) {
      return count;
    }
    if (_lines case final lines?) {
      return lines.length;
    }
    var count = 0;
    for (var k = 0; k < _code.length; k++) {
      if (_code.codeUnitAt(k) == 0x0A) {
        count++;
      }
    }
    return _code.isNotEmpty && !_code.endsWith('\n') ? count + 1 : count;
  }

  /// How many of the first lines of [code] no text added later changes:
  /// all of them but a line that a stream's text after its last line ending
  /// may continue.
  int get finishedLineCount => _lines?.finished ?? lineCount;

  /// Whether the block is of a stream's that is not settled: its last line
  /// may be the start of one.
  bool get isStreamed => _lines != null;

  /// The lines of [code] from the [start]th on, each ending in a line feed:
  /// what a block of the same code, [start] lines long, has more where this
  /// is the same block later in a stream, without joining the lines of
  /// [code] to read them.
  Iterable<String> linesFrom(int start) {
    if (source case final source?) {
      return [
        for (var k = start; k < _count!; k++) '${source.line(firstLine + k)}\n',
      ];
    }
    if (_lines case final lines?) {
      return lines.linesFrom(start);
    }
    return _plainLines(start);
  }

  Iterable<String> _plainLines(int start) sync* {
    var line = 0;
    var from = 0;
    while (from < _code.length) {
      final at = _code.indexOf('\n', from);
      final end = at < 0 ? _code.length : at + 1;
      if (line++ >= start) {
        yield _code.substring(from, end);
      }
      from = end;
    }
  }

  /// The text after the opening fence; empty for indented code.
  final String info;

  /// Whether the code is fenced rather than indented.
  final bool fenced;

  /// The first word of [info]: the language of the code, by convention.
  String get language {
    for (var k = 0; k < info.length; k++) {
      final c = info.codeUnitAt(k);
      if (c == 0x20 || c == 0x09) {
        return info.substring(0, k);
      }
    }
    return info;
  }

  @override
  bool operator ==(Object other) {
    if (other is! MdCodeBlock ||
        other.info != info ||
        other.fenced != fenced ||
        other.continued != continued) {
      return false;
    }
    final mine = _lines;
    final theirs = other._lines;
    if (mine != null && theirs != null) {
      return mine.sameAs(theirs);
    }
    return other.code == code;
  }

  @override
  int get hashCode => Object.hash(MdCodeBlock, code, info, fenced);

  @override
  String toString() =>
      'MdCodeBlock(${_quote(code)}, info: ${_quote(info)}, fenced: $fenced)';
}

/// A thematic break: a line across.
final class MdThematicBreak extends MdBlock {
  /// A thematic break.
  const MdThematicBreak();

  @override
  bool operator ==(Object other) => other is MdThematicBreak;

  @override
  int get hashCode => (MdThematicBreak).hashCode;

  @override
  String toString() => 'MdThematicBreak()';
}

/// A block quote.
final class MdBlockQuote extends MdBlock {
  /// A block quote of [children].
  const MdBlockQuote(this.children);

  /// The blocks quoted.
  final List<MdBlock> children;

  @override
  bool operator ==(Object other) =>
      other is MdBlockQuote && _equal(other.children, children);

  @override
  int get hashCode => Object.hash(MdBlockQuote, _hash(children));

  @override
  String toString() => 'MdBlockQuote($children)';
}

/// The kinds of [MdAlert], GitHub's: `> [!NOTE]`, `[!TIP]`, `[!IMPORTANT]`,
/// `[!WARNING]` and `[!CAUTION]`.
enum MdAlertKind {
  /// Information a reader should take notice of.
  note,

  /// Advice for doing something better or easier.
  tip,

  /// What a reader needs to know to succeed.
  important,

  /// What needs the reader's attention, for risk.
  warning,

  /// A risk of negative consequences.
  caution,
}

/// An alert: a block quote that starts with a line `[!NOTE]` (or another
/// of the [MdAlertKind]s) and holds [children] after it.
final class MdAlert extends MdBlock {
  /// An alert of [kind] with [children], and a [title] of its own where it
  /// has one.
  const MdAlert(this.kind, this.children, {this.title});

  /// What kind of alert.
  final MdAlertKind kind;

  /// The blocks after the marker line.
  final List<MdBlock> children;

  /// A title that replaces the kind's name, or null.
  final String? title;

  @override
  bool operator ==(Object other) =>
      other is MdAlert &&
      other.kind == kind &&
      other.title == title &&
      _equal(other.children, children);

  @override
  int get hashCode => Object.hash(MdAlert, kind, title, _hash(children));

  @override
  String toString() =>
      'MdAlert($kind, $children'
      '${title == null ? '' : ', title: ${_quote(title!)}'})';
}

/// An item of an [MdDefinitionList]: a [term] and its [definitions], each
/// of blocks.
final class MdDefinitionItem {
  /// An item of [term] defined by [definitions].
  const MdDefinitionItem(this.term, this.definitions);

  /// The term.
  final List<MdInline> term;

  /// The definitions, one list of blocks for each.
  final List<List<MdBlock>> definitions;

  @override
  bool operator ==(Object other) =>
      other is MdDefinitionItem &&
      _equal(other.term, term) &&
      _equal(other.definitions, definitions);

  @override
  int get hashCode => Object.hash(_hash(term), _hash(definitions));

  @override
  String toString() => 'MdDefinitionItem($term, $definitions)';
}

/// A definition list: terms, each with what defines it.
final class MdDefinitionList extends MdBlock {
  /// A definition list of [items].
  const MdDefinitionList(this.items);

  /// The terms with their definitions.
  final List<MdDefinitionItem> items;

  @override
  bool operator ==(Object other) =>
      other is MdDefinitionList && _equal(other.items, items);

  @override
  int get hashCode => Object.hash(MdDefinitionList, _hash(items));

  @override
  String toString() => 'MdDefinitionList($items)';
}

/// Display mathematics, `$$ ... $$`, as the [lines] of LaTeX between the
/// delimiters.
final class MdMathBlock extends MdBlock {
  /// A math block of [lines].
  const MdMathBlock(this.lines);

  /// The lines of the formula.
  final List<String> lines;

  @override
  bool operator ==(Object other) =>
      other is MdMathBlock && _equal(other.lines, lines);

  @override
  int get hashCode => Object.hash(MdMathBlock, _hash(lines));

  @override
  String toString() => 'MdMathBlock($lines)';
}

/// A footnote of [label], numbered [number] by the order of the first
/// reference to it, with its [children].
final class MdFootnoteEntry {
  /// The footnote [label], shown as [number].
  const MdFootnoteEntry(this.label, this.number, this.children);

  /// The label of `[^label]`.
  final String label;

  /// Where the first reference to it puts it, from 1.
  final int number;

  /// The blocks of its definition.
  final List<MdBlock> children;

  @override
  bool operator ==(Object other) =>
      other is MdFootnoteEntry &&
      other.label == label &&
      other.number == number &&
      _equal(other.children, children);

  @override
  int get hashCode => Object.hash(label, number, _hash(children));

  @override
  String toString() => 'MdFootnoteEntry($label, $number, $children)';
}

/// The definition of a footnote as the text has it, kept out of the blocks
/// until the footnotes the references make are collected.
final class MdFootnoteDefinition {
  /// The definition of the footnote [label] of [children].
  const MdFootnoteDefinition(this.label, this.children);

  /// The label of `[^label]:`.
  final String label;

  /// The blocks of the definition.
  final List<MdBlock> children;

  @override
  bool operator ==(Object other) =>
      other is MdFootnoteDefinition &&
      other.label == label &&
      _equal(other.children, children);

  @override
  int get hashCode => Object.hash(label, _hash(children));

  @override
  String toString() => 'MdFootnoteDefinition($label, $children)';
}

/// The footnotes of a document, after its blocks.
final class MdFootnoteSection extends MdBlock {
  /// A section of [entries].
  const MdFootnoteSection(this.entries);

  /// The footnotes, in the order of their first references.
  final List<MdFootnoteEntry> entries;

  @override
  bool operator ==(Object other) =>
      other is MdFootnoteSection && _equal(other.entries, entries);

  @override
  int get hashCode => Object.hash(MdFootnoteSection, _hash(entries));

  @override
  String toString() => 'MdFootnoteSection($entries)';
}

/// A block of an [MdBlockExtension] that has no node of its own: its [kind],
/// whatever [data] the extension made of it, [children] blocks, and the
/// [raw] text of its lines.
final class MdCustomBlock extends MdBlock {
  /// A custom block of [kind].
  const MdCustomBlock(
    this.kind,
    this.data, {
    this.children = const [],
    this.raw = '',
  });

  /// What the extension calls it.
  final String kind;

  /// What the extension made of its text.
  final Object? data;

  /// Blocks inside it.
  final List<MdBlock> children;

  /// Its lines as they were written.
  final String raw;

  @override
  bool operator ==(Object other) =>
      other is MdCustomBlock &&
      other.kind == kind &&
      other.data == data &&
      other.raw == raw &&
      _equal(other.children, children);

  @override
  int get hashCode =>
      Object.hash(MdCustomBlock, kind, data, raw, _hash(children));

  @override
  String toString() => 'MdCustomBlock($kind, $data, $children, ${_quote(raw)})';
}

/// A list: a bullet list, or an ordered one when [start] is not null.
final class MdList extends MdBlock {
  /// A list of [items], bullet unless [start] is given, marked by
  /// [marker], `-` by default, and tight unless [tight] is false.
  const MdList(this.items, {this.start, this.marker = '-', this.tight = true});

  /// The items.
  final List<MdListItem> items;

  /// The number of the first item of an ordered list; null for a bullet
  /// list.
  final int? start;

  /// The bullet, `-`, `+` or `*`; for an ordered list the delimiter after
  /// each number, `.` or `)`.
  final String marker;

  /// Whether no blank line separates the items or the blocks within one: the
  /// paragraphs of a tight list are shown without space between them.
  final bool tight;

  /// Whether the items are numbered.
  bool get ordered => start != null;

  @override
  bool operator ==(Object other) =>
      other is MdList &&
      other.start == start &&
      other.marker == marker &&
      other.tight == tight &&
      _equal(other.items, items);

  @override
  int get hashCode => Object.hash(MdList, start, marker, tight, _hash(items));

  @override
  String toString() =>
      'MdList($items, start: $start, marker: $marker, tight: $tight)';
}

/// An item of an [MdList].
final class MdListItem {
  /// An item of [children], a task whose box is [checked] or not where
  /// that is given.
  const MdListItem(this.children, {this.checked});

  /// The blocks of the item.
  final List<MdBlock> children;

  /// Whether the box of a task list item is checked; null for an item that
  /// is not a task.
  final bool? checked;

  @override
  bool operator ==(Object other) =>
      other is MdListItem &&
      other.checked == checked &&
      _equal(other.children, children);

  @override
  int get hashCode => Object.hash(MdListItem, checked, _hash(children));

  @override
  String toString() =>
      'MdListItem($children${checked == null ? '' : ', checked: $checked'})';
}

/// How the cells of a column of an [MdTable] are aligned.
enum MdAlign {
  /// As the reader sees fit: no colon in the delimiter row.
  none,

  /// To the left: `:--`.
  left,

  /// Centered: `:-:`.
  center,

  /// To the right: `--:`.
  right,
}

/// A table: a header row, the alignment of each column and rows of cells.
final class MdTable extends MdBlock {
  /// A table of [header] and [rows], its columns aligned as [align] says:
  /// the header and each row with a cell per entry of [align].
  const MdTable(this.align, this.header, this.rows);

  /// The alignment of each column; one per column.
  final List<MdAlign> align;

  /// The inline content of each cell of the header row; one per column.
  final List<List<MdInline>> header;

  /// The rows below the header, each with the inline content of one cell per
  /// column.
  final List<List<List<MdInline>>> rows;

  @override
  bool operator ==(Object other) =>
      other is MdTable &&
      _equal(other.align, align) &&
      _equal(other.header, header) &&
      _equal(other.rows, rows);

  @override
  int get hashCode =>
      Object.hash(MdTable, _hash(align), _hash(header), _hash(rows));

  @override
  String toString() => 'MdTable($align, $header, $rows)';
}

/// Inline content: [MdText], [MdCode], [MdEmphasis], [MdStrong],
/// [MdStrikethrough], [MdLink], [MdImage], [MdReference], [MdSoftBreak] or
/// [MdHardBreak]; with a syntax that has them, [MdFootnoteRef],
/// [MdMathInline] and [MdCustomInline].
///
/// Inline nodes are values, as blocks are.
sealed class MdInline {
  const MdInline();
}

/// Text, with backslash escapes and character references resolved.
final class MdText extends MdInline {
  /// [text] as it is shown.
  const MdText(this.text);

  /// The text.
  final String text;

  @override
  bool operator ==(Object other) => other is MdText && other.text == text;

  @override
  int get hashCode => Object.hash(MdText, text);

  @override
  String toString() => 'MdText(${_quote(text)})';
}

/// A code span.
final class MdCode extends MdInline {
  /// A code span of [code].
  const MdCode(this.code);

  /// The code, line endings turned to spaces.
  final String code;

  @override
  bool operator ==(Object other) => other is MdCode && other.code == code;

  @override
  int get hashCode => Object.hash(MdCode, code);

  @override
  String toString() => 'MdCode(${_quote(code)})';
}

/// Emphasis: `*this*` or `_this_`.
final class MdEmphasis extends MdInline {
  /// [children] emphasized.
  const MdEmphasis(this.children);

  /// The content emphasized.
  final List<MdInline> children;

  @override
  bool operator ==(Object other) =>
      other is MdEmphasis && _equal(other.children, children);

  @override
  int get hashCode => Object.hash(MdEmphasis, _hash(children));

  @override
  String toString() => 'MdEmphasis($children)';
}

/// Strong emphasis: `**this**` or `__this__`.
final class MdStrong extends MdInline {
  /// [children] strongly emphasized.
  const MdStrong(this.children);

  /// The content emphasized.
  final List<MdInline> children;

  @override
  bool operator ==(Object other) =>
      other is MdStrong && _equal(other.children, children);

  @override
  int get hashCode => Object.hash(MdStrong, _hash(children));

  @override
  String toString() => 'MdStrong($children)';
}

/// Struck through text: `~~this~~` or `~this~`.
final class MdStrikethrough extends MdInline {
  /// [children] struck through.
  const MdStrikethrough(this.children);

  /// The content struck through.
  final List<MdInline> children;

  @override
  bool operator ==(Object other) =>
      other is MdStrikethrough && _equal(other.children, children);

  @override
  int get hashCode => Object.hash(MdStrikethrough, _hash(children));

  @override
  String toString() => 'MdStrikethrough($children)';
}

/// A reference to a footnote, `[^label]`.
final class MdFootnoteRef extends MdInline {
  /// A reference to the footnote [label].
  const MdFootnoteRef(this.label);

  /// The label.
  final String label;

  @override
  bool operator ==(Object other) =>
      other is MdFootnoteRef && other.label == label;

  @override
  int get hashCode => Object.hash(MdFootnoteRef, label);

  @override
  String toString() => 'MdFootnoteRef(${_quote(label)})';
}

/// Mathematics in a line, `$latex$`.
final class MdMathInline extends MdInline {
  /// A formula of [latex].
  const MdMathInline(this.latex);

  /// The LaTeX between the dollar signs.
  final String latex;

  @override
  bool operator ==(Object other) =>
      other is MdMathInline && other.latex == latex;

  @override
  int get hashCode => Object.hash(MdMathInline, latex);

  @override
  String toString() => 'MdMathInline(${_quote(latex)})';
}

/// An inline of an [MdInlineExtension]: its [kind], [data], [children] and
/// the [raw] text it was made of.
final class MdCustomInline extends MdInline {
  /// A custom inline of [kind].
  const MdCustomInline(
    this.kind,
    this.data, {
    this.children = const [],
    this.raw = '',
  });

  /// What the extension calls it.
  final String kind;

  /// What the extension made of it.
  final Object? data;

  /// Inlines inside it.
  final List<MdInline> children;

  /// The text it was written as.
  final String raw;

  @override
  bool operator ==(Object other) =>
      other is MdCustomInline &&
      other.kind == kind &&
      other.data == data &&
      other.raw == raw &&
      _equal(other.children, children);

  @override
  int get hashCode =>
      Object.hash(MdCustomInline, kind, data, raw, _hash(children));

  @override
  String toString() =>
      'MdCustomInline($kind, $data, $children, ${_quote(raw)})';
}

/// A link: `[text](destination "title")`, an autolink `<destination>` or a
/// URL or email address in the text.
final class MdLink extends MdInline {
  /// A link to [destination] showing [children], with [title] or none.
  const MdLink(this.destination, this.children, {this.title});

  /// Where the link leads, with escapes and references resolved; `mailto:`
  /// before an email address and `http://` before a `www.` address.
  final String destination;

  /// The link text.
  final List<MdInline> children;

  /// The title; null when the link has none.
  final String? title;

  @override
  bool operator ==(Object other) =>
      other is MdLink &&
      other.destination == destination &&
      other.title == title &&
      _equal(other.children, children);

  @override
  int get hashCode => Object.hash(MdLink, destination, title, _hash(children));

  @override
  String toString() =>
      'MdLink(${_quote(destination)}, $children'
      '${title == null ? '' : ', title: ${_quote(title!)}'})';
}

/// An image, `![description](source "title")`, which a terminal shows as
/// its [alt] text.
final class MdImage extends MdInline {
  /// An image at [source] described by [children], with [title] or none.
  const MdImage(this.source, this.children, {this.title});

  /// The location of the image.
  final String source;

  /// The description.
  final List<MdInline> children;

  /// The title; null when the image has none.
  final String? title;

  /// The description as plain text, line breaks as line feeds.
  String get alt => plainOf(children);

  @override
  bool operator ==(Object other) =>
      other is MdImage &&
      other.source == source &&
      other.title == title &&
      _equal(other.children, children);

  @override
  int get hashCode => Object.hash(MdImage, source, title, _hash(children));

  @override
  String toString() =>
      'MdImage(${_quote(source)}, $children'
      '${title == null ? '' : ', title: ${_quote(title!)}'})';
}

/// How an [MdReference] is written.
enum MdReferenceKind {
  /// `[text][label]`.
  full,

  /// `[label][]`: the label is the text.
  collapsed,

  /// `[label]`: the label is the text.
  shortcut,
}

/// A reference link, `[text][label]`, `[label][]` or `[label]`, or, with a
/// `!` before it, a reference image.
///
/// Which it is depends on the link reference definitions of the whole
/// document, which may come after it: where one defines a label that
/// matches [label] (by [normalizeLabel]) the reference is a link or image to
/// its destination, and where none does it is its literal text, such as
/// `[label]`. A link reference within a link is its literal text, as links
/// do not nest.
final class MdReference extends MdInline {
  /// A reference to [label] showing [children], written as [kind] says,
  /// a full reference by default, an image where [image].
  const MdReference(
    this.label,
    this.children, {
    this.kind = MdReferenceKind.full,
    this.image = false,
  });

  /// The label as written between its brackets.
  final String label;

  /// The link text, or the description of an image.
  final List<MdInline> children;

  /// How the reference is written.
  final MdReferenceKind kind;

  /// Whether a `!` makes it an image.
  final bool image;

  @override
  bool operator ==(Object other) =>
      other is MdReference &&
      other.label == label &&
      other.kind == kind &&
      other.image == image &&
      _equal(other.children, children);

  @override
  int get hashCode =>
      Object.hash(MdReference, label, kind, image, _hash(children));

  @override
  String toString() =>
      'MdReference(${_quote(label)}, $children, kind: ${kind.name}, '
      'image: $image)';
}

/// A link reference definition, `[label]: destination "title"`: where the
/// [MdReference]s whose label matches [label] lead.
final class MdDefinition {
  /// A definition of [label] leading to [destination], with [title] or
  /// none.
  const MdDefinition(this.label, this.destination, {this.title});

  /// The label as written between its brackets.
  final String label;

  /// Where the references lead, with escapes and character references
  /// resolved.
  final String destination;

  /// The title; null when the definition has none.
  final String? title;

  @override
  bool operator ==(Object other) =>
      other is MdDefinition &&
      other.label == label &&
      other.destination == destination &&
      other.title == title;

  @override
  int get hashCode => Object.hash(MdDefinition, label, destination, title);

  @override
  String toString() =>
      'MdDefinition(${_quote(label)}, ${_quote(destination)}'
      '${title == null ? '' : ', title: ${_quote(title!)}'})';
}

/// The key of the link label [label] among link reference definitions:
/// case-folded, without whitespace at either end and with each run of
/// spaces, tabs and line endings within it one space. Two labels match
/// when their keys are equal.
String normalizeLabel(String label) {
  for (var k = 0; k < label.length; k++) {
    if (label.codeUnitAt(k) >= 0x80) {
      return _normalizeLabelUnicode(label);
    }
  }
  // text in ASCII is made in one pass, and is the label itself where it
  // is as it would be made
  var start = 0;
  var end = label.length;
  bool blank(int c) => (c >= 0x09 && c <= 0x0D) || c == 0x20;
  bool space(int c) => c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D;
  while (start < end && blank(label.codeUnitAt(start))) {
    start++;
  }
  while (end > start && blank(label.codeUnitAt(end - 1))) {
    end--;
  }
  var changes = start > 0 || end < label.length;
  var spaced = false;
  for (var k = start; k < end && !changes; k++) {
    final c = label.codeUnitAt(k);
    final isSpace = space(c);
    changes = (c >= 0x61 && c <= 0x7A) || (isSpace && (c != 0x20 || spaced));
    spaced = isSpace;
  }
  if (!changes) {
    return label;
  }
  final out = StringBuffer();
  spaced = false;
  for (var k = start; k < end; k++) {
    final c = label.codeUnitAt(k);
    if (space(c)) {
      if (!spaced) {
        out.writeCharCode(0x20);
      }
      spaced = true;
    } else {
      spaced = false;
      out.writeCharCode(c >= 0x61 && c <= 0x7A ? c - 0x20 : c);
    }
  }
  return out.toString();
}

String _normalizeLabelUnicode(String label) => label
    .trim()
    .replaceAll(_labelSpace, ' ')
    .toLowerCase()
    .replaceAll('ß', 'ss')
    .toUpperCase();

final _labelSpace = RegExp('[ \t\r\n]+');

/// A line ending within a paragraph, shown as a space or a line ending.
final class MdSoftBreak extends MdInline {
  /// A line ending within a paragraph.
  const MdSoftBreak();

  @override
  bool operator ==(Object other) => other is MdSoftBreak;

  @override
  int get hashCode => (MdSoftBreak).hashCode;

  @override
  String toString() => 'MdSoftBreak()';
}

/// A hard line break: two spaces or a backslash before a line ending.
final class MdHardBreak extends MdInline {
  /// A hard line break.
  const MdHardBreak();

  @override
  bool operator ==(Object other) => other is MdHardBreak;

  @override
  int get hashCode => (MdHardBreak).hashCode;

  @override
  String toString() => 'MdHardBreak()';
}

/// The characters [inlines] show, without their styles, line breaks as line
/// feeds.
String plainOf(List<MdInline> inlines) {
  final out = StringBuffer();
  void add(List<MdInline> inlines) {
    for (final inline in inlines) {
      switch (inline) {
        case MdText(:final text):
          out.write(text);
        case MdCode(:final code):
          out.write(code);
        case MdFootnoteRef(:final label):
          out.write('[^$label]');
        case MdMathInline(:final latex):
          out.write(latex);
        case MdSoftBreak() || MdHardBreak():
          out.write('\n');
        case MdEmphasis(:final children) ||
            MdStrong(:final children) ||
            MdStrikethrough(:final children) ||
            MdLink(:final children) ||
            MdImage(:final children) ||
            MdReference(:final children) ||
            MdCustomInline(:final children):
          add(children);
      }
    }
  }

  add(inlines);
  return out.toString();
}

/// Whether [a] and [b] hold equal elements, lists compared element by
/// element.
bool _equal(List<Object?> a, List<Object?> b) {
  if (identical(a, b)) {
    return true;
  }
  if (a.length != b.length) {
    return false;
  }
  var k = 0;
  // two lists of one stream share the elements before the shorter's own
  if (a is SharedList<Object?> &&
      b is SharedList<Object?> &&
      identical(a.backing, b.backing) &&
      a.from == b.from) {
    k = a.shared < b.shared ? a.shared : b.shared;
  }
  for (; k < a.length; k++) {
    comparedElements++;
    final x = a[k];
    final y = b[k];
    if (x is List<Object?> && y is List<Object?>) {
      if (!_equal(x, y)) {
        return false;
      }
    } else if (x != y) {
      return false;
    }
  }
  return true;
}

/// Whether the inlines [a] and [b] are equal, a run of [MdText]s read as
/// the one text it makes: a paragraph streamed in keeps its text in a few
/// nodes (`_join`) where the whole of it parses to one. Costs the text
/// that differs, the nodes the two have in common skipped.
bool _equalInlines(List<MdInline> a, List<MdInline> b) {
  if (identical(a, b)) {
    return true;
  }
  if (a.length == b.length) {
    var k = 0;
    for (; k < a.length; k++) {
      comparedElements++;
      if (a[k] != b[k]) {
        break;
      }
    }
    if (k == a.length) {
      return true;
    }
    // the same nodes up to one that is not, not two texts: it is not
    if (a[k] is! MdText || b[k] is! MdText) {
      return false;
    }
  }
  return _equalRuns(a, b);
}

/// [_equalInlines] where the texts of the two may be cut at other places.
bool _equalRuns(List<MdInline> a, List<MdInline> b) {
  var i = 0;
  var j = 0;
  // where in the text of a[i] and b[j] the comparison is
  var ia = 0;
  var ib = 0;
  while (i < a.length && j < b.length) {
    final x = a[i];
    final y = b[j];
    if (x is MdText && y is MdText) {
      if (ia == 0 && ib == 0 && identical(x, y)) {
        i++;
        j++;
        continue;
      }
      final tx = x.text;
      final ty = y.text;
      final n = tx.length - ia < ty.length - ib
          ? tx.length - ia
          : ty.length - ib;
      for (var k = 0; k < n; k++) {
        if (tx.codeUnitAt(ia + k) != ty.codeUnitAt(ib + k)) {
          return false;
        }
      }
      ia += n;
      ib += n;
      if (ia == tx.length) {
        i++;
        ia = 0;
      }
      if (ib == ty.length) {
        j++;
        ib = 0;
      }
    } else if (x is MdText || y is MdText || ia != 0 || ib != 0) {
      return false;
    } else if (x != y) {
      return false;
    } else {
      i++;
      j++;
    }
  }
  return i == a.length && j == b.length && ia == 0 && ib == 0;
}

/// A hash of [list] that is the same for the inlines [_equalInlines] holds
/// equal.
int _hashInlines(List<MdInline> list) {
  final parts = <Object?>[];
  var text = 0;
  var inRun = false;
  for (final x in list) {
    if (x is MdText) {
      for (var k = 0; k < x.text.length; k++) {
        text = 0x1fffffff & (text * 31 + x.text.codeUnitAt(k));
      }
      inRun = true;
    } else {
      if (inRun) {
        parts.add(text);
        text = 0;
        inRun = false;
      }
      parts.add(x);
    }
  }
  if (inRun) {
    parts.add(text);
  }
  return Object.hashAll(parts);
}

int _hash(List<Object?> list) => Object.hashAll([
  for (final x in list)
    if (x is List<Object?>) _hash(x) else x,
]);

String _quote(String text) {
  final escaped = text
      .replaceAll(r'\', r'\\')
      .replaceAll('\n', r'\n')
      .replaceAll("'", r"\'");
  return "'$escaped'";
}
