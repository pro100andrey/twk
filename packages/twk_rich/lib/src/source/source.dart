/// Source text as lines without holding them as strings: [SourceDocument],
/// and text edited in place: [EditableSourceDocument].
///
/// @docImport 'editable_source_document.dart';
/// @docImport 'source_document.dart';
library;

export 'checkpoints.dart'
    show CheckpointEdit, CheckpointStore, FlatCheckpoints, LeafSplice, LineEdit;
export 'editable_source_document.dart';
export 'line_source.dart';
export 'source_document.dart';
