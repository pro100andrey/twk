import 'package:twk/twk.dart';

import 'item.dart';
import 'search.dart';

/// One change of a [RichDocument]: [oldCount] items from [fromIndex] were
/// replaced by [newCount], giving it the version [version].
final class DocChange {
  /// The change that made [version].
  const DocChange(this.version, {this.fromIndex, this.oldCount, this.newCount});

  /// The version the document had after it.
  final int version;

  /// Where it was; null for a reset of the whole document, after which no
  /// index is what it was.
  final int? fromIndex;

  /// How many items it replaced.
  final int? oldCount;

  /// How many it put in their place.
  final int? newCount;

  @override
  String toString() => 'DocChange($version, $fromIndex, $oldCount, $newCount)';
}

/// The recent changes of a document, a ring of the last [capacity].
final class DocChangeLog {
  /// An empty log at version 0.
  DocChangeLog({this.capacity = 64})
    : assert(capacity > 0, 'the log keeps a change') {
    _ring = List<DocChange?>.filled(capacity, null);
  }

  /// How many changes it keeps.
  final int capacity;

  late final List<DocChange?> _ring;
  var _version = 0;

  /// The version after the last change.
  int get version => _version;

  /// Records the replacement of [oldCount] items at [fromIndex] by
  /// [newCount]; returns the new version.
  int record(int fromIndex, int oldCount, int newCount) =>
      _put(fromIndex, oldCount, newCount);

  /// Records a reset of the whole document; returns the new version.
  int reset() => _put(null, null, null);

  int _put(int? from, int? oldCount, int? newCount) {
    final v = ++_version;
    _ring[v % capacity] = DocChange(
      v,
      fromIndex: from,
      oldCount: oldCount,
      newCount: newCount,
    );
    return v;
  }

  /// The changes after the version [sinceVersion], oldest first; null when
  /// the log no longer holds all of them, or one is a reset.
  List<DocChange>? since(int sinceVersion) {
    if (sinceVersion > _version || _version - sinceVersion > capacity) {
      return null;
    }
    final out = <DocChange>[];
    for (var v = sinceVersion + 1; v <= _version; v++) {
      final change = _ring[v % capacity]!;
      if (change.fromIndex == null) {
        return null;
      }
      out.add(change);
    }
    return out;
  }
}

/// What a view shows: a sequence of items, each known by a key, built
/// only when they are in view.
abstract class RichDocument with ChangeNotifier {
  /// How many items it has.
  int get itemCount;

  /// A number that grows with each change.
  int get version;

  /// The changes since [sinceVersion], oldest first; null when they are
  /// not all kept or the document was reset: positions are then found
  /// again by key.
  List<DocChange>? changesSince(int sinceVersion);

  /// The key of the item [index].
  DocItemKey keyAt(int index);

  /// The index of the item known by [key], null when it has none.
  int? indexOfKey(DocItemKey key);

  /// A cheap estimate of the rows the item takes at [width] columns,
  /// without building its spans or widget.
  int estimateHeight(int index, int width);

  /// The one height that [estimateHeight] gives every one of the [count]
  /// items from [from] at [width] columns; null where they differ, or it is
  /// not known (the default). Answering lets the viewport hold a long run
  /// of such items, as a hundred thousand rows opening, without a number
  /// for each.
  int? estimateRun(int from, int count, int width) => null;

  /// The item [index], built: called only for those in view, and around.
  DocItem buildItem(int index, DocBuildContext ctx);

  /// Writes the text of the item [index] from [startOffset] to
  /// [endOffset] to [out], without building widgets or painters: of the
  /// pane [paneId], or with none of all the panes (see
  /// [TextDocItem.writeText]). Tabs are kept; a range past the text is
  /// cut to it.
  void writePlainText(
    int index,
    int startOffset,
    int endOffset,
    StringSink out, {
    int? paneId,
  });

  /// Writes the matches of [matcher] in the raw text of the item [index]
  /// to [out].
  void searchItem(int index, DocSearchMatcher matcher, MatchSink out);

  /// The widest row it knows of, null when it does not.
  int? get knownMaxWidth => null;
}

/// A [RichDocument] over a list of items it holds: for tests and for
/// documents small enough to be built whole.
class ListDocument extends RichDocument {
  /// A document of [items] (kept: this list is the document's own).
  ListDocument(List<DocItem> items, {int logCapacity = 64})
    : _items = items,
      _log = DocChangeLog(capacity: logCapacity);

  final List<DocItem> _items;
  final DocChangeLog _log;
  Map<DocItemKey, int>? _index;

  @override
  int get itemCount => _items.length;

  @override
  int get version => _log.version;

  @override
  List<DocChange>? changesSince(int sinceVersion) => _log.since(sinceVersion);

  @override
  DocItemKey keyAt(int index) => _items[index].key;

  @override
  int? indexOfKey(DocItemKey key) {
    final index = _index ??= {
      for (var i = 0; i < _items.length; i++) _items[i].key: i,
    };
    return index[key];
  }

  @override
  int estimateHeight(int index, int width) => _items[index].estimatedHeight;

  @override
  DocItem buildItem(int index, DocBuildContext ctx) => _items[index];

  @override
  void writePlainText(
    int index,
    int startOffset,
    int endOffset,
    StringSink out, {
    int? paneId,
  }) => _items[index].writePlainText(
    startOffset,
    endOffset,
    out,
    paneId: paneId,
  );

  @override
  void searchItem(int index, DocSearchMatcher matcher, MatchSink out) {
    final item = _items[index];
    if (item is TextDocItem) {
      for (final pane in item.panes) {
        matcher.scan(pane.rawText, index, pane.id, out);
      }
    }
  }

  /// Replaces [count] items from [index] by [items].
  void replaceRange(int index, int count, List<DocItem> items) {
    RangeError.checkValidRange(index, index + count, _items.length);
    _items.replaceRange(index, index + count, items);
    _changed(index, count, items.length);
  }

  /// Inserts [items] before [index].
  void insertAll(int index, List<DocItem> items) =>
      replaceRange(index, 0, items);

  /// Adds [item] at the end.
  void add(DocItem item) => replaceRange(_items.length, 0, [item]);

  /// Removes [count] items from [index].
  void removeRange(int index, int count) =>
      replaceRange(index, count, const []);

  /// Replaces all the items by [items], as a reset: no position survives
  /// but by its key.
  void reset(List<DocItem> items) {
    _items
      ..clear()
      ..addAll(items);
    _index = null;
    _log.reset();
    notifyListeners();
  }

  void _changed(int index, int oldCount, int newCount) {
    _index = null;
    _log.record(index, oldCount, newCount);
    notifyListeners();
  }
}
