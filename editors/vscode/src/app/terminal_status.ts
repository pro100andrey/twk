// What the status bar says of the active twk terminal: its size, profile and
// switches, kept up to date as terminals come and go, are resized, retitled
// or focused.
import { Disposable } from '../core/events';
import { TerminalStatusSink } from './ports';
import { Terminals } from './terminals';

export class TerminalStatus implements Disposable {
  private readonly listening = new Set<Disposable>();

  constructor(
    private readonly terminals: Terminals,
    private readonly sink: TerminalStatusSink,
  ) {
    this.listening.add(terminals.onDidCreate((t) => {
      // the terminal's own subscriptions go with it
      const own: Disposable[] = [
        t.onDidRetitle(() => this.refresh()),
        t.onDidDispose(() => {
          own.forEach((d) => {
            d.dispose();
            this.listening.delete(d);
          });
          this.refresh();
        }),
        t.view.onDidChangeActive(() => this.refresh()),
      ];
      own.forEach((d) => this.listening.add(d));
      this.refresh();
    }));
  }

  /** Shows the active terminal (the panel focused, else the newest), or nothing where none is open. */
  refresh(): void {
    const open = this.terminals.all().filter((t) => !t.isClosed);
    const t = open.find((o) => o.view.isActive) ?? open.at(-1);
    if (t === undefined) {
      this.sink.show(undefined);
    } else {
      const where = t.cwd === undefined ? '' : ` The app's directory: ${t.cwd}.`;
      this.sink.show(t.statusText(), `${t.name}: the size, the profile and the switches of the twk terminal. Click to choose the capabilities.${where}`);
    }
  }

  dispose(): void {
    this.listening.forEach((d) => d.dispose());
  }
}
