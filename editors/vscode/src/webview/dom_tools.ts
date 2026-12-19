/// <reference lib="dom" />
// What draws the cell tools (cell_tools.ts) in the page: the inspector's tip,
// the right-click menu, the outlines of the frame diff and the find bar. Plain
// DOM over VS Code's theme variables, in one layer over the page that takes
// no pointer events but the menu's and the bar's own. Run in Chrome by
// tool/webview_check.cjs; the logic they serve is held by unit tests.
import { FindBar, MenuEntry, MenuId, ToolsUi, cellRuns } from './cell_tools.js';
import type { CellGeometry } from './surface.js';

/** How long an outline of the frame diff takes to fade, in milliseconds. */
const fadeMs = 700;

const panel = 'background:var(--vscode-menu-background, var(--vscode-editorWidget-background, #252526));color:var(--vscode-menu-foreground, var(--vscode-foreground, #ccc));border:1px solid var(--vscode-menu-border, var(--vscode-widget-border, #454545));font-family:var(--vscode-font-family);font-size:var(--vscode-font-size);box-shadow:0 2px 8px rgba(0,0,0,.4)';

/** The tools' drawing over the page, whose terminal's cells [geometry] says where they are (pixels of the page). */
export function createDomUi(geometry: () => CellGeometry | undefined): ToolsUi & { dispose(): void } {
  const layer = document.createElement('div');
  layer.className = 'twk-tools';
  layer.style.cssText = 'position:fixed;left:0;top:0;width:0;height:0;overflow:visible;z-index:10;pointer-events:none';
  document.body.append(layer);
  const add = <T extends HTMLElement>(element: T, css: string): T => {
    element.style.cssText = css;
    layer.append(element);
    return element;
  };

  // ------------------------------------------------------------------ tip --
  let tip: HTMLElement | undefined;
  const tipUi: Pick<ToolsUi, 'tip' | 'hideTip'> = {
    tip(cell, lines) {
      const box = geometry();
      if (!box) {
        return;
      }
      tip ??= add(document.createElement('div'), `position:fixed;white-space:pre;padding:4px 8px;max-width:60ch;overflow:hidden;${panel}`);
      tip.className = 'twk-cell-tip';
      tip.textContent = lines.join('\n');
      const w = box.width / box.columns;
      const h = box.height / box.lines;
      // under the cell, above it where there is no room, right of the screen's edge kept in
      const left = box.left + cell.x * w;
      const top = box.top + (cell.y + 1) * h + 4;
      tip.style.left = `${Math.max(0, Math.min(left, window.innerWidth - tip.offsetWidth - 4))}px`;
      tip.style.top = `${top + tip.offsetHeight > window.innerHeight ? Math.max(0, box.top + cell.y * h - tip.offsetHeight - 4) : top}px`;
    },
    hideTip() {
      tip?.remove();
      tip = undefined;
    },
  };

  // ----------------------------------------------------------------- menu --
  let menu: HTMLElement | undefined;
  let menuAway: (() => void) | undefined;
  const closeMenu = () => {
    menuAway?.();
    menuAway = undefined;
    menu?.remove();
    menu = undefined;
  };
  const menuUi: Pick<ToolsUi, 'menu'> = {
    menu(x, y, entries: readonly MenuEntry[], choose: (id: MenuId) => void) {
      closeMenu();
      const box = geometry();
      const element = add(document.createElement('div'), `position:fixed;left:${(box?.left ?? 0) + x}px;top:${(box?.top ?? 0) + y}px;padding:4px 0;min-width:180px;pointer-events:auto;${panel}`);
      element.className = 'twk-menu';
      element.setAttribute('role', 'menu');
      for (const entry of entries) {
        if (entry.separator) {
          const line = document.createElement('div');
          line.style.cssText = 'height:1px;margin:4px 0;background:var(--vscode-menu-separatorBackground, #454545)';
          element.append(line);
        }
        const item = document.createElement('button');
        item.type = 'button';
        item.dataset.id = entry.id;
        item.setAttribute('role', entry.checked === undefined ? 'menuitem' : 'menuitemcheckbox');
        if (entry.checked !== undefined) {
          item.setAttribute('aria-checked', String(entry.checked));
        }
        item.disabled = !entry.enabled;
        item.textContent = `${entry.checked === undefined ? '  ' : entry.checked ? '✓ ' : '  '}${entry.label}`;
        item.style.cssText = `display:block;width:100%;text-align:left;white-space:pre;border:none;background:transparent;color:inherit;font:inherit;padding:3px 14px;cursor:${entry.enabled ? 'pointer' : 'default'};opacity:${entry.enabled ? 1 : 0.5}`;
        item.addEventListener('mouseenter', () => {
          if (entry.enabled) {
            item.style.background = 'var(--vscode-menu-selectionBackground, #04395e)';
          }
        });
        item.addEventListener('mouseleave', () => (item.style.background = 'transparent'));
        item.addEventListener('click', () => {
          closeMenu();
          choose(entry.id);
        });
        element.append(item);
      }
      menu = element;
      // kept in the page, then taken away by a click elsewhere, Escape or the page losing focus
      const w = element.offsetWidth;
      const h = element.offsetHeight;
      element.style.left = `${Math.max(0, Math.min(parseFloat(element.style.left), window.innerWidth - w - 2))}px`;
      element.style.top = `${Math.max(0, Math.min(parseFloat(element.style.top), window.innerHeight - h - 2))}px`;
      const away = (e: Event) => {
        if (e.type === 'mousedown' && element.contains(e.target as Node)) {
          return;
        }
        if (e.type === 'keydown' && (e as KeyboardEvent).key !== 'Escape') {
          return;
        }
        closeMenu();
      };
      for (const type of ['mousedown', 'keydown', 'blur', 'wheel'] as const) {
        window.addEventListener(type, away, true);
      }
      menuAway = () => {
        for (const type of ['mousedown', 'keydown', 'blur', 'wheel'] as const) {
          window.removeEventListener(type, away, true);
        }
      };
    },
  };

  // -------------------------------------------------------------- outlines --
  const outlines = new Set<HTMLElement>();
  const outlineUi: Pick<ToolsUi, 'outline' | 'clearOutline'> = {
    outline(cells) {
      const box = geometry();
      if (!box) {
        return;
      }
      const w = box.width / box.columns;
      const h = box.height / box.lines;
      for (const run of cellRuns(cells)) {
        const rect = add(document.createElement('div'), `position:fixed;box-sizing:border-box;left:${box.left + run.x * w}px;top:${box.top + run.y * h}px;width:${run.width * w}px;height:${h}px;border:1px solid var(--vscode-charts-orange, orange);background:rgba(255,165,0,.12)`);
        rect.className = 'twk-diff';
        outlines.add(rect);
        const done = () => {
          rect.remove();
          outlines.delete(rect);
        };
        if (typeof rect.animate === 'function') {
          rect.animate([{ opacity: 1 }, { opacity: 0 }], { duration: fadeMs, easing: 'ease-in' }).onfinish = done;
        } else {
          setTimeout(done, fadeMs);
        }
      }
    },
    clearOutline() {
      outlines.forEach((o) => o.remove());
      outlines.clear();
    },
  };

  // ------------------------------------------------------------------ find --
  let bar: HTMLElement | undefined;
  let count: HTMLElement | undefined;
  const findUi: Pick<ToolsUi, 'showFind' | 'hideFind' | 'findCount'> = {
    showFind(callbacks: FindBar) {
      if (bar) {
        bar.querySelector('input')?.focus();
        return;
      }
      const box = geometry();
      const element = add(document.createElement('div'), `position:fixed;top:${(box?.top ?? 0) + 4}px;right:${Math.max(4, window.innerWidth - ((box?.left ?? 0) + (box?.width ?? window.innerWidth))) + 4}px;display:flex;gap:4px;align-items:center;padding:4px 6px;pointer-events:auto;${panel}`);
      element.className = 'twk-find';
      const input = document.createElement('input');
      input.type = 'text';
      input.placeholder = 'Find';
      input.setAttribute('aria-label', 'Find');
      input.style.cssText = 'width:200px;background:var(--vscode-input-background);color:var(--vscode-input-foreground);border:1px solid var(--vscode-input-border, transparent);font:inherit;padding:2px 4px';
      const flags = { caseSensitive: false, regex: false, wholeWord: false };
      const search = () => callbacks.search(input.value, { ...flags });
      const toggle = (label: string, title: string, key: keyof typeof flags) => {
        const b = document.createElement('button');
        b.type = 'button';
        b.textContent = label;
        b.title = title;
        b.setAttribute('aria-pressed', 'false');
        b.style.cssText = 'min-width:2em;border:1px solid transparent;background:transparent;color:inherit;font:inherit;cursor:pointer';
        b.addEventListener('click', () => {
          flags[key] = !flags[key];
          b.setAttribute('aria-pressed', String(flags[key]));
          b.style.background = flags[key] ? 'var(--vscode-inputOption-activeBackground, #0e639c66)' : 'transparent';
          search();
          input.focus();
        });
        return b;
      };
      const button = (label: string, title: string, action: () => void) => {
        const b = document.createElement('button');
        b.type = 'button';
        b.textContent = label;
        b.title = title;
        b.style.cssText = 'border:none;background:transparent;color:inherit;font:inherit;cursor:pointer';
        b.addEventListener('click', () => {
          action();
          input.focus();
        });
        return b;
      };
      count = document.createElement('span');
      count.style.cssText = 'min-width:6em;text-align:center;opacity:.8';
      count.textContent = '';
      input.addEventListener('input', search);
      input.addEventListener('keydown', (e) => {
        e.stopPropagation();
        if (e.key === 'Enter') {
          e.preventDefault();
          if (e.shiftKey) {
            callbacks.previous();
          } else {
            callbacks.next();
          }
        } else if (e.key === 'Escape') {
          e.preventDefault();
          callbacks.close();
        }
      });
      element.append(
        input,
        toggle('Aa', 'Match case', 'caseSensitive'),
        toggle('ab', 'Match whole word', 'wholeWord'),
        toggle('.*', 'Use regular expression', 'regex'),
        count,
        button('↑', 'Previous match (Shift+Enter)', callbacks.previous),
        button('↓', 'Next match (Enter)', callbacks.next),
        button('✕', 'Close (Escape)', callbacks.close),
      );
      bar = element;
      input.focus();
    },
    hideFind() {
      bar?.remove();
      bar = undefined;
      count = undefined;
    },
    findCount(index, total) {
      if (count) {
        count.textContent = bar?.querySelector('input')?.value === '' ? '' : total === 0 ? 'No results' : `${index + 1} of ${total}`;
      }
    },
  };

  return {
    ...tipUi,
    ...menuUi,
    ...outlineUi,
    ...findUi,
    dispose() {
      closeMenu();
      layer.remove();
    },
  };
}
