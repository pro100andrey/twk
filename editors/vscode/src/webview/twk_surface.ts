/// <reference lib="dom" />
// The terminal surface (surface.ts) on the twk widget: the Dart widget
// compiled to wasm (packages/twk_web, web/vscode_terminal.dart), reached
// through the object its `main` puts on the page (`globalThis.twkTerminal`).
// The widget has the emulator, the renderer and the keyboard in it; what is
// here is the port's side of them: bytes in, strings out, the page's
// theme as numbers, the answers the extension chose handed over as they are,
// and the one policy that is the page's, which links may be opened.
// DESIGN.md, 2i.1.
import type { Answers } from '../core/capabilities.js';
import { fileLinkOf, isSafeLink } from '../core/emulation.js';
import type { TerminalRequest } from '../core/emulation.js';
import type { TerminalFont } from '../core/font.js';
import type { CellInfo, ScreenCells } from '../core/screen_file.js';
import type { CellGeometry, ScreenSnapshot, SurfaceOptions, TerminalSurface } from './surface.js';
import type { ColorScheme, TerminalTheme } from './theme.js';

/** The colours the widget takes: `0xRRGGBB`, each key optional, `ansi` the 16 colours with -1 for one left out. */
export interface TwkTheme {
  readonly foreground?: number;
  readonly background?: number;
  readonly cursor?: number;
  readonly selectionBackground?: number;
  readonly selectionInactiveBackground?: number;
  readonly ansi: readonly number[];
}

/** What a terminal of the widget is made with. */
export interface TwkTerminalOptions {
  readonly fontFamily: string;
  readonly fontSize: number;
  readonly theme: TwkTheme;
  readonly readOnly: boolean;
  readonly columns: number;
  readonly rows: number;
  /** A selection just made is told to [TwkTerminal.onCopy], as a terminal that copies on select does. */
  readonly copyOnSelect?: boolean;
  /** What an East Asian ambiguous-width character takes, 1 or 2 cells: fixed when the terminal is made. */
  readonly ambiguousWidth?: 1 | 2;
  /** Whether the terminal keeps the mirror of its rows a screen reader reads: fixed when the terminal is made. */
  readonly screenReader?: boolean;
  /** The kind of the page's theme, for DEC 2031 and `CSI ? 996 n`; unset, the widget takes it from the background. */
  readonly colorScheme?: ColorScheme;
}

/** What a find is matched by. */
export interface TwkFindOptions {
  readonly caseSensitive?: boolean;
  readonly regex?: boolean;
  readonly wholeWord?: boolean;
}

/** One terminal of the widget: the object `TwkTerminalFacade` (facade.dart) is to JavaScript. */
export interface TwkTerminal {
  /** UTF-8 bytes; [parsed] is called once they are parsed and drawn, in the order of the writes. */
  write(data: Uint8Array, parsed: (() => void) | null): void;
  reset(): void;
  resize(columns: number, lines: number): void;
  fit(): void;
  focus(): void;
  paste(text: string): void;
  /** The text selected, as the widget's selection model has it. */
  selection(): string;
  selectAll(): void;
  clearSelection(): void;
  /** Searches the scrollback and the screen, shows the newest match; the number of matches. */
  findText(query: string, options?: TwkFindOptions): number;
  findNext(): void;
  findPrevious(): void;
  clearFind(): void;
  /** [listener] gets the text of a selection just made, where `copyOnSelect` is on. */
  onCopy(listener: (text: string) => void): void;
  /** [listener] gets `(x, y, hasSelection)` of a right click the app does not take, in CSS pixels from the screen's top left: for the page's menu. */
  onContextMenu(listener: (x: number, y: number, hasSelection: boolean) => void): void;
  /** [listener] gets `(index, count)` as the find's matches change: the current one (-1 for none) and how many. */
  onFind(listener: (index: number, count: number) => void): void;
  /** The cell at column [x], row [y] of the screen shown; null off it. */
  cellAt(x: number, y: number): CellInfo | null;
  /** Every cell of the screen shown, and the cursor. */
  screenCells(): ScreenCells;
  /** Whether each frame's changed cells are told to [onFrameDiff]; off at first. */
  frameDiff(on: boolean): void;
  /** [listener] gets `[x0, y0, x1, y1, ...]`, the cells the last frame changed, while [frameDiff] is on. */
  onFrameDiff(listener: (cells: readonly number[]) => void): void;
  setTheme(theme: TwkTheme): void;
  setColorScheme(kind: ColorScheme): void;
  setFont(font: TerminalFont): void;
  onInput(listener: (data: string, binary: boolean) => void): void;
  onResize(listener: (columns: number, lines: number) => void): void;
  onRequest(listener: (request: TerminalRequest) => void): void;
  beforeKey(handler: ((event: KeyboardEvent) => boolean) | null): void;
  snapshot(): ScreenSnapshot;
  cursorRow(): number;
  cellGeometry(): CellGeometry | null;
  pointerShape(css: string | null): void;
  configure(answers: Answers): void;
  readonly columns: number;
  readonly lines: number;
  dispose(): void;
}

/** What the module the widget's `main` made gives the page. */
export interface TwkModule {
  create(host: HTMLElement, options: TwkTerminalOptions): TwkTerminal;
}

/** The number of a CSS colour (`#rgb`, `#rrggbb`, `#rrggbbaa`, `rgb()` and `rgba()` in either syntax), its alpha dropped; undefined for what is none of them. */
export function rgbOf(css: string | undefined): number | undefined {
  const text = css?.trim().toLowerCase();
  if (!text) {
    return undefined;
  }
  const hex = /^#([0-9a-f]{3,4}|[0-9a-f]{6}|[0-9a-f]{8})$/.exec(text);
  if (hex) {
    const h = hex[1].length <= 4 ? [...hex[1]].map((c) => c + c).join('') : hex[1];
    return parseInt(h.slice(0, 6), 16);
  }
  const fn = /^rgba?\(\s*([\d.]+)(%?)[\s,]+([\d.]+)(%?)[\s,]+([\d.]+)(%?)\s*(?:[,/]\s*[\d.]+%?\s*)?\)$/.exec(text);
  if (fn) {
    const channel = (value: string, percent: string) => Math.max(0, Math.min(255, Math.round(percent ? (Number(value) * 255) / 100 : Number(value))));
    return (channel(fn[1], fn[2]) << 16) | (channel(fn[3], fn[4]) << 8) | channel(fn[5], fn[6]);
  }
  return undefined;
}

const ansiKeys = [
  'black',
  'red',
  'green',
  'yellow',
  'blue',
  'magenta',
  'cyan',
  'white',
  'brightBlack',
  'brightRed',
  'brightGreen',
  'brightYellow',
  'brightBlue',
  'brightMagenta',
  'brightCyan',
  'brightWhite',
] as const;

/** The widget's theme of the page's: the colours that are no colour left out, so that the widget keeps its own. */
export function twkTheme(theme: TerminalTheme): TwkTheme {
  const out: { -readonly [K in keyof TwkTheme]: TwkTheme[K] } = { ansi: ansiKeys.map((key) => rgbOf(theme[key]) ?? -1) };
  const set = <K extends 'foreground' | 'background' | 'cursor' | 'selectionBackground' | 'selectionInactiveBackground'>(key: K, css: string | undefined) => {
    const value = rgbOf(css);
    if (value !== undefined) {
      out[key] = value;
    }
  };
  set('foreground', theme.foreground);
  set('background', theme.background);
  set('cursor', theme.cursor);
  set('selectionBackground', theme.selectionBackground);
  set('selectionInactiveBackground', theme.selectionInactiveBackground);
  return out;
}

const encoder = new TextEncoder();

/** What a surface of the widget is made with: the port's options and the width the page says. */
export interface TwkSurfaceOptions extends SurfaceOptions {
  readonly ambiguousWidth?: 1 | 2;
  readonly screenReader?: boolean;
}

export class TwkSurface implements TerminalSurface {
  private terminal: TwkTerminal | undefined;
  private font: TerminalFont;
  /** Whether the font was set after the options: it has more than the widget is made with. */
  private fontSet = false;
  private theme: TerminalTheme;
  private scheme: ColorScheme | undefined;
  private answers: Answers | undefined;
  private pageKey: ((event: KeyboardEvent) => boolean) | undefined;
  private readonly inputs: ((data: string, binary: boolean) => void)[] = [];
  private readonly resizes: ((columns: number, lines: number) => void)[] = [];
  private readonly asked: ((request: TerminalRequest) => void)[] = [];

  /** [module] is what the widget's wasm made (`loadTwkModule`): a unit test gives it a fake. */
  constructor(
    private readonly options: TwkSurfaceOptions,
    private readonly module: TwkModule,
  ) {
    this.font = { family: options.fontFamily, size: options.fontSize, lineHeight: 1, letterSpacing: 0, weight: 400, boldWeight: 700 };
    this.theme = options.theme;
    this.scheme = options.colorScheme;
  }

  /** The terminal, once the surface is open. */
  private get live(): TwkTerminal {
    if (!this.terminal) {
      throw new Error('the terminal surface is not open');
    }
    return this.terminal;
  }

  open(host: HTMLElement): void {
    const terminal = this.module.create(host, {
      fontFamily: this.font.family,
      fontSize: this.font.size,
      theme: twkTheme(this.theme),
      readOnly: this.options.readOnly ?? false,
      columns: 80,
      rows: 24,
      // the answers of the app taken, where they came before the terminal; else the page's
      ambiguousWidth: this.answers?.ambiguousWidth ?? this.options.ambiguousWidth ?? 1,
      screenReader: this.options.screenReader ?? false,
      colorScheme: this.scheme,
    });
    this.terminal = terminal;
    terminal.onInput((data, binary) => this.inputs.forEach((l) => l(data, binary)));
    terminal.onResize((columns, lines) => this.resizes.forEach((l) => l(columns, lines)));
    terminal.onRequest((request) => {
      // a link is the page's to allow: the widget only says it was activated
      if ((request.type === 'openLink' && !this.mayOpen(request.uri)) || (request.type === 'openFile' && !(this.answers?.links ?? true))) {
        return;
      }
      this.asked.forEach((l) => l(request));
    });
    if (this.pageKey) {
      terminal.beforeKey(this.pageKey);
    }
    if (this.answers) {
      terminal.configure(this.answers);
    }
    if (this.fontSet) {
      // the line height, spacing and weights are not among what it is made with
      terminal.setFont(this.font);
    }
  }

  /** Whether a link the person activated is one to open: links on, and one that may be (http, https, mailto, a file of this machine). */
  private mayOpen(uri: string): boolean {
    return (this.answers?.links ?? true) && (isSafeLink(uri) || fileLinkOf(uri) !== undefined);
  }

  dispose(): void {
    this.terminal?.dispose();
    this.terminal = undefined;
  }

  get columns(): number {
    return this.live.columns;
  }

  get lines(): number {
    return this.live.lines;
  }

  write(data: string | Uint8Array, parsed?: () => void): void {
    this.live.write(typeof data === 'string' ? encoder.encode(data) : data, parsed ?? null);
  }

  reset(): void {
    this.live.reset();
  }

  resize(columns: number, lines: number): void {
    this.live.resize(columns, lines);
  }

  fit(): void {
    this.live.fit();
  }

  focus(): void {
    this.live.focus();
  }

  paste(text: string): void {
    this.live.paste(text);
  }

  selection(): string {
    return this.live.selection();
  }

  setTheme(theme: TerminalTheme): void {
    this.theme = theme;
    this.terminal?.setTheme(twkTheme(theme));
  }

  setColorScheme(kind: ColorScheme): void {
    this.scheme = kind;
    this.terminal?.setColorScheme(kind);
  }

  setFont(font: TerminalFont): void {
    this.font = font;
    this.fontSet = true;
    this.terminal?.setFont(font);
  }

  onInput(listener: (data: string, binary: boolean) => void): void {
    this.inputs.push(listener);
  }

  onResize(listener: (columns: number, lines: number) => void): void {
    this.resizes.push(listener);
  }

  requests(listener: (request: TerminalRequest) => void): void {
    this.asked.push(listener);
  }

  // The page's handler is the widget's before-key hook: it is given each
  // KeyboardEvent first, and a key it takes the widget leaves, for VS Code's
  // key bindings. What the widget does with the others, kitty's keyboard
  // included, is its emulator's, from its construction.
  beforeKey(handler: (event: KeyboardEvent) => boolean): void {
    this.pageKey = handler;
    this.terminal?.beforeKey(handler);
  }

  snapshot(): ScreenSnapshot {
    return this.live.snapshot();
  }

  cursorRow(): number {
    return this.live.cursorRow();
  }

  cellGeometry(): CellGeometry | undefined {
    return this.terminal?.cellGeometry() ?? undefined;
  }

  pointerShape(css: string | null): void {
    this.live.pointerShape(css);
  }

  // What the cell tools (cell_tools.ts) take of the widget: members of the
  // twk terminal alone, not of the port.
  cellAt(x: number, y: number): CellInfo | null {
    return this.live.cellAt(x, y);
  }

  screenCells(): ScreenCells {
    return this.live.screenCells();
  }

  frameDiff(on: boolean): void {
    this.live.frameDiff(on);
  }

  onFrameDiff(listener: (cells: readonly number[]) => void): void {
    this.live.onFrameDiff(listener);
  }

  selectAll(): void {
    this.live.selectAll();
  }

  findText(query: string, options?: TwkFindOptions): number {
    return this.live.findText(query, options);
  }

  findNext(): void {
    this.live.findNext();
  }

  findPrevious(): void {
    this.live.findPrevious();
  }

  clearFind(): void {
    this.live.clearFind();
  }

  /** [listener] gets `(x, y, hasSelection)` of a right click, from the screen's top left: with a listener, the browser's own menu does not show. */
  onContextMenu(listener: (x: number, y: number, hasSelection: boolean) => void): void {
    this.live.onContextMenu(listener);
  }

  onFind(listener: (index: number, count: number) => void): void {
    this.live.onFind(listener);
  }

  configure(answers: Answers): void {
    this.answers = answers;
    this.terminal?.configure(answers);
  }
}

/** Where the widget's compiled files are: the loader dart2wasm wrote, and the module. */
export interface TwkFiles {
  readonly loader: string;
  readonly wasm: string;
}

/** What loading needs of the page, given by a test. */
export interface TwkLoading {
  importLoader(url: string): Promise<unknown>;
  fetch(url: string): Promise<Response>;
}

interface Dart2WasmLoader {
  compileStreaming(source: Promise<Response>): Promise<{ instantiate(imports: object): Promise<{ invokeMain(): Promise<unknown> | unknown }> }>;
}

const page: TwkLoading = {
  importLoader: (url) => import(url),
  fetch: (url) => fetch(url),
};

/**
 * The widget's module, loaded: dart2wasm's loader imported, the wasm compiled
 * as it streams in and run, its `main` having put `twkTerminal` on the page.
 * Rejects where the browser cannot run it (no WasmGC) or the files are not
 * there.
 */
export async function loadTwkModule(files: TwkFiles, loading: TwkLoading = page): Promise<TwkModule> {
  const loader = (await loading.importLoader(files.loader)) as Dart2WasmLoader;
  const compiled = await loader.compileStreaming(loading.fetch(files.wasm));
  const instance = await compiled.instantiate({});
  await instance.invokeMain();
  const module = (globalThis as { twkTerminal?: TwkModule }).twkTerminal;
  if (!module) {
    throw new Error('the terminal module made no twkTerminal');
  }
  return module;
}
