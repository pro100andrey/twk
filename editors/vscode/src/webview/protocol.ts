// The messages between the extension and the terminal's webview (main.ts),
// defined once for both ends. What arrives from the other end is checked
// ([isFromWebview], [isToWebview]) before it is taken for one of these:
// postMessage carries anything.
import type { Answers, Graphics, Query } from '../core/capabilities.js';
import type { TerminalRequest } from '../core/emulation.js';
import type { TerminalFont } from '../core/font.js';

/** What the extension tells the webview. */
export type ToWebview =
  /** Bytes for the widget; answered with `written` and the same [id] once parsed. */
  | { readonly type: 'output'; readonly id: number; readonly data: Uint8Array }
  /** A fixed size, or null for both: fitted to the panel. */
  | { readonly type: 'size'; readonly columns: number | null; readonly lines: number | null }
  /** Answered with `snapshot` and the same [id]. */
  | { readonly type: 'snapshot'; readonly id: number }
  | { readonly type: 'focus' }
  /** The terminal's font, from VS Code's settings (terminal.integrated.fontFamily, fontSize, lineHeight, letterSpacing, fontWeight and fontWeightBold, the editor's family and size where unset); sent again as they change. */
  | ({ readonly type: 'font' } & TerminalFont)
  /** What to answer and emulate for the app taken now (core/capabilities.ts's answersOf). */
  | { readonly type: 'answers'; readonly answers: Answers }
  /** Text from the clipboard, pasted as a terminal pastes: bracketed where the app asked for it. */
  | { readonly type: 'paste'; readonly text: string }
  /** Whether each click picks a cell (told back as `picked`) in place of reaching the app, until told off or Escape. */
  | { readonly type: 'pick'; readonly on: boolean }
  /** Runs a tool of the cells (cell_tools.ts) without its menu: the palette's commands. */
  | { readonly type: 'tool'; readonly tool: CellToolName }
  /** The bar of a recording played back, as it is now; null: none (a terminal of an app). */
  | { readonly type: 'player'; readonly state: PlayerState | null };

/** What the palette's commands run in a terminal: the screen copied as a golden, the cell inspector switched, the frame diff switched. */
export type CellToolName = 'golden' | 'inspector' | 'diff';

export const cellToolNames: readonly CellToolName[] = ['golden', 'inspector', 'diff'];

export type ScreenBuffer = 'normal' | 'alternate';

/** Where a recording played back is. */
export interface PlayerState {
  readonly playing: boolean;
  /** The frames shown (from 0, none yet), of how many. */
  readonly frame: number;
  readonly frames: number;
  /** The recording's time of the last frame shown, and of its end, in seconds. */
  readonly time: number;
  readonly duration: number;
  /** The recording's markers, in the file's order, labels already cut for display; absent for a recording without. */
  readonly markers?: readonly { readonly label: string; readonly time: number }[];
  /** The markers reached by the screen shown (0 before the first); with [markers]. */
  readonly marker?: number;
}

/** What a player's bar (or a key in its terminal) asks: play or pause, a frame on, a frame back, from the start, a test made of the recording, its keys typed into an app. */
export type PlayerControl = 'toggle' | 'step' | 'back' | 'restart' | 'test' | 'input' | 'previousMarker' | 'nextMarker';

const playerControls: readonly PlayerControl[] = ['toggle', 'step', 'back', 'restart', 'test', 'input', 'previousMarker', 'nextMarker'];

/** What the webview tells the extension. */
export type FromWebview =
  /** the widget is open, at this size. */
  | { readonly type: 'ready'; readonly columns: number; readonly lines: number }
  /** the widget could not be loaded (no WebAssembly GC, a missing file): the page says so, and so does the run, which waits for `ready` no longer. */
  | { readonly type: 'failed'; readonly message: string }
  | { readonly type: 'resize'; readonly columns: number; readonly lines: number }
  /** Keys and answers: UTF-8 text, or bytes as latin1 when [binary] (X10 mouse). */
  | { readonly type: 'input'; readonly data: string; readonly binary: boolean }
  | { readonly type: 'written'; readonly id: number }
  | {
      readonly type: 'snapshot';
      readonly id: number;
      readonly buffer: ScreenBuffer;
      readonly rows: readonly string[];
      /** Each row's cells, `#` for one of a background of its own (an outline's), a space for the terminal's. */
      readonly backgrounds?: readonly string[];
    }
  /** What the app asked of the editor (a notification, progress, the clipboard, a link clicked), as the answers allow. */
  | { readonly type: 'request'; readonly request: TerminalRequest }
  /** The cell a click picked, from 0, and the row the cursor was on then; null: the pick ended with none (Escape). */
  | { readonly type: 'picked'; readonly cell: { readonly x: number; readonly y: number; readonly cursorY: number } | null }
  /** A button of the player's bar. */
  | { readonly type: 'control'; readonly control: PlayerControl }
  /** A marker of the player's track was clicked: its number among the markers, from 1. */
  | { readonly type: 'marker'; readonly marker: number }
  /** The paste key was pressed: the extension answers with `paste` and the clipboard's text. */
  | { readonly type: 'paste' };

type Fields = Record<string, unknown>;

const isObject = (m: unknown): m is Fields => typeof m === 'object' && m !== null;
const isCount = (v: unknown): v is number => typeof v === 'number' && Number.isInteger(v) && v >= 0;
const isPositive = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v) && v > 0;
const isWeight = (v: unknown): v is number => typeof v === 'number' && Number.isInteger(v) && v >= 1 && v <= 1000;
const isSize = (m: Fields) => isCount(m.columns) && isCount(m.lines);
const isPlace = (v: unknown): v is number => isCount(v) && v >= 1;
const isText = (v: unknown): v is string => typeof v === 'string';

const queries: readonly Query[] = ['synchronizedOutput', 'graphemes', 'inBandResize', 'margins', 'colorSchemeReports', 'colors', 'deviceAttributes'];
const graphics: readonly Graphics[] = ['none', 'sixel', 'iterm2', 'kitty'];
const answerFlags = ['kittyKeyboard', 'cellSize', 'notifications', 'progress', 'pointerShapes', 'links', 'clipboard'] as const;

/** Whether [a] is an [Answers]. */
export function isAnswers(a: unknown): a is Answers {
  return (
    isObject(a) &&
    Array.isArray(a.deny) &&
    a.deny.every((q) => queries.some((k) => k === q)) &&
    (a.version === null || isText(a.version)) &&
    (a.ambiguousWidth === 1 || a.ambiguousWidth === 2) &&
    graphics.some((g) => g === a.graphics) &&
    answerFlags.every((f) => typeof a[f] === 'boolean')
  );
}

/** Whether [r] is a [TerminalRequest]. */
export function isRequest(r: unknown): r is TerminalRequest {
  if (!isObject(r)) {
    return false;
  }
  switch (r.type) {
    case 'notify':
      return isText(r.title) && isText(r.body);
    case 'progress':
      return isCount(r.state) && r.state <= 4 && (r.percent === null || (isCount(r.percent) && r.percent <= 100));
    case 'clipboard':
      return isText(r.text);
    case 'openLink':
      return isText(r.uri);
    case 'title':
      return isText(r.title) && r.title.length <= 1024;
    case 'cwd':
      return isText(r.uri) && r.uri.startsWith('file://') && r.uri.length <= 4096;
    case 'openFile':
      return isText(r.path) && r.path !== '' && r.path.length <= 4096 && !r.path.includes('\0') && isPlace(r.line) && isPlace(r.column);
    default:
      return false;
  }
}

const isSeconds = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v) && v >= 0;

/** Whether [s] is a [PlayerState]. */
export function isPlayerState(s: unknown): s is PlayerState {
  return (
    isObject(s) &&
    typeof s.playing === 'boolean' &&
    isCount(s.frame) &&
    isCount(s.frames) &&
    isSeconds(s.time) &&
    isSeconds(s.duration) &&
    (s.markers === undefined ||
      (Array.isArray(s.markers) && s.markers.every((m) => isObject(m) && typeof m.label === 'string' && isSeconds(m.time)) && isCount(s.marker) && s.marker <= s.markers.length))
  );
}

/** Whether [m] is a [FromWebview] message. */
export function isFromWebview(m: unknown): m is FromWebview {
  if (!isObject(m)) {
    return false;
  }
  switch (m.type) {
    case 'ready':
    case 'resize':
      return isSize(m);
    case 'failed':
      return typeof m.message === 'string';
    case 'input':
      return typeof m.data === 'string' && typeof m.binary === 'boolean';
    case 'written':
      return isCount(m.id);
    case 'snapshot':
      return (
        isCount(m.id) &&
        (m.buffer === 'normal' || m.buffer === 'alternate') &&
        Array.isArray(m.rows) &&
        m.rows.every((r) => typeof r === 'string') &&
        (m.backgrounds === undefined || (Array.isArray(m.backgrounds) && m.backgrounds.every((r) => typeof r === 'string')))
      );
    case 'request':
      return isRequest(m.request);
    case 'picked':
      return m.cell === null || (isObject(m.cell) && isCount(m.cell.x) && isCount(m.cell.y) && Number.isInteger(m.cell.cursorY));
    case 'control':
      return playerControls.some((c) => c === m.control);
    case 'marker':
      return isCount(m.marker) && m.marker >= 1;
    case 'paste':
      return true;
    default:
      return false;
  }
}

/** Whether [m] is a [ToWebview] message. */
export function isToWebview(m: unknown): m is ToWebview {
  if (!isObject(m)) {
    return false;
  }
  const sizeOrNull = (v: unknown) => v === null || v === undefined || isCount(v);
  switch (m.type) {
    case 'output':
      return isCount(m.id) && m.data instanceof Uint8Array;
    case 'size':
      return sizeOrNull(m.columns) && sizeOrNull(m.lines);
    case 'snapshot':
      return isCount(m.id);
    case 'focus':
      return true;
    case 'font':
      return (
        isText(m.family) &&
        m.family !== '' &&
        isPositive(m.size) &&
        isPositive(m.lineHeight) &&
        typeof m.letterSpacing === 'number' &&
        Number.isFinite(m.letterSpacing) &&
        m.letterSpacing >= 0 &&
        isWeight(m.weight) &&
        isWeight(m.boldWeight)
      );
    case 'answers':
      return isAnswers(m.answers);
    case 'paste':
      return isText(m.text);
    case 'pick':
      return typeof m.on === 'boolean';
    case 'tool':
      return cellToolNames.some((t) => t === m.tool);
    case 'player':
      return m.state === null || isPlayerState(m.state);
    default:
      return false;
  }
}
