/// Diffs shown unified or side by side, with a gutter of line numbers.
///
/// [diffLines] finds where two lists of lines differ, by git's histogram
/// algorithm and indent heuristic; [diffLists] where any two lists do, by
/// Myers' algorithm. A [Diff]
/// is read from a unified diff ([Diff.parse]) or found between two texts
/// ([Diff.between]): [FileDiff]s of [DiffHunk]s of [DiffLine]s.
/// [changedWords] finds the words a changed line changed. A [DiffDocument]
/// holds a diff of any size as an index over its patch or its two texts,
/// rows found by number ([DiffDocument.parse], [DiffDocument.between]).
/// [DiffView]
/// shows a diff in a [DiffLayout], its code highlighted, in the styles of
/// a [DiffTheme].
library;

import 'diff_index.dart';
import 'diff_theme.dart';
import 'diff_view.dart';
import 'histogram.dart';
import 'model.dart';
import 'myers.dart';
import 'words.dart';

export 'diff_index.dart' show DiffDocument, DiffLineRef, DiffRow, DiffRowKind;
export 'diff_theme.dart';
export 'diff_view.dart';
export 'histogram.dart' show DiffAlgorithm, diffLines;
export 'model.dart' show Diff, DiffHunk, DiffLine, DiffLineKind, FileDiff;
export 'myers.dart' show DiffChange, diffLists;
export 'words.dart';
