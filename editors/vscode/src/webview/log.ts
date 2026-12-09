// The sequence log's webview: the entries the extension makes of a
// screen's traffic (core/seqlog.ts, app/log_panel.ts), a row each, newest
// at the bottom; a frame of a synchronized update one row, opened by a
// click to its sequences. Filtered by direction (what the app wrote, what
// the terminal sent, the notes), with text runs left out or not, and by a
// word; paused (what comes meanwhile held, shown on resume); cleared.
// Compiled with the terminal's webview (tsconfig.webview.json).
import { LogEntry, LogFilter, entryMatches } from '../core/seqlog.js';
import { FromLog, isToLog } from './log_protocol.js';

declare function acquireVsCodeApi(): { postMessage(message: FromLog): void };

const vscode = acquireVsCodeApi();
const bar = document.getElementById('bar')!;
const log = document.getElementById('log')!;

/** The most entries kept here, and the most rows shown. */
const keep = 20000;
const most = 3000;

let entries: LogEntry[] = [];
/** The entries that came while paused, oldest first (a set: [render] asks of each entry whether it is held), at most [keep] of them. */
let held = new Set<LogEntry>();
let paused = false;
let ended = false;
const opened = new Set<number>();
const filter: { -readonly [K in keyof LogFilter]: LogFilter[K] } = { out: true, in: true, note: true, text: true, word: '' };

function element<K extends keyof HTMLElementTagNameMap>(tag: K, props: Partial<HTMLElementTagNameMap[K]> = {}, ...children: (Node | string)[]): HTMLElementTagNameMap[K] {
  const e = Object.assign(document.createElement(tag), props);
  e.append(...children);
  return e;
}

const boxes = new Map<'out' | 'in' | 'note' | 'text', HTMLInputElement>();
const toggle = (label: string, key: 'out' | 'in' | 'note' | 'text') => {
  const box = element('input', { type: 'checkbox', checked: filter[key] });
  boxes.set(key, box);
  box.addEventListener('change', () => {
    filter[key] = box.checked;
    render();
  });
  return element('label', {}, box, label);
};
const word = element('input', { type: 'text', placeholder: 'filter: a word of the name or the bytes' });
word.addEventListener('input', () => {
  filter.word = word.value.toLowerCase();
  render();
});
const pause = element('button', { textContent: 'Pause', title: 'Hold what comes, to read what is shown' });
pause.addEventListener('click', () => {
  paused = !paused;
  pause.textContent = paused ? 'Resume' : 'Pause';
  if (!paused) {
    const h = [...held];
    held = new Set();
    show(h);
  }
  status();
});
const clear = element('button', { textContent: 'Clear', title: 'Forget every entry' });
clear.addEventListener('click', () => vscode.postMessage({ type: 'clear' }));
const save = element('button', { textContent: 'Save…', title: 'Save the log to a file: the rows as shown (text), or the bytes with their times (asciicast)' });
save.addEventListener('click', () => vscode.postMessage({ type: 'save' }));
const statusLine = element('span', { id: 'status' });
bar.append(toggle('app wrote →', 'out'), toggle('terminal sent ←', 'in'), toggle('notes', 'note'), toggle('text runs', 'text'), word, pause, clear, save, statusLine);

const matches = (e: LogEntry): boolean => entryMatches(e, filter);

const arrows = { out: '→', in: '←', note: '·' } as const;

function row(e: LogEntry, parent?: LogEntry): HTMLElement {
  const r = element(
    'div',
    { className: `row ${e.direction} ${e.kind}${parent ? ' child' : ''}`, title: `${e.bytes} bytes` },
    element('span', { className: 'time', textContent: (e.time / 1000).toFixed(3) }),
    element('span', { className: 'dir', textContent: arrows[e.direction] }),
    element('span', { className: 'name', textContent: e.kind === 'frame' ? `${opened.has(e.id) ? '▾' : '▸'} ${e.name}` : e.name }),
    element('span', { className: 'raw', textContent: e.raw }),
  );
  r.dataset.id = String(e.id);
  if (parent) {
    r.dataset.parent = String(parent.id);
  }
  if (e.kind === 'frame') {
    r.addEventListener('click', () => {
      if (opened.has(e.id)) {
        opened.delete(e.id);
      } else {
        opened.add(e.id);
      }
      log.querySelectorAll(`[data-parent="${e.id}"]`).forEach((c) => c.remove());
      r.replaceWith(...rowsOf(e));
      status();
    });
  }
  return r;
}

/** The rows of [e]: one, and below an opened frame its own. */
function rowsOf(e: LogEntry): HTMLElement[] {
  const rows = [row(e)];
  if (e.kind === 'frame' && opened.has(e.id)) {
    for (const c of e.children ?? []) {
      if (filter.text || c.kind !== 'text') {
        rows.push(row(c, e));
      }
    }
  }
  return rows;
}

const atBottom = () => log.scrollTop + log.clientHeight >= log.scrollHeight - 4;

/** Keeps [more], and shows it unless paused, which holds it. */
function add(more: readonly LogEntry[]): void {
  entries.push(...more);
  if (entries.length > keep) {
    entries = entries.slice(entries.length - keep);
  }
  if (paused) {
    for (const e of more) {
      held.add(e);
    }
    // what was dropped from the entries is dropped from the held too
    let over = held.size - keep;
    for (const e of held) {
      if (over-- <= 0) {
        break;
      }
      held.delete(e);
    }
    status();
    return;
  }
  show(more);
}

/** Shows [more], entries kept already, below the rows there are. */
function show(more: readonly LogEntry[]): void {
  const follow = atBottom();
  for (const e of more) {
    if (matches(e)) {
      log.append(...rowsOf(e));
    }
  }
  while (log.childElementCount > most) {
    log.firstElementChild?.remove();
  }
  if (follow) {
    log.scrollTop = log.scrollHeight;
  }
  status();
}

/** Shows the entries kept as the filter says, from scratch; the rows around the entry [around] where there are more than fit. */
function render(around?: number): void {
  const all = entries.filter((e) => !held.has(e) && matches(e));
  const at = around === undefined ? -1 : all.findIndex((e) => e.id === around);
  const from = at < 0 ? Math.max(0, all.length - most) : Math.max(0, Math.min(at - (most >> 1), all.length - most));
  log.replaceChildren(...all.slice(from, from + most).flatMap(rowsOf));
  log.scrollTop = log.scrollHeight;
  status();
}

/** Shows the entry [id]: what is held shown, the filter whole, a frame opened, its row scrolled to and marked. Nothing where it is not among the entries kept. */
function reveal(id: number): void {
  const entry = entries.find((e) => e.id === id);
  if (!entry) {
    return;
  }
  if (paused) {
    paused = false;
    pause.textContent = 'Pause';
    held = new Set();
  }
  if (!matches(entry)) {
    filter.out = filter.in = filter.note = filter.text = true;
    filter.word = '';
    word.value = '';
    boxes.forEach((box) => (box.checked = true));
  }
  if (entry.kind === 'frame') {
    opened.add(entry.id);
  }
  render(id);
  log.querySelectorAll('.revealed').forEach((r) => r.classList.remove('revealed'));
  const row = log.querySelector(`[data-id="${id}"]`);
  row?.classList.add('revealed');
  row?.scrollIntoView({ block: 'center' });
}

function status(): void {
  const parts = [`${entries.length} entries`];
  if (paused) {
    parts.push(`paused, ${held.size} new`);
  }
  if (ended) {
    parts.push('its terminal was closed');
  }
  statusLine.textContent = parts.join(' · ');
  const last = Array.from(log.querySelectorAll('.row:not(.child) .name')).slice(-20).map((n) => n.textContent ?? '');
  vscode.postMessage({ type: 'shown', rows: log.childElementCount, held: held.size, last, filter: { ...filter } });
}

window.addEventListener('message', (event: MessageEvent<unknown>) => {
  const m = event.data;
  if (!isToLog(m)) {
    return;
  }
  switch (m.type) {
    case 'reset':
      document.title = m.title;
      entries = [...m.entries];
      held = new Set();
      opened.clear();
      render();
      break;
    case 'entries':
      add(m.entries);
      break;
    case 'ended':
      ended = true;
      status();
      break;
    case 'reveal':
      reveal(m.id);
      break;
  }
});

vscode.postMessage({ type: 'ready' });
