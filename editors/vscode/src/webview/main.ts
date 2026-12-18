// The webview's end: a terminal (surface.ts, on xterm.js today) whose
// input, size and output travel to the extension (vscode/panel.ts) as the
// messages of protocol.ts, which serves it to twk apps (core/shell.ts); what
// it answers and emulates, as the extension says for each app (an `answers`
// message), is its adapter's. Compiled on its own (tsconfig.webview.json)
// as ES modules for the browser, with the pure modules of core/ it takes;
// xterm.js, its fit addon and its image addon are the scripts the page
// loads before it, which only xterm_surface.ts uses. A page made for the twk
// terminal (vscode/terminal_page.ts) loads none of them: this module loads
// the widget's compiled module (twk_surface.ts), and xterm.js's scripts only
// where the widget cannot be made.
import { clipboardAction } from './clipboard_keys.js';
import { colorSchemeOf, sameTheme, terminalTheme } from './theme.js';
import { cellAt } from './pick.js';
import { FromWebview, PlayerControl, PlayerState, isToWebview } from './protocol.js';
import { fontChanged, makeSurface } from './make_surface.js';
import type { TerminalSurface } from './surface.js';
import { CellTools, copyScreenAsGolden } from './cell_tools.js';
import { createDomUi } from './dom_tools.js';
import { TwkSurface, loadTwkModule } from './twk_surface.js';
import { XtermSurface } from './xterm_surface.js';

declare function acquireVsCodeApi(): { postMessage(message: FromWebview): void };

const vscode = acquireVsCodeApi();
const post = (m: FromWebview) => vscode.postMessage(m);
const css = getComputedStyle(document.documentElement);
const color = (name: string, fallback: string) => css.getPropertyValue(name).trim() || fallback;
const currentTheme = () => terminalTheme((name) => css.getPropertyValue(name));
let shown = currentTheme();
const currentScheme = () => colorSchemeOf(document.body.className);
let shownScheme = currentScheme();
const surfaceOptions = {
  fontFamily: color('--vscode-editor-font-family', 'monospace'),
  fontSize: Number.parseInt(color('--vscode-editor-font-size', '14'), 10) || 14,
  theme: shown,
  colorScheme: shownScheme,
};

/** Loads the scripts of xterm.js [urls] names, one after the other, as the page of an xterm.js terminal has them. */
const loadScripts = async (urls: readonly string[]) => {
  const nonce = document.querySelector<HTMLScriptElement>('script[nonce]')?.nonce ?? '';
  for (const src of urls) {
    await new Promise<void>((resolve, reject) => {
      const script = document.createElement('script');
      script.nonce = nonce;
      script.src = src;
      script.onload = () => resolve();
      script.onerror = () => reject(new Error(`xterm.js's ${src} did not load`));
      document.head.append(script);
    });
  }
};

const { dataset } = document.body;
let fellBackBecause: string | undefined;
const term: TerminalSurface = await makeSurface({
  terminal: dataset.terminal === 'twk' ? 'twk' : 'xterm',
  twk: async () => new TwkSurface({ ...surfaceOptions, ambiguousWidth: dataset.ambiguousWidth === '2' ? 2 : 1, screenReader: dataset.screenReader === 'true' }, await loadTwkModule({ loader: dataset.twkLoader ?? '', wasm: dataset.twkWasm ?? '' })),
  xterm: async () => {
    if (dataset.terminal === 'twk') {
      await loadScripts(JSON.parse(dataset.xtermScripts ?? '[]') as string[]);
    }
    return new XtermSurface(surfaceOptions);
  },
  // the notice goes the way an app's notification does: through the extension
  fellBack: (reason) => {
    fellBackBecause = `The twk terminal could not start (${reason}); this terminal is xterm.js.`;
    post({ type: 'request', request: { type: 'notify', title: 'twk terminal', body: fellBackBecause } });
  },
});
if (fellBackBecause) {
  // on the screen too, where a notification dismissed is not to be found again
  term.write(`\x1b[2mtwk: ${fellBackBecause}\x1b[0m\r\n`);
}
// A theme change: VS Code sets the --vscode-* variables again on the root
// element (its style) and the theme's kind on the body (its class); the
// terminal takes the colours, which it answers the apps' OSC 10 and 11
// with from then on.
const followTheme = () => {
  const next = currentTheme();
  if (!sameTheme(shown, next)) {
    shown = next;
    term.setTheme(next);
  }
  // the kind goes to the terminal on its own: an app that set mode 2031 is told of it
  const scheme = currentScheme();
  if (scheme !== shownScheme) {
    shownScheme = scheme;
    term.setColorScheme(scheme);
  }
};
new MutationObserver(followTheme).observe(document.documentElement, { attributes: true, attributeFilter: ['style', 'class'] });
new MutationObserver(followTheme).observe(document.body, { attributes: true, attributeFilter: ['class'] });
const host = document.getElementById('terminal');
if (!host) {
  throw new Error('no #terminal in the page');
}
term.open(host);

// The tools on the cells (cell_tools.ts) are the widget's: xterm.js has no
// cells to give, and VS Code's own menu is left to show there.
let tools: CellTools | undefined;
if (term instanceof TwkSurface) {
  const surface = term;
  tools = new CellTools(surface, createDomUi(() => surface.cellGeometry()), post);
  host.addEventListener('mousemove', (e) => tools?.hover(e.clientX, e.clientY));
  host.addEventListener('mouseleave', () => tools?.leave());
}

/** A size the extension fixed, or null: fitted to the panel. */
let fixed: { columns: number; lines: number } | null = null;
const layout = () => {
  if (fixed) {
    term.resize(fixed.columns, fixed.lines);
  } else {
    term.fit();
  }
};
new ResizeObserver(layout).observe(document.body);

term.onInput((data, binary) => post({ type: 'input', data, binary }));
term.onResize((columns, lines) => post({ type: 'resize', columns, lines }));
term.requests((request) => post({ type: 'request', request }));

// The keys of the extension's commands (twk: Hot Reload, Ctrl+Alt+R;
// Hot Restart, Ctrl+Alt+Shift+R; Cmd on macOS) pass to VS Code's key
// bindings, and so do the clipboard's keys, which the extension serves.
const mac = /Mac|iPhone|iPad/.test(navigator.platform);
term.beforeKey((e) => {
  // Copy the selection and paste: through the extension, which has the
  // editor's clipboard (the page's needs permissions and a focus the
  // iframe may not have). The browser's own paste is stopped, or it pastes
  // a second time.
  const action = clipboardAction({ code: e.code, ctrl: e.ctrlKey, alt: e.altKey, shift: e.shiftKey, meta: e.metaKey }, mac);
  if (action) {
    e.preventDefault();
    if (e.type === 'keydown') {
      const text = term.selection();
      if (action === 'copy') {
        if (text) {
          post({ type: 'request', request: { type: 'clipboard', text } });
        }
      } else {
        post({ type: 'paste' });
      }
    }
    return true;
  }
  return (mac ? e.metaKey && !e.ctrlKey : e.ctrlKey && !e.metaKey) && e.altKey && e.code === 'KeyR';
});

// The pick mode (twk: Pick a Widget, where the app can't pick itself):
// each click on the screen picks its cell, and neither the terminal nor the
// app gets it, nor anything the mouse does until it is released, until the
// extension turns it off; Escape ends it, telling none.
let picking = false;
let pickHeld = false;
const setPicking = (on: boolean) => {
  picking = on;
  host.style.cursor = on ? 'crosshair' : '';
  term.pointerShape(on ? 'crosshair' : null);
  if (!on) {
    tools?.pickEnded();
  }
};
const swallow = (e: Event) => {
  e.preventDefault();
  e.stopImmediatePropagation();
};
host.addEventListener(
  'mousedown',
  (e) => {
    if (!picking) {
      return;
    }
    swallow(e);
    const box = term.cellGeometry();
    const cell = box && cellAt(e.clientX - box.left, e.clientY - box.top, box.width, box.height, box.columns, box.lines);
    if (e.button === 0 && cell) {
      pickHeld = true;
      post({ type: 'picked', cell: { ...cell, cursorY: term.cursorRow() } });
      tools?.picked(cell.x, cell.y);
    }
  },
  true,
);
for (const kind of ['mouseup', 'click', 'mousemove', 'wheel', 'contextmenu'] as const) {
  host.addEventListener(
    kind,
    (e) => {
      if (picking || pickHeld) {
        swallow(e);
        if (kind === 'mouseup') {
          pickHeld = false;
        }
      }
    },
    true,
  );
}
window.addEventListener(
  'keydown',
  (e) => {
    if (picking && e.key === 'Escape') {
      swallow(e);
      setPicking(false);
      post({ type: 'picked', cell: null });
    }
  },
  true,
);

// The bar of a recording played back: from the start, a frame back, play
// or pause, a frame on, and where it is; under the terminal, which keeps
// the recording's size.
let playerBar:
  | { readonly bar: HTMLElement; readonly toggle: HTMLButtonElement; readonly where: HTMLElement; readonly track: HTMLElement; markers: string }
  | undefined;
const showPlayer = (state: PlayerState | null) => {
  if (state === null) {
    playerBar?.bar.remove();
    playerBar = undefined;
    host.style.height = '';
    layout();
    return;
  }
  if (!playerBar) {
    const bar = document.createElement('div');
    bar.style.cssText = 'display:flex;gap:6px;align-items:center;height:28px;padding:0 8px;box-sizing:border-box;font-family:var(--vscode-font-family);font-size:var(--vscode-font-size);color:var(--vscode-foreground);border-top:1px solid var(--vscode-panel-border, transparent)';
    const button = (text: string, title: string, control: PlayerControl) => {
      const b = document.createElement('button');
      b.textContent = text;
      b.title = title;
      b.style.cssText = 'min-width:2.2em;color:var(--vscode-button-foreground);background:var(--vscode-button-background);border:none;cursor:pointer';
      b.addEventListener('click', () => {
        post({ type: 'control', control });
        term.focus();
      });
      bar.append(b);
      return b;
    };
    button('⏮', 'From the start (Home, r)', 'restart');
    button('◀', 'A frame back (Left, ,)', 'back');
    const toggle = button('▶', 'Play or pause (Space)', 'toggle');
    button('▶|', 'A frame on (Right, .)', 'step');
    button('[', 'The marker before (  [  )', 'previousMarker').style.minWidth = '1.6em';
    button(']', 'The next marker (  ]  )', 'nextMarker').style.minWidth = '1.6em';
    button('Test', 'Create a test from this recording (twk test-from-cast)', 'test').style.minWidth = '3.5em';
    button('Keys', 'Type the keys of this recording into the app in a twk terminal', 'input').style.minWidth = '3.5em';
    const where = document.createElement('span');
    where.style.opacity = '0.8';
    // the track: the recording's length, a stop on it for each marker
    const track = document.createElement('div');
    track.style.cssText = 'position:relative;flex:1;min-width:40px;height:100%';
    bar.append(where, track);
    document.body.append(bar);
    host.style.height = 'calc(100% - 28px)';
    playerBar = { bar, toggle, where, track, markers: '' };
  }
  // The labels come from the recording's file: set as text and as a title,
  // never as HTML.
  const markers = state.markers ?? [];
  const key = JSON.stringify([markers, state.duration]);
  if (playerBar.markers !== key) {
    playerBar.markers = key;
    playerBar.track.replaceChildren();
    const line = document.createElement('div');
    line.style.cssText = 'position:absolute;left:0;right:0;top:13px;height:2px;background:var(--vscode-panel-border, currentColor);opacity:0.6';
    playerBar.track.append(line);
    markers.forEach((marker, i) => {
      const b = document.createElement('button');
      b.title = `${i + 1}. ${marker.label} (${marker.time.toFixed(2)} s)`;
      const at = state.duration > 0 ? Math.min(100, (marker.time / state.duration) * 100) : 0;
      b.style.cssText = `position:absolute;top:6px;width:8px;height:16px;margin-left:-4px;padding:0;border:none;cursor:pointer;left:${at}%;background:var(--vscode-charts-yellow, orange)`;
      b.addEventListener('click', () => {
        post({ type: 'marker', marker: i + 1 });
        term.focus();
      });
      playerBar?.track.append(b);
    });
  }
  const reached = state.marker ?? 0;
  const here = markers.length === 0 ? '' : reached === 0 ? ` · marker 0/${markers.length}` : ` · marker ${reached}/${markers.length} ${markers[reached - 1].label}`;
  playerBar.toggle.textContent = state.playing ? '⏸' : '▶';
  playerBar.where.textContent = `frame ${state.frame}/${state.frames} · ${state.time.toFixed(2)} s / ${state.duration.toFixed(2)} s${state.playing ? '' : ' · paused'}${here}`;
};

window.addEventListener('message', (event: MessageEvent<unknown>) => {
  const m = event.data;
  if (!isToWebview(m)) {
    return;
  }
  switch (m.type) {
    case 'output':
      term.write(m.data, () => post({ type: 'written', id: m.id }));
      break;
    case 'size':
      fixed = m.columns && m.lines ? { columns: m.columns, lines: m.lines } : null;
      layout();
      break;
    case 'snapshot': {
      const { buffer, rows, backgrounds } = term.snapshot();
      post({ type: 'snapshot', id: m.id, buffer, rows: [...rows], backgrounds: [...backgrounds] });
      break;
    }
    case 'focus':
      term.focus();
      break;
    case 'font':
      fontChanged(term, m.family, m.size, layout);
      break;
    case 'answers':
      term.configure(m.answers);
      break;
    case 'paste':
      // bracketed when the app asked for it (mode 2004), lines ended by CR
      term.paste(m.text);
      break;
    case 'pick':
      setPicking(m.on);
      break;
    case 'tool':
      // the golden is of the cells either adapter gives; the other tools draw over the widget's
      if (tools) {
        tools.run(m.tool);
      } else if (m.tool === 'golden') {
        copyScreenAsGolden(term, post);
      }
      break;
    case 'player':
      showPlayer(m.state);
      break;
  }
});

layout();
post({ type: 'ready', columns: term.columns, lines: term.lines });
term.focus();
