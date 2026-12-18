/// <reference lib="dom" />
// The terminal surface (surface.ts) on xterm.js: its terminal, the fit addon
// and the image addon, the emulation of answers.ts on its parser, and
// kitty's keyboard of core/kitty_keyboard.ts on its key handler. Everything
// of the webview that knows xterm.js is here (the other modules import no
// @xterm/* module), and the page's markup it knows (`.xterm-screen`). The
// page loads xterm.js and its addons as scripts before the module; the
// constructor takes them as [XtermLibrary] (the page's by default), so that
// a unit test can give it @xterm/headless's terminal.
import type { FitAddon as FitAddonType } from '@xterm/addon-fit';
import type { IImageAddonOptions, ImageAddon as ImageAddonType } from '@xterm/addon-image';
import type { IBufferCell, Terminal as TerminalType } from '@xterm/xterm';

import type { Answers, Graphics } from '../core/capabilities.js';
import type { TerminalRequest } from '../core/emulation.js';
import type { CellInfo, ScreenCells } from '../core/screen_file.js';
import { Emulation } from './answers.js';
import { cursorRowShown } from './pick.js';
import type { CellGeometry, ScreenSnapshot, SurfaceOptions, TerminalSurface } from './surface.js';
import type { ColorScheme, TerminalTheme } from './theme.js';

declare const Terminal: typeof TerminalType;
declare const FitAddon: { FitAddon: typeof FitAddonType };
declare const ImageAddon: { ImageAddon: new (options?: IImageAddonOptions) => ImageAddonType };

/**
 * What of xterm.js's scripts the surface makes its terminal of. The addons are
 * read when the surface first needs one (`fit`, an image protocol shown), not
 * when it is made: a page that loads xterm.js alone (the trace viewer's, a
 * read-only surface that never fits and shows no images) needs neither.
 */
export interface XtermLibrary {
  readonly Terminal: typeof TerminalType;
  readonly FitAddon: new () => FitAddonType;
  readonly ImageAddon: new (options?: IImageAddonOptions) => ImageAddonType;
}

/** The scripts of the page, loaded before the module; an addon's global is read where it is used. */
export function pageXterm(): XtermLibrary {
  return {
    Terminal,
    get FitAddon() {
      return FitAddon.FitAddon;
    },
    get ImageAddon() {
      return ImageAddon.ImageAddon;
    },
  };
}

const blank: CellInfo = { text: ' ', width: 1, fg: 0, bg: 0, ul: 0, attrs: 0, link: null };

/** twk's `Color` value of an xterm.js colour: 0 for the default, `0x1000000 | rgb`, `0x2000000 | index`. */
function colorOf(isDefault: boolean, isRgb: boolean, isPalette: boolean, value: number): number {
  return isDefault ? 0 : isRgb ? 0x1000000 | (value & 0xffffff) : isPalette ? 0x2000000 | (value & 0xff) : 0;
}

/**
 * A cell of xterm.js's buffer as twk's `CellInfo`. What xterm.js's API does
 * not give is left out: the underline's colour and style (an underline is the
 * plain one) and the link of the cell.
 */
function cellInfoOf(c: IBufferCell): CellInfo {
  const width = c.getWidth();
  let attrs = 0;
  if (c.isBold()) attrs |= 1;
  if (c.isDim()) attrs |= 2;
  if (c.isItalic()) attrs |= 4;
  if (c.isUnderline()) attrs |= 1 << 3;
  if (c.isBlink()) attrs |= 1 << 6;
  if (c.isInverse()) attrs |= 1 << 7;
  if (c.isInvisible()) attrs |= 1 << 8;
  if (c.isStrikethrough()) attrs |= 1 << 9;
  if (c.isOverline()) attrs |= 1 << 10;
  return {
    text: width === 0 ? '' : c.getChars() || ' ',
    width: width === 0 ? 0 : width === 2 ? 2 : 1,
    fg: colorOf(c.isFgDefault(), c.isFgRGB(), c.isFgPalette(), c.getFgColor()),
    bg: colorOf(c.isBgDefault(), c.isBgRGB(), c.isBgPalette(), c.getBgColor()),
    ul: 0,
    attrs,
    link: null,
  };
}

export class XtermSurface implements TerminalSurface {
  private readonly term: TerminalType;
  private fitAddon: FitAddonType | undefined;
  private readonly emulation: Emulation;
  private readonly library: XtermLibrary;
  private readonly inputs: ((data: string, binary: boolean) => void)[] = [];
  private readonly asked: ((request: TerminalRequest) => void)[] = [];
  private images: { readonly graphics: Graphics; readonly addon: ImageAddonType } | undefined;
  private host: HTMLElement | undefined;
  private pageKey: ((event: KeyboardEvent) => boolean) | undefined;
  /** Whether the app hid the cursor (DECTCEM): xterm.js's API does not say. */
  private cursorHidden = false;

  constructor(options: SurfaceOptions, library: XtermLibrary = pageXterm()) {
    this.library = library;
    this.term = new library.Terminal({
      allowProposedApi: true,
      // an OSC 8 link clicked: opened by the extension, where links are on
      linkHandler: { activate: (_event, uri) => this.emulation.activateLink(uri), allowNonHttpProtocols: true },
      fontFamily: options.fontFamily,
      fontSize: options.fontSize,
      theme: options.theme,
      ...(options.readOnly ? { cursorBlink: false, disableStdin: true, scrollback: 0 } : {}),
    });
    this.emulation = new Emulation(this.term, {
      reply: (text) => this.inputs.forEach((l) => l(text, false)),
      request: (request) => this.asked.forEach((l) => l(request)),
      pointer: (shape) => this.pointerShape(shape),
      cellSize: () => {
        // one rule with the geometry's: a cell is the screen's bounding box over the cells' count
        const box = this.cellGeometry();
        return box ? { width: box.width / box.columns, height: box.height / box.lines } : undefined;
      },
    });
    // DECTCEM, and what shows the cursor again (a reset, a soft reset); each goes on to xterm.js's own handling
    this.term.parser.registerCsiHandler({ prefix: '?', final: 'l' }, (params) => {
      this.cursorHidden ||= params.some((p) => p === 25);
      return false;
    });
    this.term.parser.registerCsiHandler({ prefix: '?', final: 'h' }, (params) => {
      this.cursorHidden &&= !params.some((p) => p === 25);
      return false;
    });
    this.term.parser.registerCsiHandler({ intermediates: '!', final: 'p' }, () => {
      this.cursorHidden = false;
      return false;
    });
    this.term.parser.registerEscHandler({ final: 'c' }, () => {
      this.cursorHidden = false;
      return false;
    });
    this.term.attachCustomKeyEventHandler((e) => this.key(e));
    this.term.onData((data) => this.inputs.forEach((l) => l(data, false)));
    this.term.onBinary((data) => this.inputs.forEach((l) => l(data, true)));
  }

  /** The screen's element, which a cell's size and the pointer's shape are of. */
  private screenElement(): HTMLElement | null {
    return this.host?.querySelector<HTMLElement>('.xterm-screen') ?? null;
  }

  open(host: HTMLElement): void {
    this.host = host;
    this.term.open(host);
  }

  dispose(): void {
    this.emulation.dispose();
    this.images?.addon.dispose();
    this.images = undefined;
    this.term.dispose();
  }

  get columns(): number {
    return this.term.cols;
  }

  get lines(): number {
    return this.term.rows;
  }

  write(data: string | Uint8Array, parsed?: () => void): void {
    this.term.write(data, parsed);
  }

  reset(): void {
    this.cursorHidden = false;
    this.term.reset();
  }

  resize(columns: number, lines: number): void {
    this.term.resize(columns, lines);
  }

  fit(): void {
    if (!this.fitAddon) {
      this.fitAddon = new this.library.FitAddon();
      this.term.loadAddon(this.fitAddon);
    }
    try {
      this.fitAddon.fit();
    } catch {
      // not laid out yet
    }
  }

  focus(): void {
    this.term.focus();
  }

  paste(text: string): void {
    this.term.paste(text);
  }

  selection(): string {
    return this.term.getSelection();
  }

  /** xterm.js has no mode 2031 and the page answers no `CSI ? 996 n`: the kind is of no use here. */
  setColorScheme(_kind: ColorScheme): void {}

  setTheme(theme: TerminalTheme): void {
    this.term.options.theme = theme;
  }

  setFont(fontFamily: string, fontSize: number): void {
    this.term.options.fontFamily = fontFamily;
    this.term.options.fontSize = fontSize;
  }

  onInput(listener: (data: string, binary: boolean) => void): void {
    this.inputs.push(listener);
  }

  onResize(listener: (columns: number, lines: number) => void): void {
    this.term.onResize(({ cols, rows }) => listener(cols, rows));
  }

  requests(listener: (request: TerminalRequest) => void): void {
    this.asked.push(listener);
  }

  // The keys of the extension's commands (twk: Hot Reload, Ctrl+Alt+R; Hot
  // Restart, Ctrl+Alt+Shift+R; Cmd on macOS) are the page's to leave to
  // VS Code's key bindings: its handler, the one beforeKey last set. The
  // emulation's key handling is the surface's own, from its construction:
  // where the app pushed kitty's keyboard flags, the keys they change are sent
  // as the emulation encodes them, and neither xterm.js nor VS Code gets them.
  beforeKey(handler: (event: KeyboardEvent) => boolean): void {
    this.pageKey = handler;
  }

  private key(e: KeyboardEvent): boolean {
    if (this.pageKey?.(e)) {
      return false;
    }
    const sent = this.emulation.key({
      key: e.key,
      code: e.code,
      ctrl: e.ctrlKey,
      alt: e.altKey,
      shift: e.shiftKey,
      meta: e.metaKey,
      type: e.type === 'keyup' ? 'release' : e.repeat ? 'repeat' : 'press',
      location: e.location,
      capsLock: e.getModifierState('CapsLock'),
      numLock: e.getModifierState('NumLock'),
      altGraph: e.getModifierState('AltGraph'),
      composing: e.isComposing,
    });
    if (sent === undefined) {
      return true;
    }
    // a key is sent on its keydown (a repeat is one too) or its keyup; its keypress, which
    // follows a keydown that did not prevent it, is xterm.js's to leave
    if (e.type !== 'keypress') {
      e.preventDefault();
      this.inputs.forEach((l) => l(sent, false));
    }
    return false;
  }

  cursorRow(): number {
    const b = this.term.buffer.active;
    return cursorRowShown(b.cursorY, b.baseY, b.viewportY);
  }

  snapshot(): ScreenSnapshot {
    const { term } = this;
    const b = term.buffer.active;
    const rows: string[] = [];
    const backgrounds: string[] = [];
    const cell = b.getNullCell();
    for (let y = 0; y < term.rows; y++) {
      const line = b.getLine(b.viewportY + y);
      rows.push(line?.translateToString(true) ?? '');
      let bg = '';
      for (let x = 0; x < term.cols; x++) {
        bg += line?.getCell(x, cell)?.isBgDefault() === false ? '#' : ' ';
      }
      backgrounds.push(bg.trimEnd());
    }
    return { buffer: b.type, rows, backgrounds, cursorRow: this.cursorRow() };
  }

  screenCells(): ScreenCells {
    const { term } = this;
    const b = term.buffer.active;
    const scratch = b.getNullCell();
    const cells: CellInfo[][] = [];
    for (let y = 0; y < term.rows; y++) {
      const line = b.getLine(b.viewportY + y);
      const row: CellInfo[] = [];
      for (let x = 0; x < term.cols; x++) {
        const c = line?.getCell(x, scratch);
        row.push(c ? cellInfoOf(c) : blank);
      }
      cells.push(row);
    }
    const y = this.cursorRow();
    const shown = !this.cursorHidden && y >= 0 && y < term.rows;
    return { columns: term.cols, lines: term.rows, cursor: shown ? [b.cursorX, y] : null, cells };
  }

  cellGeometry(): CellGeometry | undefined {
    const box = this.screenElement()?.getBoundingClientRect();
    const { cols, rows } = this.term;
    return box && cols > 0 && rows > 0 ? { left: box.left, top: box.top, width: box.width, height: box.height, columns: cols, lines: rows } : undefined;
  }

  pointerShape(css: string | null): void {
    for (const e of [this.term.element, this.screenElement()]) {
      if (e) {
        e.style.cursor = css ?? '';
      }
    }
  }

  configure(answers: Answers): void {
    this.emulation.configure(answers);
    this.showImages(answers.graphics);
  }

  /** The image addon, where images are shown, and for which protocol. */
  private showImages(graphics: Graphics): void {
    if (this.images?.graphics === graphics) {
      return;
    }
    this.images?.addon.dispose();
    this.images = undefined;
    if (graphics !== 'none') {
      // its size reports left off: a cell's size is the emulation's to answer
      const addon = new this.library.ImageAddon({ enableSizeReports: false, sixelSupport: graphics === 'sixel', iipSupport: graphics === 'iterm2' });
      this.term.loadAddon(addon);
      this.images = { graphics, addon };
    }
  }
}
