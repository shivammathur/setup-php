import {fileURLToPath} from 'url';
import path from 'path';
import {exec} from '@actions/exec';
import fs from 'fs';
import * as config from './config.js';
import * as core from './core.js';
import * as coverage from './coverage.js';
import * as extensions from './extensions.js';
import * as tools from './tools.js';
import * as utils from './utils.js';

const dirname = path.dirname(fileURLToPath(import.meta.url));

/**
 * Build the script
 *
 * @param os
 */
export async function getScript(os: string): Promise<string> {
  const url = 'https://setup-php.com/sponsor';
  const extension = await utils.scriptExtension(os);
  const scripts = path.join(dirname, '../src/scripts');
  const script_path = path.join(scripts, os + extension);
  const run_path = path.join(scripts, 'run' + extension);
  const extension_csv: string = utils.sanitizeShellInput(
    await utils.getInput('extensions', false),
    true
  );
  const ini_values_csv: string = await utils.getInput('ini-values', false);
  const coverage_driver: string = await utils.getInput('coverage', false);
  const tools_csv: string = await utils.getInput('tools', false);
  const version: string = await utils.parseVersion(
    await utils.readPHPVersion()
  );
  const ini_file: string = await utils.parseIniFile(
    await utils.getInput('ini-file', false)
  );
  const prefetch: string[] = [];
  const tool_script = await tools.addTools(tools_csv, version, os, prefetch);
  let script = `. ${utils.safeArg(script_path, os)} '${version}' ${ini_file}`;
  if (os === 'win32' && prefetch.length) {
    script +=
      ' -ToolUrls ' + prefetch.map(url => utils.safeArg(url, os)).join(',');
  }
  if (extension_csv) {
    script += utils.optimizeScript(
      await extensions.addExtension(extension_csv, version, os),
      os
    );
  }
  script += tool_script;
  if (coverage_driver) {
    script += await coverage.addCoverage(coverage_driver, version, os);
  }
  if (ini_values_csv) {
    script += await config.addINIValues(ini_values_csv, os);
  }
  script += '\n' + (await utils.stepLog(`Sponsor setup-php`, os));
  script += '\n' + (await utils.addLog('$tick', 'setup-php', url, os));

  fs.writeFileSync(run_path, script, {mode: 0o755});

  return await utils.addVerbose(run_path, os);
}

/**
 * Function to set environment variables based on inputs.
 */
export async function setEnv(): Promise<void> {
  process.env['fail_fast'] = await utils.getInput('fail-fast', false);
  process.env['GITHUB_TOKEN'] ??= await utils.getInput('github-token', false);
}

/**
 * Run the script
 */
export async function run(): Promise<void> {
  await setEnv();
  const os: string = process.platform;
  const tool = await utils.scriptTool(os);
  const run_path = await getScript(os);
  await exec(tool, [run_path]);
}

// call the run function
(async () => {
  await run();
})().catch(error => {
  core.setFailed(error.message);
});
