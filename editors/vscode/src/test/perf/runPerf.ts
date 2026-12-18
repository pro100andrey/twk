// Starts the frame gate's harness (frames.ts) in a headed VS Code of its own:
// a copy of runTest.ts with the harness as the extension's tests. Not in any
// gate; doc/internals/perf/vscode-frames.md says how to run it.
//
//   TWK_PERF_WORKLOADS=<dir of <load>.bin/.idx> TWK_PERF_OUT=<result.json> \
//   VSCODE_EXECUTABLE=/opt/visual-studio-code/code TWK_VSCODE_TEST_DIR=<scratch> \
//   taskset -c 0-10,12-22 node out/test/perf/runPerf.js
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';

import { runTests } from '@vscode/test-electron';

async function main(): Promise<void> {
  const extensionDevelopmentPath = path.resolve(__dirname, '../../..');
  const scratch = process.env.TWK_VSCODE_TEST_DIR ?? path.join(os.tmpdir(), 'twk-vscode-perf');
  const workspace = path.resolve(extensionDevelopmentPath, '../../packages/twk');
  const userData = path.join(scratch, 'user-data');
  // the window as large as the display, so that the 120 x 50 screen is all on show
  fs.mkdirSync(path.join(userData, 'User'), { recursive: true });
  fs.writeFileSync(
    path.join(userData, 'User', 'settings.json'),
    JSON.stringify({ 'window.newWindowDimensions': 'maximized', 'window.restoreFullscreen': false, 'window.titleBarStyle': 'native', 'workbench.startupEditor': 'none', 'telemetry.telemetryLevel': 'off' }),
  );
  await runTests({
    extensionTestsEnv: { TWK_VSCODE_USER_DATA: userData },
    vscodeExecutablePath: process.env.VSCODE_EXECUTABLE || undefined,
    extensionDevelopmentPath,
    extensionTestsPath: path.resolve(__dirname, './index'),
    launchArgs: [
      workspace,
      '--disable-extensions',
      '--remote-debugging-port=0',
      '--disable-workspace-trust',
      '--skip-welcome',
      '--skip-release-notes',
      `--user-data-dir=${userData}`,
      `--extensions-dir=${path.join(scratch, 'extensions')}`,
    ],
  });
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
