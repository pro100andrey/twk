// Which terminal the page makes: the one its page says (vscode/terminal_page.ts),
// and xterm.js where the twk widget cannot be made (a browser without what
// dart2wasm's output needs, a file that is missing), the reason told so the
// extension can tell the person. Pure over what loads and makes them, so a
// unit test runs it on fakes.
import type { TerminalKind } from '../core/capabilities.js';
import type { TerminalSurface } from './surface.js';

/** What [makeSurface] chooses between and tells. */
export interface SurfaceMaking {
  /** What the page says to make. */
  readonly terminal: TerminalKind;
  /** Loads the twk widget's module and makes a surface of it; rejects where it cannot. */
  twk(): Promise<TerminalSurface>;
  /** Loads what xterm.js needs where the page did not (the fallback of a twk page) and makes a surface of it. */
  xterm(): Promise<TerminalSurface>;
  /** The twk widget could not be made, for [reason]; xterm.js is made instead. */
  fellBack(reason: string): void;
}

/** [term]'s font set to [family] at [size] and the grid laid out again by [layout]: a new size is new columns and lines, which nothing else tells. */
export function fontChanged(term: Pick<TerminalSurface, 'setFont'>, family: string, size: number, layout: () => void): void {
  term.setFont(family, size);
  layout();
}

/** The surface of [making]: the twk widget where the page says so and it loads, else xterm.js. */
export async function makeSurface(making: SurfaceMaking): Promise<TerminalSurface> {
  if (making.terminal === 'twk') {
    try {
      return await making.twk();
    } catch (e) {
      making.fellBack(e instanceof Error ? e.message : String(e));
    }
  }
  return making.xterm();
}
