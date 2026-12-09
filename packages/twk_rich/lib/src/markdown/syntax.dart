/// What a Markdown parse reads beyond CommonMark: [MarkdownSyntax].
library;

import 'dart:typed_data';

import 'nodes.dart';

/// The extensions of Markdown that the parser has built in, which a
/// [MarkdownSyntax] switches on.
enum MdExtension {
  /// GFM tables. Always on in this version: the flag is listed for a
  /// syntax to say it, not yet read.
  tables,

  /// GFM task list items (`- [x]`). Always on in this version.
  taskLists,

  /// GFM `~~strikethrough~~`. Always on in this version.
  strikethrough,

  /// GFM links of URLs and addresses in the text. Always on in this
  /// version.
  autolinks,

  /// `[^label]` references and `[^label]: text` definitions.
  footnotes,

  /// GitHub alerts: a block quote that starts with `[!NOTE]`, `[!TIP]`,
  /// `[!IMPORTANT]`, `[!WARNING]` or `[!CAUTION]` is an [MdAlert].
  alerts,

  /// `Term` and `: definition` lists.
  definitionLists,

  /// `$inline$` mathematics, by the rules of Pandoc and GitHub (no space
  /// after the opener nor before the closer, no digit after the closer, so
  /// that `$5 and $10` is not a formula), and a block of `$$` alone on a
  /// line to `$$` alone on another. A formula is shown as its source, in the
  /// style of code, unless the view has a hook for it.
  math,
}

/// A block of a kind of its own that [MarkdownSyntax.blockExtensions] adds,
/// of lines: it opens on a line, takes the lines after it that
/// [continues] says belong to it, and is made into a block of the tree from
/// them ([build]), usually an [MdCustomBlock].
///
/// The parser looks at an extension only where a line's first character
/// (after at most three spaces) is one of its [triggers].
abstract base class MdBlockExtension {
  /// A block extension.
  const MdBlockExtension();

  /// The ASCII characters a line of the block may open with.
  String get triggers;

  /// Whether the block may interrupt a paragraph, which it does not by
  /// default: a line of one then is the paragraph's.
  bool get interruptsParagraph => false;

  /// Whether the line [line], which has [at] for its first character that
  /// is no space, opens the block.
  bool opens(String line, int at);

  /// Whether [line] goes on the block of [lines], those before it, the
  /// opening line first. A block ends at the first line that this says no
  /// to, which belongs to what follows.
  bool continues(List<String> lines, String line);

  /// The block of [lines], called again for each version of a block that is
  /// still open.
  MdBlock build(List<String> lines);
}

/// An inline of a kind of its own that [MarkdownSyntax.inlineExtensions]
/// adds.
///
/// The parser asks it only at a character of its [triggers]. A paragraph
/// parsed with an inline extension is parsed whole each time it grows: the
/// text kept from the last parse to continue from is not used, as what
/// [match] makes of a trigger may depend on text that comes after it.
abstract base class MdInlineExtension {
  /// An inline extension.
  const MdInlineExtension();

  /// The ASCII characters an inline of this kind may start with.
  String get triggers;

  /// What the text [text] has at [at], a trigger, as an inline that ends
  /// at `end`, exclusive; null where it has none, which leaves the character as
  /// text.
  ({int end, MdInline inline})? match(String text, int at);
}

/// What a parse reads: the built-in [extensions] and the block and inline
/// extensions of the app, compiled once.
///
/// Where no extension is given the parser takes no more steps than for
/// CommonMark with GFM: what an extension needs is looked up in two tables
/// of 128 bytes, by the first character of a line or of an inline, and a
/// byte that no extension registered is 0.
///
/// ```dart
/// const answer = '> [!NOTE]\n> Mind the gap.';
/// final stream = MarkdownStream(
///   answer,
///   SettlePolicy.block,
///   MarkdownSyntax.github,
/// );
/// ```
final class MarkdownSyntax {
  /// A syntax of [extensions], [blockExtensions] and [inlineExtensions].
  MarkdownSyntax({
    Set<MdExtension> extensions = const {},
    List<MdBlockExtension> blockExtensions = const [],
    List<MdInlineExtension> inlineExtensions = const [],
  }) : extensions = Set.unmodifiable(extensions),
       blockExtensions = List.unmodifiable(blockExtensions),
       inlineExtensions = List.unmodifiable(inlineExtensions),
       _flags = _maskOf(extensions),
       blockTriggers = _table([
         ...blockExtensions.map((e) => e.triggers),
         // a footnote definition opens on `[`
         if (extensions.contains(MdExtension.footnotes)) '[',
       ]),
       inlineTriggers = _table(inlineExtensions.map((e) => e.triggers));

  /// CommonMark with GFM, as the parser reads when it is given no syntax.
  static final gfm = MarkdownSyntax(
    extensions: const {
      MdExtension.tables,
      MdExtension.taskLists,
      MdExtension.strikethrough,
      MdExtension.autolinks,
    },
  );

  /// [gfm] and GitHub's alerts.
  static final github = MarkdownSyntax(
    extensions: const {
      MdExtension.tables,
      MdExtension.taskLists,
      MdExtension.strikethrough,
      MdExtension.autolinks,
      MdExtension.alerts,
    },
  );

  /// [github] and footnotes, definition lists and mathematics.
  static final extended = MarkdownSyntax(
    extensions: const {
      MdExtension.tables,
      MdExtension.taskLists,
      MdExtension.strikethrough,
      MdExtension.autolinks,
      MdExtension.alerts,
      MdExtension.footnotes,
      MdExtension.definitionLists,
      MdExtension.math,
    },
  );

  /// The built-in extensions that are on.
  final Set<MdExtension> extensions;

  /// The block extensions of the app, the first to open a line first.
  final List<MdBlockExtension> blockExtensions;

  /// The inline extensions of the app, the first to match first.
  final List<MdInlineExtension> inlineExtensions;

  final int _flags;

  /// Whether [extension] is on.
  bool has(MdExtension extension) => _flags & (1 << extension.index) != 0;

  /// Whether alerts are on, as a field the parser reads.
  bool get alerts => _flags & (1 << MdExtension.alerts.index) != 0;

  /// Whether footnotes are on, as a field the parser reads.
  bool get footnotes => _flags & (1 << MdExtension.footnotes.index) != 0;

  /// Whether `$inline$` and `$$` block mathematics are on, as a field the
  /// parser reads.
  bool get math => _flags & (1 << MdExtension.math.index) != 0;

  /// Whether definition lists are on, as a field the parser reads.
  bool get definitionLists =>
      _flags & (1 << MdExtension.definitionLists.index) != 0;

  /// For each ASCII character, 0 where no block extension has it as a
  /// trigger, or null where none has any.
  final Uint8List? blockTriggers;

  /// As [blockTriggers], of the inline extensions.
  final Uint8List? inlineTriggers;

  /// The block extension that opens [line] at [at], null for none.
  MdBlockExtension? blockOpening(
    String line,
    int at, {
    required bool inParagraph,
  }) {
    for (final extension in blockExtensions) {
      if ((!inParagraph || extension.interruptsParagraph) &&
          extension.triggers.contains(line[at]) &&
          extension.opens(line, at)) {
        return extension;
      }
    }
    return null;
  }

  static int _maskOf(Set<MdExtension> extensions) {
    var mask = 0;
    for (final extension in extensions) {
      mask |= 1 << extension.index;
    }
    return mask;
  }

  static Uint8List? _table(Iterable<String> triggers) {
    Uint8List? table;
    for (final trigger in triggers) {
      for (final unit in trigger.codeUnits) {
        assert(unit < 128, 'a trigger that is not ASCII');
        (table ??= Uint8List(128))[unit] = 1;
      }
    }
    return table;
  }
}
