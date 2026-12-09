/// What a render object does to have the texts below it copied as the
/// cells of a row: [SelectionRow].
library;

import 'package:twk_core/twk_core.dart' show RenderObject;

/// A render object whose descendants' texts sit side by side as the cells
/// of a row: a `SelectionArea` copies the texts it selects in it joined by
/// a tab, as cells of a table are pasted into a sheet, where it joins
/// those under one another by line breaks.
///
/// Only texts under the same one are joined so; the texts of two such objects
/// are put on lines of their own, one after the other, however far apart.
mixin SelectionRow on RenderObject {}
