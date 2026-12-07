// A test made of a recording: `twk test-from-cast <file.cast>`, run in the
// recording's project (the nearest pubspec.yaml, else its directory) as
// every other twk command of the editor is (twk_command.ts). The test is
// twk_dev's to write, from the recording's markers or, where it has none,
// its last screen; this runs it and reads which files it wrote.
import * as path from 'node:path';

import { TwkCommandDeps, runTwk } from './twk_command';

export interface CastTestsDeps extends TwkCommandDeps {
  /** The directory of the nearest pubspec.yaml above [file], where there is one. */
  projectOf(file: string): string | undefined;
  /** How long after SIGTERM before SIGKILL; see [TwkRunOptions.graceMs]. */
  readonly graceMs?: number;
}

/** What `twk test-from-cast` came to. */
export interface CastTestResult {
  /** The test it wrote, absolute; undefined where it wrote none. */
  readonly test?: string;
  /** The recording beside the test (a copy of it, or the file itself). */
  readonly cast?: string;
  /** What it said besides that (the reasons of a failure, the notes of a recording it could not check whole). */
  readonly said: string;
  /** Why no test was written. */
  readonly error?: string;
  /**
   * Why the screen files of the test were not written, where the test was:
   * twk writes the test, then runs it once to write them, and ends with 1
   * where the project has no twk_test dev dependency or that run fails,
   * the test left in place.
   */
  readonly goldens?: string;
  readonly cancelled: boolean;
  /** Whether it ran none, as one was running on this recording already. */
  readonly busy?: boolean;
}

// twk writes `wrote <test> and <cast>` (paths relative to the project, as p.relative prints them); the test ends in _test.dart, the recording in .cast, so a ' and ' in a name does not split it
const WROTE = /^wrote (.+?_test\.dart) and (.+\.cast)$/;

export class CastTests {
  private readonly running = new Set<string>();
  private readonly active = new Set<AbortController>();

  constructor(private readonly deps: CastTestsDeps) {}

  /** Cancels any running `twk test-from-cast` commands. */
  dispose(): void {
    for (const c of this.active) {
      c.abort();
    }
    this.active.clear();
  }

  /** Whether a test of [file] is being written (one run per file at a time: they write the same files). */
  isRunning(file: string): boolean {
    return this.running.has(path.resolve(file));
  }

  /** Makes a test of [file]; [cancel] ends the command and what it started. */
  async create(file: string, cancel?: AbortSignal): Promise<CastTestResult> {
    if (this.isRunning(file)) {
      return { said: '', error: 'already writing a test of this recording', cancelled: false, busy: true };
    }
    const cwd = this.deps.projectOf(file) ?? path.dirname(file);
    const key = path.resolve(file);
    this.running.add(key);
    const owned = new AbortController();
    const forward = () => owned.abort();
    if (cancel?.aborted) {
      owned.abort();
    } else {
      cancel?.addEventListener('abort', forward, { once: true });
    }
    this.active.add(owned);
    let run;
    try {
      run = await runTwk(this.deps, ['test-from-cast', file], { cwd, label: 'test-from-cast', echo: true, cancel: owned.signal, graceMs: this.deps.graceMs, timeoutMs: 120_000 });
    } finally {
      cancel?.removeEventListener('abort', forward);
      this.active.delete(owned);
      this.running.delete(key);
    }
    const lines = run.output.split(/\r?\n/).filter((l) => l.trim() !== '');
    // `wrote <test> and <cast>`, both relative to the project
    const wrote = lines.map((l) => WROTE.exec(l)).find((m) => m !== null);
    const said = lines.filter((l) => !WROTE.test(l)).join('\n');
    const why = run.problems[0] ? `cannot start ${this.deps.command()[0]}: ${run.problems[0].message}` : run.timedOut ? 'timed out' : said || `exit ${run.exit.signal ?? run.exit.code}`;
    if (wrote && !run.cancelled) {
      const files = { test: path.resolve(cwd, wrote[1]), cast: path.resolve(cwd, wrote[2]), said, cancelled: false };
      return run.exit.code === 0 ? files : { ...files, goldens: why };
    }
    return { said, error: why, cancelled: run.cancelled };
  }
}
