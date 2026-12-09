/// The window a rich view shows a `RichDocument` through: `RichViewport`,
/// its render object, `RenderRichViewport`, over the ports that keep the
/// rows of the items (`ItemHeightIndex`) and the painters of their text
/// (`PainterPool`), and the `RichDocumentController` that scrolls it and
/// reads its selection. The selection (`ViewportSelectionPort`) and what a
/// screen reader reads of it (`ViewportSemanticsPort`) are ports of the
/// render object, kept inside the package.
library;

export 'document_search.dart' show SearchProblem;
export 'overlays.dart';
export 'painter_pool.dart' show PainterPool;
export 'render_rich_viewport.dart' show RenderRichViewport, RichScrollMode;
export 'rich_document_controller.dart';
export 'rich_viewport.dart';
