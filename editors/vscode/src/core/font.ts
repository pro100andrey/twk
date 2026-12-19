// The font of the terminal as VS Code's settings give it: the family and size
// (the editor's where the terminal's are unset), the line height, the letter
// spacing and the weights, which the settings write as numbers, as numbers in
// text, or as `normal` and `bold`. Ligatures (terminal.integrated.fontLigatures)
// are not read: the widget draws a cell at a time. Pure: no vscode.

/** What a terminal's text is drawn in. */
export interface TerminalFont {
  /** A CSS font family list. */
  readonly family: string;
  /** The size in CSS pixels. */
  readonly size: number;
  /** A multiple of the font's own line height. */
  readonly lineHeight: number;
  /** Extra CSS pixels between cells. */
  readonly letterSpacing: number;
  /** The CSS weight of normal text, 1 to 1000. */
  readonly weight: number;
  /** The CSS weight of bold text, 1 to 1000. */
  readonly boldWeight: number;
}

/** A section of VS Code's configuration, as far as the font reads it. */
export interface FontSettings {
  get(key: string): unknown;
}

/** A weight the settings write (`normal`, `bold`, 1 to 1000, as a number or in text) as a number; [fallback] for what is none. */
export function weightOf(value: unknown, fallback: number): number {
  const text = typeof value === 'string' ? value.trim().toLowerCase() : value;
  if (text === 'normal') {
    return 400;
  }
  if (text === 'bold') {
    return 700;
  }
  const n = typeof text === 'string' && /^\d+$/.test(text) ? Number(text) : text;
  return typeof n === 'number' && Number.isInteger(n) && n >= 1 && n <= 1000 ? n : fallback;
}

const positive = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v) && v > 0;

/** The terminal's font from the `terminal.integrated` and `editor` sections of the configuration. */
export function terminalFontOf(terminal: FontSettings, editor: FontSettings): TerminalFont {
  const text = (s: FontSettings, key: string): string => {
    const v = s.get(key);
    return typeof v === 'string' ? v.trim() : '';
  };
  const spacing = terminal.get('letterSpacing');
  return {
    family: text(terminal, 'fontFamily') || text(editor, 'fontFamily') || 'monospace',
    size: [terminal.get('fontSize'), editor.get('fontSize')].find(positive) ?? 14,
    lineHeight: positive(terminal.get('lineHeight')) ? (terminal.get('lineHeight') as number) : 1,
    letterSpacing: typeof spacing === 'number' && Number.isFinite(spacing) && spacing >= 0 ? spacing : 0,
    weight: weightOf(terminal.get('fontWeight'), 400),
    boldWeight: weightOf(terminal.get('fontWeightBold'), 700),
  };
}
