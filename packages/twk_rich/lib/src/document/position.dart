import 'package:twk_core/twk_core.dart';

import 'item.dart';
import 'rich_document.dart';

/// A place in a [RichDocument]: an offset of a pane of the item known by
/// [key]. It is ordered by [indexHint], then pane, then offset, the hint
/// being the item's index when the position was made or last [resolve]d.
final class DocPosition implements SelectionAnchor {
  /// The place before the code unit [offset] of the pane [paneId] of the
  /// item [key], which was at [indexHint].
  const DocPosition(this.key, this.indexHint, this.paneId, this.offset);

  /// The item.
  final DocItemKey key;

  /// Where the item was last seen.
  final int indexHint;

  /// The pane of the item.
  final int paneId;

  /// The offset (UTF-16) in the text of the pane.
  final int offset;

  /// This place after the document has changed.
  ///
  /// Its item is found by key; when it is gone, the place is that of the
  /// item nearest to where it was (the one now at its index, with
  /// [sinceVersion] the index the changes since carried it to; the last
  /// item, at its end, if there is none past it), at its start. The
  /// offset is moved to the start of the grapheme cluster it is in.
  /// Null for a document with no items.
  DocPosition? resolve(RichDocument doc, {int? sinceVersion}) {
    final count = doc.itemCount;
    if (count == 0) {
      return null;
    }
    var index = doc.indexOfKey(key);
    var at = offset;
    if (index == null) {
      var hint = indexHint;
      final changes = sinceVersion == null
          ? null
          : doc.changesSince(sinceVersion);
      if (changes != null) {
        for (final c in changes) {
          final from = c.fromIndex!;
          final removed = c.oldCount!;
          if (hint >= from + removed) {
            hint += c.newCount! - removed;
          } else if (hint >= from) {
            hint = from;
          }
        }
      }
      if (hint >= count) {
        index = count - 1;
        final text = StringBuffer();
        doc.writePlainText(index, 0, 1 << 30, text, paneId: paneId);
        at = text.length;
      } else {
        index = hint < 0 ? 0 : hint;
        at = 0;
      }
    }
    final text = StringBuffer();
    doc.writePlainText(index, 0, 1 << 30, text, paneId: paneId);
    return DocPosition(
      doc.keyAt(index),
      index,
      paneId,
      snapToCluster(text.toString(), at),
    );
  }

  /// [offset] of [text] moved to the start of the grapheme cluster it is
  /// in (an offset between two clusters stays), clamped to the text.
  static int snapToCluster(String text, int offset) {
    if (offset <= 0) {
      return 0;
    }
    if (offset >= text.length) {
      return text.length;
    }
    // nothing splits a cluster between two code units but a surrogate
    // pair, a mark or a joiner: plain text in between is a boundary
    final c = text.codeUnitAt(offset);
    final plain =
        c < 0x300 && (text.codeUnitAt(offset - 1) < 0x300) && c != 0x0A;
    if (plain && text.codeUnitAt(offset - 1) != 0x0D) {
      return offset;
    }
    for (final (start, end) in graphemeBoundaries(text)) {
      if (end > offset) {
        return start;
      }
    }
    return text.length;
  }

  @override
  int compareTo(SelectionAnchor other) {
    if (other is! DocPosition) {
      throw ArgumentError.value(other);
    }
    var c = indexHint.compareTo(other.indexHint);
    if (c == 0) {
      c = paneId.compareTo(other.paneId);
    }
    return c == 0 ? offset.compareTo(other.offset) : c;
  }

  @override
  bool operator ==(Object other) =>
      other is DocPosition &&
      other.key == key &&
      other.indexHint == indexHint &&
      other.paneId == paneId &&
      other.offset == offset;

  @override
  int get hashCode => Object.hash(key, indexHint, paneId, offset);

  @override
  String toString() => 'DocPosition($key@$indexHint, pane $paneId, $offset)';
}
