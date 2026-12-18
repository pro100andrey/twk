/// What the widget needs of its host, as interfaces: layers 4 and 5 give the
/// browser's adapters, the tests give fakes. A port is taken through a
/// constructor, never found in a global.
///
/// The time port is `Clock` of `package:twk_core/twk_core.dart`.
library;

import 'model/metrics.dart';
import 'model/screen_view.dart';
import 'model/theme.dart';

/// Draws the rows of a [ScreenView] that changed.
///
/// One port, two adapters (WebGL2 and Canvas 2D): both read the same view
/// model, so what is drawn is tested once against it.
abstract interface class CellRenderer {
  /// Sets the cell grid's geometry; every row is drawn again.
  void resize(Metrics metrics, int columns, int rows);

  /// Sets the colors the frame is drawn with.
  void setTheme(TerminalTheme theme);

  /// Draws the rows [ScreenView.changedRows] names (all of them where
  /// [ScreenView.full]) and the cursor, dropping what it keeps by a glyph
  /// or style id when [ScreenView.generation] changed since its last call.
  void draw(ScreenView view);

  /// Releases what the renderer holds.
  void dispose();
}

/// The system clipboard.
abstract interface class Clipboard {
  /// Puts [text] on the clipboard.
  Future<void> write(String text);

  /// The clipboard's text, empty where there is none or it is not allowed.
  Future<String> read();
}
