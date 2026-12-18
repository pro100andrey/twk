// A twk terminal: a [TerminalView] that a [TerminalShell] of its own
// serves, to the app of one run or debug session (or, opened by itself,
// to an app started anywhere with its TWK_SHELL). Its title says what it
// is for, the size, the capabilities, the switches on and whether an app
// has it. As each app is taken it is welcomed with what the settings'
// capabilities make of the environment and of what the terminal declares,
// and its view answers and emulates as they say; what the app asks of the
// editor through it (a notification, progress, the clipboard, a link) goes
// to the [Desktop].
import * as os from 'os';
import * as path from 'path';

import { Answers, TerminalKind, answersOf, declarationOf, describeChoice, environmentOf } from '../core/capabilities';
import { TerminalRequest, fileLinkOf, isSafeLink, localPathOf, titleText } from '../core/emulation';
import { Disposable, Emitter } from '../core/events';
import { isInside, packageFileOf } from '../core/project';
import { ShellOptions, TerminalPane, TerminalShell, Welcome } from '../core/shell';
import { describeSwitches, switchEnvironment } from '../core/switches';
import { CellToolName } from '../webview/protocol';
import { Desktop, Log, Output, PickedCell, Screen, Settings, Snapshot, TerminalView } from './ports';

/** What a twk terminal gives its shell: what an app is welcomed with, and what follows from an app's coming and going. */
export type ShellServes = Pick<ShellOptions, 'welcome' | 'onEvent'>;

/** Starts a shell serving [pane]: core's TerminalShell.start with the platform's options, or a fake. */
export type ShellStarter = (pane: TerminalPane, serves: ShellServes) => Promise<TerminalShell>;

export interface TerminalDeps {
  readonly view: TerminalView;
  readonly startShell: ShellStarter;
  readonly settings: Settings;
  readonly log: Log;
  readonly desktop: Desktop;
  /** The directory the app runs in: the files its output names relative to it are looked for there. */
  readonly cwd?: string;
}

/**
 * [text] without the sequences that begin and end a bracketed paste: one in
 * the clipboard would end the app's paste early and hand the rest to it as keys.
 */
export function withoutPasteMarkers(text: string): string {
  let t = text;
  for (let before = ''; before !== t; ) {
    before = t;
    t = t.replace(/\x1b\[20[01]~/g, '');
  }
  return t;
}

export class TwkTerminal implements TerminalPane, Screen {
  shell: TerminalShell | undefined;
  readonly view: TerminalView;
  private disposing: Promise<void> | undefined;
  private readonly disposed = new Emitter<void>();
  /** Fires once it was disposed: closed, its shell stopped. */
  readonly onDidDispose = this.disposed.event;
  private readonly inputs = new Emitter<Uint8Array>();
  /** What the terminal sends, keys and answers alike: whether an app has it or not. */
  readonly onDidInput = this.inputs.event;
  private readonly outputs = new Emitter<Output>();
  /** What was written to its view: the app's bytes (the lost ones too), or a line of the extension's. */
  readonly onDidOutput = this.outputs.event;
  private readonly appStarts = new Emitter<void>();
  /** An app took it. */
  readonly onDidAppStart = this.appStarts.event;
  private readonly notes = new Emitter<string>();
  /** An app came or went, its size changed: said for the sequence log. */
  readonly onDidNote = this.notes.event;
  private readonly resizes = new Emitter<void>();
  /** Its view's size changed. */
  readonly onDidResize = this.resizes.event;
  private readonly retitles = new Emitter<void>();
  /** Its title (size, capabilities, switches, an app there or not) may have changed. */
  readonly onDidRetitle = this.retitles.event;
  /** Whether a line written now is the extension's ([say]), not the app's. */
  private saying = false;
  /** Whether its session is recorded: its title says so. */
  private recorded = false;
  private readonly reloads = new Emitter<void>();
  /** Its view came back empty; the app was told the size again, and is to paint all of itself. */
  readonly onDidReload = this.reloads.event;
  private readonly picks = new Emitter<PickedCell | null>();
  /** A click on its view picked a cell, or (null) the pick ended with none ([pick]). */
  readonly onDidPick = this.picks.event;
  private readonly listening: Disposable[];
  /** What its view answers for the app taken last: given again to a view that came back empty. */
  private answering: Answers | undefined;
  /** What draws and emulates its view, as the settings said when it was made. */
  private readonly kind: TerminalKind;
  /** What ends the app it serves once it is closed, before its shell stops ([endsWith]). */
  private readonly enders = new Set<() => Promise<void>>();

  constructor(
    /** What it is for: the file of the app it runs, or "twk". */
    readonly name: string,
    private readonly deps: TerminalDeps,
  ) {
    this.view = deps.view;
    this.kind = deps.settings.capabilities().capabilities.terminal;
    this.listening = [
      this.view.onInput((bytes) => {
        this.inputs.fire(bytes);
        this.shell?.input(bytes);
      }),
      this.view.onResize(() => {
        this.shell?.resized();
        this.retitle();
        this.resizes.fire();
      }),
      this.view.onRequest((r) => this.request(r)),
      this.view.onPick((cell) => this.picks.fire(cell)),
      this.view.onPaste(() => void this.paste()),
      this.view.onReload(() => {
        // the new view knows neither the size fixed for it nor what it
        // showed, nor what to answer
        if (this.answering) {
          this.view.answer(this.answering);
        }
        this.applyFont();
        this.applySize();
        this.retitle();
        this.shell?.resized();
        this.reloads.fire();
      }),
      this.view.onClose(() => void this.dispose()),
    ];
  }

  get columns(): number {
    return this.view.columns;
  }

  get lines(): number {
    return this.view.lines;
  }

  /** Whether its view was closed. */
  get isClosed(): boolean {
    return this.view.isClosed;
  }

  /** Its shell's address, as TWK_SHELL in an app's environment holds it; once started. */
  get variable(): string {
    if (!this.shell) {
      throw new Error('the twk terminal serves nothing yet');
    }
    return this.shell.variable;
  }

  /** Whether an app has it now (connected through its TWK_SHELL). */
  get hasApp(): boolean {
    return this.shell?.serving ?? false;
  }

  reveal(): void {
    this.view.reveal();
  }

  /** The title its app set (OSC 0 or 2), '' for none. */
  private appTitle = '';
  /** The directory its app told (OSC 7) where it is of this machine. */
  cwd: string | undefined;

  /** The title for its view now. */
  title(): string {
    const { size, choice, switches } = this.facts();
    const on = switches === '' ? '' : ` + ${switches}`;
    const app = this.hasApp ? '' : ' (waiting)';
    const recording = this.recorded ? ' · ● recording' : '';
    const says = this.appTitle === '' ? '' : `: ${this.appTitle}`;
    return `${this.name}${says} · ${size} · ${choice}${on}${app}${recording}`;
  }

  /** What the title and the status bar both say: the size, the capabilities, the switches on ('' for none). */
  private facts(): { size: string; choice: string; switches: string } {
    return {
      size: `twk ${this.columns}x${this.lines}`,
      choice: describeChoice(this.deps.settings.capabilities()),
      switches: describeSwitches(this.deps.settings.switches()),
    };
  }

  /** Has its title say it is recorded, or not. */
  setRecorded(on: boolean): void {
    this.recorded = on;
    this.retitle();
  }

  /** Titles its view as it is now (the settings' capabilities and switches among it). */
  retitle(): void {
    this.view.setTitle(this.title());
    this.retitles.fire();
  }

  /** What the status bar says of it: `twk 44x7 · xterm.js · overlay` (the size, the capabilities, the switches on). */
  statusText(): string {
    const { size, choice, switches } = this.facts();
    return `${size} · ${choice}${switches === '' ? '' : ` · ${switches}`}`;
  }

  /**
   * Gives its view the font of VS Code's terminal, where it is the twk
   * widget (an xterm.js terminal keeps the editor's font, as it always did).
   */
  applyFont(): void {
    if (this.kind === 'twk' && !this.isClosed) {
      this.view.font(this.deps.settings.font());
    }
  }

  /** Starts serving, once the view told its size. */
  async start(): Promise<void> {
    await this.view.ready;
    this.applyFont();
    this.applySize();
    this.retitle();
    this.shell = await this.deps.startShell(this, {
      welcome: () => this.welcome(),
      onEvent: (event) => {
        const said = event === 'connected' ? 'an app connected' : 'the app went away';
        // what the app told of itself goes with it
        this.appTitle = '';
        this.cwd = undefined;
        this.deps.log.appendLine(`twk terminal ${this.name}: ${said}`);
        if (event === 'connected') {
          this.appStarts.fire();
        }
        this.notes.fire(event === 'connected' ? `${said}, welcomed at ${this.columns}x${this.lines}` : said);
        if (event === 'disconnected') {
          this.say('\r\n\x1b[2mtwk: the app went away\x1b[0m\r\n');
          // its progress goes with it
          this.deps.desktop.progress(this, this.name, 0, null);
        }
        this.retitle();
      },
    });
    if (this.isClosed) {
      await this.dispose();
      throw new Error('the twk terminal was closed before it was ready');
    }
  }

  /**
   * An app is taken: its view set to answer and emulate as the settings'
   * capabilities say, before the app's first bytes reach it, and what the
   * app is welcomed with: their environment with the switches' settings
   * over it, and what they declare.
   */
  private welcome(): Welcome {
    const { capabilities } = this.deps.settings.capabilities();
    this.answering = answersOf(capabilities, this.deps.settings.ambiguousWidth());
    this.view.answer(this.answering);
    return {
      environment: { ...environmentOf(capabilities), ...switchEnvironment(this.deps.settings.switches()) },
      declares: declarationOf(capabilities),
    };
  }

  /** Pastes the clipboard's text into the terminal, for the app to read as typed. */
  private async paste(): Promise<void> {
    let text: string;
    try {
      text = withoutPasteMarkers(await this.deps.desktop.readClipboard());
    } catch (e) {
      this.deps.log.appendLine(`twk terminal ${this.name}: the clipboard could not be read: ${e instanceof Error ? e.message : String(e)}`);
      this.notes.fire('the clipboard could not be read');
      return;
    }
    if (text && !this.view.isClosed) {
      this.view.paste(text);
    }
  }

  /** What the app asked of the editor, as its view passed it on; a link only of the kinds that may be opened (the web, mail, a file of a workspace folder), whatever the view says. */
  private request(r: TerminalRequest): void {
    const { desktop } = this.deps;
    switch (r.type) {
      case 'notify':
        desktop.notify(this.name, r.title, r.body);
        break;
      case 'progress':
        desktop.progress(this, this.name, r.state, r.percent);
        break;
      case 'clipboard':
        desktop.writeClipboard(r.text);
        break;
      case 'openLink':
        if (isSafeLink(r.uri)) {
          desktop.openLink(r.uri);
        } else {
          const file = fileLinkOf(r.uri);
          if (file && inFolders(file.path, desktop.workspaceFolders(), desktop)) {
            desktop.openFile(file.path, file.line, file.column);
          }
        }
        break;
      case 'openFile':
        this.openFile(r.path, r.line, r.column);
        break;
      case 'title':
        this.appTitle = titleText(r.title);
        this.retitle();
        break;
      case 'cwd': {
        const dir = localPathOf(r.uri, os.hostname());
        if (dir !== undefined && dir !== this.cwd) {
          this.cwd = dir;
          this.retitles.fire();
        }
        break;
      }
    }
  }

  /**
   * Opens the file the output named as [text] (relative to the app's directory, or `package:`, through the nearest `.dart_tool/package_config.json`
   * above it), where it is a file of a workspace folder; else says why not in the log.
   */
  private openFile(text: string, line: number, column: number): void {
    const { desktop, log } = this.deps;
    const refuse = (why: string) => log.appendLine(`twk terminal ${this.name}: ${text} is not opened: ${why}`);
    const cwd = this.deps.cwd;
    let file: string | undefined;
    if (text.startsWith('package:')) {
      if (cwd === undefined) {
        return refuse('the directory of the app is not known');
      }
      for (let dir = cwd; file === undefined; dir = path.dirname(dir)) {
        const config = desktop.readText(path.join(dir, '.dart_tool', 'package_config.json'));
        if (config !== undefined) {
          file = packageFileOf(text, config, path.join(dir, '.dart_tool'));
          break;
        }
        if (path.dirname(dir) === dir) {
          break;
        }
      }
      if (file === undefined) {
        return refuse('no package configuration names it');
      }
    } else if (path.isAbsolute(text)) {
      file = text;
    } else if (cwd !== undefined) {
      file = path.resolve(cwd, text);
    } else {
      return refuse('the directory of the app is not known');
    }
    if (!inFolders(file, desktop.workspaceFolders(), desktop)) {
      return refuse('it is not a file of a workspace folder');
    }
    desktop.openFile(file, line, column);
  }

  /** Has each click on its view pick a cell ([onDidPick]) in place of reaching the app, until told off or Escape; or not. */
  pick(on: boolean): void {
    if (!this.isClosed) {
      this.view.pick(on);
    }
  }

  /**
   * Runs a tool of the cells in its view, as its menu's entry does: the golden
   * on either terminal (it is the clipboard's next text), the cell inspector
   * and the frame diff on the twk widget's alone, which has the cells to draw
   * on (an Error says so on xterm.js's). Settles false where the tool went to nobody: the
   * terminal closed, or its webview closed or not loaded.
   */
  tool(tool: CellToolName): Promise<boolean> {
    if (this.isClosed) {
      return Promise.resolve(false);
    }
    if (tool !== 'golden' && this.kind !== 'twk') {
      throw new Error(`the ${tool === 'diff' ? 'frame diff' : 'cell inspector'} is of the twk widget: choose the profile twk (twk: Choose twk Terminal Capabilities)`);
    }
    return this.view.tool(tool);
  }

  /** Writes a line of the extension's to the terminal (dim). */
  say(text: string): void {
    this.saying = true;
    try {
      this.shell?.say(text);
    } finally {
      this.saying = false;
    }
  }

  /** Applies the size the settings fix, or fits the view. */
  applySize(): void {
    const { columns, lines } = this.deps.settings.size();
    this.view.fixSize(columns, lines);
  }

  write(bytes: Uint8Array): Promise<void> {
    this.outputs.fire({ bytes, fromApp: !this.saying });
    return this.view.write(bytes);
  }

  snapshot(): Promise<Snapshot> {
    return this.view.snapshot();
  }

  /** Types [text] as if from the keyboard: what its view sends. */
  type(text: string): void {
    const bytes = Buffer.from(text, 'utf8');
    this.inputs.fire(bytes);
    this.shell?.input(bytes);
  }

  /**
   * Has [end] end the app it serves once it is closed, awaited before its
   * shell stops: ended while the terminal still has it, the app puts the
   * terminal back and ends as on SIGTERM; the shell stopped first, its twk
   * throws on the connection lost (`TerminalException`), where a debugger
   * stops.
   */
  endsWith(end: () => Promise<void>): Disposable {
    this.enders.add(end);
    return { dispose: () => this.enders.delete(end) };
  }

  /** Ends its app ([endsWith]), stops serving and closes the view; once, however often it is called. */
  dispose(): Promise<void> {
    this.disposing ??= this.disposeOnce();
    return this.disposing;
  }

  private async disposeOnce(): Promise<void> {
    this.view.close();
    this.listening.forEach((d) => d.dispose());
    await Promise.allSettled([...this.enders].map((end) => end()));
    this.enders.clear();
    await this.shell?.stop();
    this.shell = undefined;
    this.disposed.fire();
    this.disposed.dispose();
    [this.inputs, this.reloads, this.picks, this.outputs, this.appStarts, this.notes, this.resizes, this.retitles].forEach((e) => e.dispose());
  }
}

/**
 * Whether [file], absolute, is in one of the [folders] (or is one): by the real
 * paths of both (a link inside a folder to a place outside it is outside),
 * their case ignored where [fs] says names fold it. A [file] with no real path
 * is in none.
 */
export function inFolders(file: string, folders: readonly string[], fs: Pick<Desktop, 'realPath' | 'foldsCase'>): boolean {
  const real = fs.realPath(path.resolve(file));
  if (real === undefined) {
    return false;
  }
  const norm = (p: string): string => (fs.foldsCase ? p.toLowerCase() : p);
  const target = norm(real);
  return folders.some((folder) => {
    const resolved = path.resolve(folder);
    return isInside(norm(fs.realPath(resolved) ?? resolved), target);
  });
}
