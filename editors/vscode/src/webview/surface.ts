/// <reference lib="dom" />
// The terminal the webview's pages talk to: a port, so that the page's
// shell (main.ts: the messages, the player's bar, the pick mode, the theme
// that follows VS Code's) and the trace viewer (trace.ts) know no emulator.
// Its adapter today is XtermSurface (xterm_surface.ts: xterm.js with the
// emulation of answers.ts and the keyboard of core/kitty_keyboard.ts); the
// twk widget is to be the other (DESIGN.md, 2i.1). Types only, and what a
// page needs of a terminal, nothing more.
import type { Answers } from '../core/capabilities.js';
import type { TerminalRequest } from '../core/emulation.js';
import type { ScreenCells } from '../core/screen_file.js';
import type { ReplayTerminal } from './trace_replay.js';
import type { ColorScheme, TerminalTheme } from './theme.js';

/** Where the screen is and what its cells are: pixels of the page, from the top left of its viewport. */
export interface CellGeometry {
  readonly left: number;
  readonly top: number;
  readonly width: number;
  readonly height: number;
  readonly columns: number;
  readonly lines: number;
}

/** What the screen shows, as the extension's `snapshot` message carries it. */
export interface ScreenSnapshot {
  readonly buffer: 'normal' | 'alternate';
  /** The rows shown, trailing blanks cut. */
  readonly rows: readonly string[];
  /** Per row, `#` for a cell with a background of its own, a blank otherwise, trailing blanks cut. */
  readonly backgrounds: readonly string[];
  /** The row of the screen shown the cursor is on; off the screen when scrolled back (below it, or negative above it). */
  readonly cursorRow: number;
}

/** What the terminal is made with. */
export interface SurfaceOptions {
  readonly fontFamily: string;
  readonly fontSize: number;
  readonly theme: TerminalTheme;
  /** The theme's kind, where the page knows it (see [TerminalSurface.setColorScheme]). */
  readonly colorScheme?: ColorScheme;
  /** A terminal that takes no keys, its cursor still, with no scrollback: the trace viewer's. */
  readonly readOnly?: boolean;
}

/** `reset`, `resize` and `write` are the replay's (trace_replay.ts). */
export interface TerminalSurface extends ReplayTerminal {
  /** Shown in [host]. */
  open(host: HTMLElement): void;
  dispose(): void;
  /** Parsed and drawn, [parsed] called once it is parsed (what the extension's `written` acknowledges). */
  write(data: string | Uint8Array, parsed?: () => void): void;
  readonly columns: number;
  readonly lines: number;
  /** Takes the size of its host, where the panel is laid out. */
  fit(): void;
  focus(): void;
  /** Pasted as a terminal pastes: bracketed where the app asked for it, lines ended by CR. */
  paste(text: string): void;
  /** The text selected, empty where there is none. */
  selection(): string;
  setTheme(theme: TerminalTheme): void;
  /**
   * The kind of the page's theme: what an app is told where it asks
   * (`CSI ? 996 n`) and, while it has set mode 2031, is told again as the
   * kind changes. The twk adapter does; xterm.js has no mode 2031 and the
   * page answers no 996 for it, so the XtermSurface takes the kind and does
   * nothing with it (an app there finds the kind from the colours OSC 11
   * answers).
   */
  setColorScheme(kind: ColorScheme): void;
  /** Draws with another font; the screen keeps its columns and lines until the page fits it again. */
  setFont(fontFamily: string, fontSize: number): void;
  /** What the person types and the terminal answers, as bytes for the app; [binary] where they are not text. */
  onInput(listener: (data: string, binary: boolean) => void): void;
  /** The size changed, by `fit` or `resize` or the app. */
  onResize(listener: (columns: number, lines: number) => void): void;
  /**
   * Gets each key event before the terminal does; true, and the page has
   * dealt with it (the terminal leaves it, and the event goes on to VS Code's
   * key bindings unless the handler stopped it). Only the page's own
   * handler: what the surface does with a key the page left (the kitty
   * keyboard's encoding) is the surface's from its construction, with or
   * without one. A second call replaces the first handler.
   */
  beforeKey(handler: (event: KeyboardEvent) => boolean): void;
  /** The screen, as it is shown now. */
  snapshot(): ScreenSnapshot;
  /** The row the cursor is on, as [ScreenSnapshot.cursorRow] says it, without the rest of the screen. */
  cursorRow(): number;
  /** Every cell of the screen shown (scrolled back, the history's rows) and the cursor: what a golden screen file is written from. */
  screenCells(): ScreenCells;
  /** The geometry of the screen's cells; undefined where it is not shown. */
  cellGeometry(): CellGeometry | undefined;
  /** The pointer's shape over the terminal, a CSS cursor; null, the terminal's own. */
  pointerShape(css: string | null): void;
  /** What it answers and emulates from now on, and which images it shows: an app is taken. */
  configure(answers: Answers): void;
  /** What an app asked of the editor: a notification, progress, the clipboard, a link to open. */
  requests(listener: (request: TerminalRequest) => void): void;
}
