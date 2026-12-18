// The xterm.js scripts of the page (webview/xterm_surface.ts's [XtermLibrary])
// as @xterm/headless gives them: its terminal with the page-only members
// stubbed (opening it, the key handler), the addons as records of what the
// surface did with them. For the unit tests of the xterm adapter.
import { Terminal as HeadlessTerminal } from '@xterm/headless';

import { XtermLibrary } from '../../../webview/xterm_surface';

export interface Headless {
  readonly library: XtermLibrary;
  /** The terminals the surface made. */
  readonly terminals: StubTerminal[];
  /** The addons loaded and not yet disposed, by their kind and options. */
  readonly images: { options: unknown; disposed: boolean }[];
  fits: number;
}

export class StubTerminal extends HeadlessTerminal {
  opened: unknown;
  element: unknown;
  keyHandler: ((e: KeyboardEvent) => boolean) | undefined;
  constructor(readonly given: Record<string, unknown>) {
    super({ cols: 80, rows: 24, allowProposedApi: true, ...given });
  }
  open(host: unknown): void {
    this.opened = host;
  }
  attachCustomKeyEventHandler(handler: (e: KeyboardEvent) => boolean): void {
    this.keyHandler = handler;
  }
  focus(): void {}
  getSelection(): string {
    return '';
  }
  /** xterm.js's paste (headless has none): lines ended by CR, bracketed where mode 2004 is set. */
  paste(data: string): void {
    const core = this.core();
    const text = data.replace(/\r?\n/g, '\r');
    core.coreService.triggerDataEvent(core.coreService.decPrivateModes.bracketedPasteMode ? `\x1b[200~${text}\x1b[201~` : text);
  }
  private core() {
    return (this as unknown as { _core: { coreService: { decPrivateModes: { bracketedPasteMode: boolean }; triggerDataEvent(d: string): void; triggerBinaryEvent(d: string): void } } })._core;
  }
  /** The data of a key or paste as xterm.js's own input. */
  input(data: string, binary: boolean): void {
    // headless has no keyboard: its data events are fired through the core
    const core = this.core();
    return binary ? core.coreService.triggerBinaryEvent(data) : core.coreService.triggerDataEvent(data);
  }
}

export function headlessLibrary(): Headless {
  const headless: Headless = { terminals: [], images: [], fits: 0, library: undefined as unknown as XtermLibrary };
  class Terminal extends StubTerminal {
    constructor(given: Record<string, unknown>) {
      super(given);
      headless.terminals.push(this);
    }
  }
  class FitAddon {
    activate(): void {}
    dispose(): void {}
    fit(): void {
      headless.fits++;
    }
  }
  class ImageAddon {
    readonly record: { options: unknown; disposed: boolean };
    constructor(options: unknown) {
      this.record = { options, disposed: false };
      headless.images.push(this.record);
    }
    activate(): void {}
    dispose(): void {
      this.record.disposed = true;
    }
  }
  (headless as { library: unknown }).library = { Terminal, FitAddon, ImageAddon };
  return headless;
}
