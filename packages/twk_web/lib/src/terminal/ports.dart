/// What the widget needs of its host, as interfaces: layers 4 and 5 give the
/// browser's adapters, the tests give fakes. A port is taken through a
/// constructor, never found in a global.
///
/// The time port is `Clock` of `package:twk_core/twk_core.dart`.
library;

import 'model/image_settings.dart';
import 'model/resolved_font.dart';
import 'model/screen_view.dart';
import 'model/theme.dart';

/// Draws the rows of a [ScreenView] that changed.
///
/// One port, two adapters (WebGL2 and Canvas 2D): both read the same view
/// model, so what is drawn is tested once against it.
abstract interface class CellRenderer {
  /// Sets the font and with it the cell grid's geometry
  /// ([ResolvedFont.metrics]), and the grid's size; every row is drawn
  /// again.
  void resize(ResolvedFont font, int columns, int rows);

  /// Sets the colors the frame is drawn with.
  void setTheme(TerminalTheme theme);

  /// Draws the rows [ScreenView.changedRows] names (all of them where
  /// [ScreenView.full]) and the cursor as [state] says, dropping what it
  /// keeps by a glyph or style id when [ScreenView.generation] changed since
  /// its last call.
  ///
  /// A host that only blinks or changes focus (no [ScreenView.update]
  /// between) calls it again with the new [state]: no row is redrawn then,
  /// only what the state changes.
  void draw(ScreenView view, [FrameState state = const FrameState()]);

  /// What the renderer draws the emulator's images with: set a decoder and
  /// [ScreenView.images] are drawn with the text, in z order, as the
  /// browser's decoder makes them ready (and `onReady` says so, for the host
  /// to draw another frame). With none set no image is drawn and a frame
  /// pays nothing for them.
  ImageSettings get imageSettings;

  /// Whether a cell of the last frame blinks, so that the host keeps a
  /// timer for the phases of [FrameState] only while there is one.
  bool get hasBlinkingCells;

  /// Releases what the renderer holds.
  void dispose();
}

/// What a frame shows besides the cells: the phases of blinking and whether
/// the terminal has the focus (an unfocused cursor is a hollow block).
final class FrameState {
  /// A state of the given phases.
  const FrameState({
    this.focused = true,
    this.textBlinkOn = true,
    this.cursorBlinkOn = true,
  });

  /// Whether the terminal has the focus.
  final bool focused;

  /// Whether blinking text is shown in this phase.
  final bool textBlinkOn;

  /// Whether a blinking cursor is shown in this phase.
  final bool cursorBlinkOn;
}

/// The system clipboard.
abstract interface class Clipboard {
  /// Puts [text] on the clipboard.
  Future<void> write(String text);

  /// The clipboard's text, empty where there is none or it is not allowed.
  Future<String> read();
}
