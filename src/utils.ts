import {fileURLToPath} from 'url';
import fs from 'fs';
import * as path from 'path';
import * as core from './core.js';
import * as fetch from './fetch.js';

const dirname = path.dirname(fileURLToPath(import.meta.url));

/**
 * Function to read environment variable and return a string value.
 *
 * @param property
 */
export async function readEnv(property: string): Promise<string> {
  if (!/^[A-Za-z0-9_-]+$/.test(property)) {
    return '';
  }
  const property_lc: string = property.toLowerCase();
  const property_uc: string = property.toUpperCase();
  const candidates = [
    property,
    property_lc,
    property_uc,
    property_lc.replace('_', '-'),
    property_uc.replace('_', '-')
  ].filter((value, index, array) => array.indexOf(value) === index);
  return candidates.map(name => process.env[name] || '').find(Boolean) || '';
}

/**
 * Function to get inputs from both with and env annotations.
 *
 * @param name
 * @param mandatory
 */
export async function getInput(
  name: string,
  mandatory: boolean
): Promise<string> {
  const input = core.getInput(name);
  const env_input = await readEnv(name);
  switch (true) {
    case input != '':
      return input;
    case input == '' && env_input != '':
      return env_input;
    case input == '' && env_input == '' && mandatory:
      throw new Error(`Input required and not supplied: ${name}`);
    default:
      return '';
  }
}

/**
 * Function to get manifest URL
 */
export async function getManifestURLS(): Promise<string[]> {
  return [
    'https://raw.githubusercontent.com/shivammathur/setup-php/develop/src/configs/php-versions.json',
    'https://setup-php.com/php-versions.json'
  ];
}

/**
 * Function to parse PHP version.
 *
 * @param version
 */
export async function parseVersion(version: string): Promise<string> {
  switch (true) {
    case /^pre(-installed)?$/.test(version):
      return 'pre';
    case /^(latest|lowest|highest|nightly|master|\d+\.x)$/.test(version): {
      for (const manifestURL of await getManifestURLS()) {
        const {data} = await fetch.fetch(manifestURL);
        if (!data) continue;
        try {
          const resolved: unknown = JSON.parse(data)?.[version];
          if (typeof resolved === 'string' && /^\d+\.\d+$/.test(resolved)) {
            return resolved;
          }
        } catch {
          // A mirror may return an HTML error page with HTTP 200.
          continue;
        }
      }
      const bundled = path.join(dirname, '../src/configs/php-versions.json');
      const fallback = JSON.parse(fs.readFileSync(bundled, 'utf8'))[version];
      if (typeof fallback !== 'string' || !/^\d+\.\d+$/.test(fallback)) {
        throw new Error(`Invalid PHP version: ${version.slice(0, 20)}`);
      }
      core.issueCommand(
        'warning',
        {},
        `Using bundled PHP version manifest: ${version} resolves to ${fallback}`
      );
      return fallback;
    }
    default:
      if (!/^\d+(\.\d+){0,2}$/.test(version)) {
        throw new Error(`Invalid PHP version: ${version.slice(0, 20)}`);
      }
      return version.includes('.')
        ? version.split('.').slice(0, 2).join('.')
        : version + '.0';
  }
}

/**
 * Function to parse ini file.
 *
 * @param ini_file
 */
export async function parseIniFile(ini_file: string): Promise<string> {
  if (/^(production|development|none)$/.test(ini_file)) {
    return ini_file;
  }
  const match = ini_file.match(/php\.ini-(production|development)$/);
  return match ? match[1] : 'production';
}

/**
 * Async foreach loop using modern for...of pattern
 *
 * @param array
 * @param callback
 */
export async function asyncForEach(
  array: Array<string>,
  callback: (
    element: string,
    index: number,
    array: Array<string>
  ) => Promise<void>
): Promise<void> {
  for (const [index, element] of array.entries()) {
    await callback(element, index, array);
  }
}

/**
 * Get color index
 *
 * @param type
 */
export async function color(type: string): Promise<string> {
  switch (type) {
    case 'error':
      return '31';
    default:
    case 'success':
      return '32';
    case 'warning':
      return '33';
  }
}

/**
 * Log to console
 *
 * @param message
 * @param os
 * @param log_type
 */
export async function log(
  message: string,
  os: string,
  log_type: string
): Promise<string> {
  switch (os) {
    case 'win32':
      return (
        'printf "\\033[' +
        (await color(log_type)) +
        ';1m' +
        message +
        ' \\033[0m"'
      );

    case 'linux':
    case 'darwin':
    default:
      return (
        'echo "\\033[' + (await color(log_type)) + ';1m' + message + '\\033[0m"'
      );
  }
}

/**
 * Function to log a step
 *
 * @param message
 * @param os
 */
export async function stepLog(message: string, os: string): Promise<string> {
  switch (os) {
    case 'win32':
      return 'Step-Log "' + escapeForShell(message, os) + '"';
    case 'linux':
    case 'darwin':
      return 'step_log "' + escapeForShell(message, os) + '"';
    default:
      return await log('Platform ' + os + ' is not supported', os, 'error');
  }
}

/**
 * Function to log a result
 * @param mark
 * @param subject
 * @param message
 * @param os
 */
export async function addLog(
  mark: string,
  subject: string,
  message: string,
  os: string
): Promise<string> {
  const sub = escapeForShell(subject, os);
  const msg = escapeForShell(message, os);
  switch (os) {
    case 'win32':
      return `Add-Log "${mark}" "${sub}" "${msg}"`;
    case 'linux':
    case 'darwin':
      return `add_log "${mark}" "${sub}" "${msg}"`;
    default:
      return await log('Platform ' + os + ' is not supported', os, 'error');
  }
}

export function escapeForShell(value: string, os: string): string {
  if (os === 'win32') {
    return value.replace(/[`$"]/g, '`$&');
  }
  return value.replace(/[\\`$"]/g, '\\$&');
}

export function safeArg(value: string, os: string): string {
  if (!/^[a-zA-Z0-9_./:@+,~^-]*$/.test(value)) {
    return '"' + escapeForShell(value, os) + '"';
  }
  return value;
}

export function sanitizeShellInput(value: string, strict = false): string {
  const pattern = strict
    ? /[$`"';|&(){}[\]\\<>*?\n\r\t]/g
    : /[$`"';|&(){}[\]\\\n\r\t]/g;
  return value.replace(pattern, '');
}

/** Batch adjacent unpinned Homebrew installs and retain their fallback commands. */
export function optimizeScript(script: string, os: string): string {
  if (os !== 'darwin') return script;

  // Custom installers include the line that sources their helper.
  const brew =
    /^add_brew_extension (\w+) (?:zend_)?extension$|^\. .+\.sh"?\nadd_\w+ (couchbase|event|gearman|geos|pdo_firebird|(?:pdo_)?sqlsrv|(?:pecl_)?http)$/gm;
  const commands = [...script.matchAll(brew)];
  let result = '';
  let end = 0;
  for (let i = 0; i < commands.length;) {
    const start = commands[i].index;
    result += script.slice(end, start);
    const formulae = new Set<string>();
    let handlers = '';
    do {
      const command = commands[i++];
      const formula =
        command[1] ?? (command[2] === 'http' ? 'pecl_http' : command[2]);
      formulae.add(formula);
      handlers += `\nbrew_extension_reported ${formula} || {\n${command[0]}\n}`;
      end = command.index + command[0].length;
    } while (commands[i]?.index === end + 1);
    result +=
      formulae.size > 1
        ? 'prepare_brew_extensions ' + [...formulae].join(' ') + handlers
        : script.slice(start, end);
  }
  return result + script.slice(end);
}

/**
 * Function to break extension csv into an array
 *
 * @param extension_csv
 */
export async function extensionArray(
  extension_csv: string
): Promise<Array<string>> {
  const extensions: string[] = [];
  let disableAll = false;
  for (const item of extension_csv.split(',')) {
    let extension = item.trim().replace(/^\\\s*/, '');
    if (!/.+-.+\/.+@.+/.test(extension)) {
      extension = extension
        .toLowerCase()
        .replace(/^(:)?(php[-_]|zend )|(-[^-]*)-/, '$1$3');
    }
    if (extension === 'none') disableAll = true;
    else if (extension) extensions.push(extension);
  }
  if (disableAll) extensions.unshift('none');
  return extensions;
}

/**
 * Function to break csv into an array
 *
 * @param values_csv
 * @constructor
 */
export async function CSVArray(values_csv: string): Promise<Array<string>> {
  switch (values_csv) {
    case '':
    case ' ':
      return [];
    default:
      return values_csv
        .split(/,(?=(?:(?:[^"']*["']){2})*[^"']*$)/)
        .map(function (value) {
          return value
            .trim()
            .replace(/^["']|["']$|(?<==)["']/g, '')
            .replace(/=(((?!E_).)*[?{}|&~![()^]+((?!E_).)+)/, "='$1'")
            .replace(/=(.*?)(=.*)/, "='$1$2'")
            .replace(/:\s*["'](.*?)/g, ':$1');
        })
        .filter(Boolean);
  }
}

/**
 * Function to get prefix required to load an extension.
 *
 * @param extension
 */
export async function getExtensionPrefix(extension: string): Promise<string> {
  switch (true) {
    default:
      return 'extension';
    case /xdebug([2-3])?$|opcache|ioncube|eaccelerator/.test(extension):
      return 'zend_extension';
  }
}

/**
 * Function to get the suffix to suppress console output
 *
 * @param os
 */
export async function suppressOutput(os: string): Promise<string> {
  switch (os) {
    case 'win32':
      return ' >$null 2>&1';
    case 'linux':
    case 'darwin':
      return ' >/dev/null 2>&1';
    default:
      return await log('Platform ' + os + ' is not supported', os, 'error');
  }
}

/**
 * Prepare verbose runtime scripts without changing the original sources.
 */
export async function addVerbose(
  run_path: string,
  os: string
): Promise<string> {
  const verbose = await readEnv('verbose');
  process.env['SETUP_PHP_TRACE'] = /^v{2,3}$/.test(verbose)
    ? String(verbose.length - 1)
    : '0';
  if (!/^(true|v{1,3})$/.test(verbose) && process.env['RUNNER_DEBUG'] !== '1') {
    return run_path;
  }
  const extension = await scriptExtension(os);
  const src = path.dirname(path.dirname(run_path));
  const dest = fs.mkdtempSync(src + '-verbose-');
  await fs.promises.cp(src, dest, {recursive: true, dereference: true});
  const scripts = path.join(dest, 'scripts');
  const verbose_run = path.join(scripts, path.basename(run_path));
  const pipe = />[ \t]*(?:\/dev\/null|\$null)[ \t]+2>&1/g;
  for (const file of fs.readdirSync(scripts, {
    recursive: true,
    encoding: 'utf8'
  })) {
    if (!file.endsWith(extension)) continue;
    const filename = path.join(scripts, file);
    const original = fs.readFileSync(filename, 'utf8');
    // PowerShell's success stream also carries function return values.
    let script = original.replace(
      pipe,
      os === 'win32' ? '2>&1 | Out-Host' : ''
    );
    if (filename === verbose_run) {
      script = script.replaceAll(src, dest);
    }
    if (script !== original) fs.writeFileSync(filename, script);
  }
  return verbose_run;
}

/**
 * Function to get script to log unsupported extensions.
 *
 * @param extension
 * @param version
 * @param os
 */
export async function getUnsupportedLog(
  extension: string,
  version: string,
  os: string
): Promise<string> {
  return (
    '\n' +
    (await addLog(
      '$cross',
      extension,
      [extension, 'is not supported on PHP', version].join(' '),
      os
    )) +
    '\n'
  );
}

/**
 * Function to get command to set up tools
 *
 * @param os
 * @param suffix
 */
export async function getCommand(os: string, suffix: string): Promise<string> {
  switch (os) {
    case 'linux':
    case 'darwin':
      return 'add_' + suffix + ' ';
    case 'win32':
      return (
        'Add-' +
        suffix
          .split('_')
          .map((part: string) => part.charAt(0).toUpperCase() + part.slice(1))
          .join('') +
        ' '
      );
    default:
      return await log('Platform ' + os + ' is not supported', os, 'error');
  }
}

/**
 * Function to join strings with space
 *
 * @param str
 */
export async function joins(...str: string[]): Promise<string> {
  return [...str].join(' ');
}

/**
 * Function to get script extensions
 *
 * @param os
 */
export async function scriptExtension(os: string): Promise<string> {
  switch (os) {
    case 'win32':
      return '.ps1';
    case 'linux':
    case 'darwin':
      return '.sh';
    default:
      return await log('Platform ' + os + ' is not supported', os, 'error');
  }
}

/**
 * Function to get script tool
 *
 * @param os
 */
export async function scriptTool(os: string): Promise<string> {
  switch (os) {
    case 'win32':
      return 'pwsh ';
    case 'linux':
    case 'darwin':
      return 'bash ';
    default:
      return await log('Platform ' + os + ' is not supported', os, 'error');
  }
}

/**
 * Function to get script to add tools with custom support.
 *
 * @param pkg
 * @param type
 * @param version
 * @param os
 */
export async function customPackage(
  pkg: string,
  type: string,
  version: string,
  os: string
): Promise<string> {
  const pkg_name: string = pkg.replace(/\d+|(pdo|pecl)[_-]|[_-]db2/, '');
  const script_extension: string = await scriptExtension(os);
  const script: string = path.join(
    dirname,
    '../src/scripts/' + type + '/' + pkg_name + script_extension
  );
  const command: string = await getCommand(os, pkg_name);
  return '\n. ' + safeArg(script, os) + '\n' + command + version;
}

/**
 * Function to extension input for installation from source.
 *
 * @param extension
 * @param prefix
 */
export async function parseExtensionSource(
  extension: string,
  prefix: string
): Promise<string> {
  // Groups: extension, domain url, org, repo, release
  const regex =
    /(\w+)-(\w+:\/\/.{1,253}(?:[.:][^:/\s]{2,63})+\/)?([\w.-]+)\/([\w.-]+)@(.+)/;
  const matches = regex.exec(extension) as RegExpExecArray;
  matches[2] = matches[2] ? matches[2].slice(0, -1) : 'https://github.com';
  return await joins(
    '\nadd_extension_from_source',
    ...matches.splice(1, matches.length),
    prefix
  );
}

const VERSION_INPUT_REGEX =
  /^(latest|lowest|highest|nightly|master|pre|pre-installed|\d+\.x|\d+(\.\d+){0,2})$/;

function validatePHPVersionInput(version: unknown, source: string): string {
  if (typeof version !== 'string' || !VERSION_INPUT_REGEX.test(version)) {
    throw new Error(
      `Invalid PHP version in ${source}: ${typeof version === 'string' ? version.slice(0, 20) : typeof version}`
    );
  }
  return version;
}

/**
 * Read php version from input or file
 */
export async function readPHPVersion(): Promise<string> {
  const version = await getInput('php-version', false);
  if (version) {
    return validatePHPVersionInput(version, 'php-version input');
  }
  const versionFile =
    (await getInput('php-version-file', false)) || '.php-version';
  if (fs.existsSync(versionFile)) {
    const contents: string = fs.readFileSync(versionFile, 'utf8');
    const match = contents.match(
      /^[ \t]*(?:php[ \t]+)?([^\s#]+)[ \t]*(?:#.*)?$/m
    );
    return validatePHPVersionInput(
      match ? match[1] : contents.trim(),
      versionFile
    );
  } else if (versionFile !== '.php-version') {
    throw new Error(`Could not find '${versionFile}' file.`);
  }

  const composerProjectDir = await readEnv('COMPOSER_PROJECT_DIR');
  const composerLock = path.join(composerProjectDir, 'composer.lock');
  if (fs.existsSync(composerLock)) {
    const lockFileContents = JSON.parse(fs.readFileSync(composerLock, 'utf8'));
    /* istanbul ignore next */
    if (lockFileContents['platform-overrides']?.['php']) {
      return validatePHPVersionInput(
        lockFileContents['platform-overrides']['php'],
        'composer.lock platform-overrides.php'
      );
    }
  }

  const composerJson = path.join(composerProjectDir, 'composer.json');
  if (fs.existsSync(composerJson)) {
    const composerFileContents = JSON.parse(
      fs.readFileSync(composerJson, 'utf8')
    );
    /* istanbul ignore next */
    if (composerFileContents['config']?.['platform']?.['php']) {
      return validatePHPVersionInput(
        composerFileContents['config']['platform']['php'],
        'composer.json config.platform.php'
      );
    }
  }

  return 'latest';
}

/**
 * Log to console
 *
 * @param variable
 * @param command
 * @param os
 */
export async function setVariable(
  variable: string,
  command: string,
  os: string
): Promise<string> {
  switch (os) {
    case 'win32':
      return '\n$' + variable + ' = ' + command + '\n';

    case 'linux':
    case 'darwin':
    default:
      return '\n' + variable + '="$(' + command + ')"\n';
  }
}
