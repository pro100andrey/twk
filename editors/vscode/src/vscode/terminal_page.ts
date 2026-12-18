// The HTML of a twk terminal's webview page, pure: panel.ts gives it the
// webview's resource paths. Nothing here imports vscode, so the unit tests
// read the page it makes.
import { TerminalKind } from '../core/capabilities';
import { escapeHtml } from '../core/html';

/** The files of xterm.js the page loads as scripts, in the order they are loaded: the library, then its fit and image addons. */
export const xtermScripts: readonly (readonly string[])[] = [
  ['node_modules', '@xterm', 'xterm', 'lib', 'xterm.js'],
  ['node_modules', '@xterm', 'addon-fit', 'lib', 'addon-fit.js'],
  ['node_modules', '@xterm', 'addon-image', 'lib', 'addon-image.js'],
];

/** What the page is made of: the webview's CSP source, how it names a file of the extension, the nonce of its scripts and what draws the terminal. */
export interface TerminalPage {
  readonly cspSource: string;
  /** The webview URI of a file of the extension, by its path segments. */
  readonly uri: (...path: string[]) => string;
  readonly nonce: string;
  readonly terminal: TerminalKind;
  /** What an ambiguous-width character takes in the widget; the widget takes it at its construction, so it is the page's. */
  readonly ambiguousWidth: 1 | 2;
  /** Whether the widget keeps the mirror of its rows for a screen reader (VS Code's editor.accessibilitySupport is on); fixed at its construction too. */
  readonly screenReader?: boolean;
}

/**
 * The page. For terminal 'xterm': xterm.js and its addons, then the
 * webview's module. The image addon decodes sixel in WebAssembly
 * ('wasm-unsafe-eval') and iTerm2's images through blob: URLs. For 'twk':
 * the webview's module alone, told where the widget's files are
 * (out/media/terminal/, compiled by dart2wasm) and where xterm.js's are, to
 * load when the widget cannot (webview/main.ts); `connect-src` is what the
 * fetch of the wasm, which the module compiles as it streams, needs.
 */
export function terminalPage({ cspSource, uri, nonce, terminal, ambiguousWidth, screenReader = false }: TerminalPage): string {
  const twk = terminal === 'twk';
  const attributes = twk
    ? ` data-terminal="twk" data-ambiguous-width="${ambiguousWidth}" data-screen-reader="${screenReader}" data-twk-loader="${escapeHtml(uri('out', 'media', 'terminal', 'terminal.mjs'))}" data-twk-wasm="${escapeHtml(uri('out', 'media', 'terminal', 'terminal.wasm'))}" data-xterm-scripts="${escapeHtml(JSON.stringify(xtermScripts.map((p) => uri(...p))))}"`
    : '';
  const scripts = twk ? '' : xtermScripts.map((p) => `<script nonce="${nonce}" src="${uri(...p)}"></script>\n`).join('');
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src ${cspSource} 'unsafe-inline'; script-src 'nonce-${nonce}' 'wasm-unsafe-eval' ${cspSource}; img-src ${cspSource} blob: data:; font-src ${cspSource};${twk ? ` connect-src ${cspSource};` : ''}">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<link rel="stylesheet" href="${uri('node_modules', '@xterm', 'xterm', 'css', 'xterm.css')}">
<style>html, body { height: 100%; margin: 0; padding: 0; overflow: hidden; } #terminal { height: 100%; padding: 4px; box-sizing: border-box; }</style>
</head>
<body${attributes}>
<div id="terminal"></div>
${scripts}<script nonce="${nonce}" type="module" src="${uri('out', 'media', 'webview', 'main.js')}"></script>
</body>
</html>`;
}
