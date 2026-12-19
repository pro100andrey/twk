// What the webview's page does around the terminal's font and its start, pure
// so a unit test runs it.
import type { TerminalSurface } from './surface.js';

/** [term]'s font set to [family] at [size] and the grid laid out again by [layout]: a new size is new columns and lines, which nothing else tells. */
export function fontChanged(term: Pick<TerminalSurface, 'setFont'>, family: string, size: number, layout: () => void): void {
  term.setFont(family, size);
  layout();
}

/** What the page says where the twk widget could not be made ([cause], what was thrown): a browser without what dart2wasm's output needs, a file that is missing. */
export function startFailure(cause: unknown): string {
  return `The twk terminal could not start (${cause instanceof Error ? cause.message : String(cause)}).`;
}
