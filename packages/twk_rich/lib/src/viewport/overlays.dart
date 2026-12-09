import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart';

import '../document/document.dart';

/// The priorities of the layers the viewport lays over a pane's text, the
/// lowest first ([TextStyleOverlay.priority]): the row highlight of
/// `RichDocumentController.setItemHighlights` under the search matches,
/// the current match, and the selection over all.
abstract final class OverlayLayer {
  /// A highlighted item.
  static const itemHighlight = 10;

  /// Every search match.
  static const searchMatches = 20;

  /// The match the search is at.
  static const currentMatch = 30;

  /// The selection.
  static const selection = 40;
}

/// What lays styles over the text of a viewport's panes besides the item
/// highlight: the search and the selection, which give the ranges of the
/// pane they hold, as offsets into its `rawText`.
abstract interface class PaneOverlaySource implements Listenable {
  /// The overlays of [pane], a pane of the item [item] at [index], in the
  /// priorities of [OverlayLayer]; empty for none. Called for each pane
  /// painted, each frame: a source returns the list it holds when nothing
  /// changed, so that a frame that changes nothing makes nothing. After
  /// the ranges change it tells the viewport with
  /// `RenderRichViewport.markOverlaysChanged`.
  List<TextStyleOverlay> overlaysFor(int index, TextDocItem item, DocPane pane);
}
