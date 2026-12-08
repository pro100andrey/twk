/// Where a [Highlighter] keeps the state its lexing is in at checkpoints:
/// [CheckpointStore].
///
/// @docImport '../highlight/highlighter.dart';
/// @docImport '../highlight/state_table.dart';
/// @docImport 'editable_source_document.dart';
library;

/// An edit of lines: [inserted] lines in place of those from [start] up to
/// [end] of the text before, and what the edit did to the checkpoints that
/// were ([CheckpointStore.edited]).
final class LineEdit {
  /// The edit of the lines from [start] up to [end], replaced by [inserted]
  /// lines. A [CheckpointStore] that is told by the text which of its
  /// checkpoints the edit rebuilt gets [leaf], where the checkpoints are
  /// the leaves of the text.
  const LineEdit(
    this.start,
    this.end,
    this.inserted, {
    this.leaf = const LeafSplice.none(),
  });

  /// The first line replaced.
  final int start;

  /// The line after the last one replaced, in the text before the edit.
  final int end;

  /// How many lines took their place.
  final int inserted;

  /// What the edit did to the leaves of the text, where the text has them.
  final LeafSplice leaf;

  @override
  String toString() => 'LineEdit($start, $end, $inserted)';
}

/// The leaves of an [EditableSourceDocument] an edit replaced: [first] on,
/// [removed] leaves by [added].
final class LeafSplice {
  /// [removed] leaves from the one at index [first] replaced by [added].
  const LeafSplice(this.first, this.removed, this.added);

  /// No leaves: an edit of a text that has none.
  const LeafSplice.none() : first = 0, removed = 0, added = 0;

  /// The index of the first leaf replaced.
  final int first;

  /// How many leaves were replaced.
  final int removed;

  /// How many leaves took their place.
  final int added;
}

/// What an edit left of a [CheckpointStore]'s checkpoints.
final class CheckpointEdit {
  /// A result of [CheckpointStore.edited].
  const CheckpointEdit({
    required this.head,
    required this.barrier,
    required this.from,
    required this.moved,
  });

  /// How many checkpoints from the first are still those of the lines they
  /// start: the edit is after them.
  final int head;

  /// The index of the first checkpoint after the edit whose old state is
  /// still of the lines it starts, so that lexing which reaches it in the
  /// state it had has nothing more to change; the length of the store when
  /// there is none.
  final int barrier;

  /// The checkpoints that were at index [from] and after are now [moved]
  /// further on (negative: back).
  final int from;

  /// How far the checkpoints from [from] on moved.
  final int moved;
}

/// The states a [Highlighter] knows its lexing to be in at the start of
/// some lines, the checkpoints, numbered from 0 for the first line; a state
/// is a [StateId]'s number, negative for none.
///
/// What an edit keeps of them is what lets lexing stop where it meets a
/// state again: a checkpoint after the edit keeps the state it had, as a
/// hint, as long as it starts the lines it started.
///
/// There are two: [FlatCheckpoints], one every [Highlighter.checkpointInterval]
/// lines in an array, which an edit rebuilds from the first it moves, and
/// the leaves of an [EditableSourceDocument], which an edit replaces where
/// it is and shifts nothing.
abstract interface class CheckpointStore {
  /// How many checkpoints there are, at least one: the first, at line 0, in
  /// the root state.
  int get length;

  /// The line checkpoint [k] starts.
  int lineOf(int k);

  /// The last checkpoint that starts at or before [line].
  int indexOf(int line);

  /// The state of checkpoint [k], negative where none is known.
  int operator [](int k);

  /// Sets the state of checkpoint [k].
  void operator []=(int k, int state);

  /// Tells the store the text was edited by [edit], and what it kept.
  CheckpointEdit edited(LineEdit edit);

  /// Lets go of the store: its text keeps nothing for it any more.
  void release();
}

/// The checkpoints at every [interval]th line, in a list: an edit that does
/// not move the lines after it by whole intervals loses their states, the
/// others keep them to be met again.
final class FlatCheckpoints implements CheckpointStore {
  /// Checkpoints for a text of [lineCount] lines (read again on each edit),
  /// one every [interval] lines, none known but the first.
  FlatCheckpoints(this.interval, this.lineCount) {
    _states = List<int>.filled((lineCount() - 1) ~/ interval + 1, -1);
    _states[0] = 0;
  }

  /// The lines between two checkpoints.
  final int interval;

  /// How many lines the text has now.
  final int Function() lineCount;

  late List<int> _states;

  @override
  int get length => _states.length;

  @override
  int lineOf(int k) => k * interval;

  @override
  int indexOf(int line) => line ~/ interval;

  @override
  int operator [](int k) => _states[k];

  @override
  void operator []=(int k, int state) => _states[k] = state;

  @override
  CheckpointEdit edited(LineEdit edit) {
    final start = edit.start;
    final end = edit.end;
    final inserted = edit.inserted;
    final total = (lineCount() - 1) ~/ interval + 1;
    final before = _states.length;
    final head = <int>[before, total, start ~/ interval + 1].reduce(_least);
    // what an edit moves by whole checkpoints keeps its old states as the
    // ones lexing is to meet again; another shift leaves no use for them
    final delta = inserted - (end - start);
    final shift = delta % interval == 0 ? delta ~/ interval : null;
    final old = _states;
    final states = List<int>.filled(total, -1);
    for (var k = 0; k < head; k++) {
      states[k] = old[k];
    }
    var barrier = total;
    if (shift != null) {
      for (var k = head; k < total; k++) {
        final was = k - shift;
        if (was >= 0 &&
            was < before &&
            k * interval >= start + inserted &&
            was * interval >= end) {
          states[k] = old[was];
        }
      }
      barrier = _least(
        total,
        _most(head, (start + inserted + interval - 1) ~/ interval),
      );
    }
    _states = states;
    return CheckpointEdit(
      head: head,
      barrier: barrier,
      from: (end + interval - 1) ~/ interval,
      moved: shift ?? 0,
    );
  }

  @override
  void release() {}

  static int _least(int a, int b) => a < b ? a : b;
  static int _most(int a, int b) => a > b ? a : b;
}
