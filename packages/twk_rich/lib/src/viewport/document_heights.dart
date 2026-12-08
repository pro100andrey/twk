import '../document/document.dart';
import 'height_index.dart';

/// What [DocumentHeights.sync] did.
enum HeightSync {
  /// The document had not changed.
  same,

  /// The changes since the last sync were applied as splices, each told to
  /// the caller.
  edited,

  /// The document was reset, or the changes were not all kept: every
  /// height was estimated again.
  reset,
}

/// The adapter between a [RichDocument] and the [ItemHeightIndex] of its
/// rows: it turns the document's [DocChange]s into the index's splices and
/// its estimates into the index's.
final class DocumentHeights {
  /// Heights of [document]'s items at [width] columns.
  DocumentHeights(this.document, {required int width})
    : index = ItemHeightIndex(
        count: document.itemCount,
        estimateHeight: document.estimateHeight,
        estimateRun: document.estimateRun,
        width: width,
      ),
      _version = document.version;

  /// The document whose items it measures.
  final RichDocument document;

  /// The index: rows of each item.
  final ItemHeightIndex index;

  int _version;

  /// The document's version the index holds.
  int get version => _version;

  /// Brings the index to the document's version. The changes since the
  /// last sync are folded into one splice, which is told to [onSplice]
  /// first, with the index before it.
  HeightSync sync({
    void Function(int from, int oldCount, int newCount)? onSplice,
  }) {
    final now = document.version;
    if (now == _version) {
      return HeightSync.same;
    }
    final changes = document.changesSince(_version);
    _version = now;
    if (changes == null) {
      index.reset(document.itemCount);
      return HeightSync.reset;
    }
    // The changes are in the coordinates each left behind, but the items
    // are estimated from the document as it is now: they are folded into
    // the one range of it that all of them touched, so that every item
    // spliced in is estimated at its index in the document.
    var start = 0;
    var oldLen = 0;
    var newLen = 0;
    var first = true;
    for (final c in changes) {
      final f = c.fromIndex!;
      final o = c.oldCount!;
      final n = c.newCount!;
      if (first) {
        start = f;
        oldLen = o;
        newLen = n;
        first = false;
        continue;
      }
      final u0 = f < start ? f : start;
      final end = start + newLen;
      final u1 = f + o > end ? f + o : end;
      oldLen = (u1 - u0) - newLen + oldLen;
      newLen = (u1 - u0) + n - o;
      start = u0;
    }
    if (!first) {
      onSplice?.call(start, oldLen, newLen);
      index.splice(start, oldLen, newLen);
    }
    if (index.count != document.itemCount) {
      index.reset(document.itemCount);
      return HeightSync.reset;
    }
    return HeightSync.edited;
  }
}
