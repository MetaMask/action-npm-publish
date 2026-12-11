const { execFile } = require('child_process');
const { mkdir, mkdtemp, readFile, writeFile } = require('fs/promises');
const os = require('os');
const path = require('path');
const { test } = require('tapzero');
const { promisify } = require('util');

const packageJson = require('../package.json');

const { devDependencies } = packageJson;

const execFileAsync = promisify(execFile);
const SCRIPTS = path.resolve(__dirname, '../scripts');

/**
 * Run a script from the `scripts` directory, whether it fails or not.
 *
 * @param {string} script - The file name of the script.
 * @param {Record<string, string>} env - The environment variables to set, in
 * addition to the ones of this process (the scripts need `PATH`).
 * @param {string} [binDirectory] - A directory to put at the start of `PATH`,
 * e.g., with a fake `npm`.
 * @returns {Promise<{ code: number, stdout: string }>} The exit code and the
 * standard output of the script.
 */
async function run(script, env = {}, binDirectory = undefined) {
  /* eslint-disable n/no-process-env */
  const pathValue = binDirectory
    ? `${binDirectory}${path.delimiter}${process.env.PATH}`
    : process.env.PATH;

  try {
    const { stdout } = await execFileAsync(path.join(SCRIPTS, script), [], {
      env: { ...process.env, PATH: pathValue, ...env },
    });
    return { code: 0, stdout };
  } catch (error) {
    return { code: error.code, stdout: error.stdout };
  }
  /* eslint-enable n/no-process-env */
}

/**
 * Get the directory with a fake `npm`, which the scripts use to look up what is
 * published. The fake only handles `npm view <spec>`.
 *
 * @param {boolean} published - Whether the package has been published before,
 * in version `0.9.0`. If it's not, `npm view` fails for every spec.
 * @returns {string} The path of the directory.
 */
function getFakeNpm(published) {
  return path.join(
    __dirname,
    'fixtures',
    published ? 'npm-published' : 'npm-new',
  );
}

/**
 * Create a new, empty directory for tarballs.
 *
 * @returns {Promise<string>} The path of the directory.
 */
async function createDirectory() {
  return await mkdtemp(path.join(os.tmpdir(), 'tarballs-'));
}

/**
 * Create a tarball in the same layout as `yarn pack`.
 *
 * @param {string} directory - The directory to create the tarball in.
 * @param {{ name: string, version: string, [key: string]: unknown }} manifest -
 * The contents of the `package.json` in the tarball.
 * @param {string[]} [files] - The paths of other (empty) files in the tarball,
 * relative to the package.
 * @returns {Promise<string>} The path of the tarball.
 */
async function createTarball(directory, manifest, files = []) {
  const work = await mkdtemp(path.join(os.tmpdir(), 'work-'));
  await mkdir(path.join(work, 'package'));
  await writeFile(
    path.join(work, 'package', 'package.json'),
    JSON.stringify(manifest),
  );

  for (const file of files) {
    const filePath = path.join(work, 'package', file);
    await mkdir(path.dirname(filePath), { recursive: true });
    await writeFile(filePath, '');
  }

  const file = path.join(directory, `${manifest.name.replace('/', '-')}.tgz`);
  await execFileAsync('tar', ['-czf', file, '-C', work, 'package']);
  return file;
}

test('should not have dependencies from now until forever', async (tapzero) => {
  const depKey = 'dependencies';
  const hasDeps = Object.prototype.hasOwnProperty.call(packageJson, depKey);
  tapzero.equal(hasDeps, false);
});

test('should only have 15 devDependency from now until forever', async (tapzero) => {
  const { length } = Object.keys(devDependencies);
  tapzero.equal(length, 15);
});

test('throws an error when there is no tarballs directory', async (tapzero) => {
  const { code } = await run('main.sh', {
    DRY_RUN: 'true',
    PUBLISH_NPM_TAG: 'latest',
  });
  tapzero.equal(code, 1);
});

test('does not publish a tarball with a name that is not allowed', async (tapzero) => {
  const directory = await createDirectory();
  await createTarball(directory, { name: 'a\n::error::x', version: '1.0.0' });

  const { code, stdout } = await run('publish.sh', {
    TARBALLS_DIRECTORY: directory,
    DRY_RUN: 'true',
    PUBLISH_NPM_TAG: 'latest',
  });

  tapzero.equal(code, 1);
  tapzero.equal(stdout.includes("can't be published"), true);

  // The name is not printed as a line of its own, where it could be a command
  // for the runner.
  tapzero.equal(
    stdout.split('\n').some((line) => line.startsWith('::error::x')),
    false,
  );
});

test('does not publish a tarball with a version that is not allowed', async (tapzero) => {
  const directory = await createDirectory();
  await createTarball(directory, { name: 'a', version: '1.0' });

  const { code, stdout } = await run('publish.sh', {
    TARBALLS_DIRECTORY: directory,
    DRY_RUN: 'true',
    PUBLISH_NPM_TAG: 'latest',
  });

  tapzero.equal(code, 1);
  tapzero.equal(stdout.includes("can't be published"), true);
});

test('does not publish a tarball that changes where it is published to', async (tapzero) => {
  const directory = await createDirectory();
  await createTarball(directory, {
    name: 'a',
    version: '1.0.0',
    publishConfig: { registry: 'https://example.com' },
  });

  const { code, stdout } = await run('publish.sh', {
    TARBALLS_DIRECTORY: directory,
    DRY_RUN: 'true',
    PUBLISH_NPM_TAG: 'latest',
  });

  tapzero.equal(code, 1);
  tapzero.equal(stdout.includes("can't be published"), true);
});

test('turns off workflow commands while printing the files in a tarball', async (tapzero) => {
  const directory = await createDirectory();
  await createTarball(directory, { name: 'a', version: '1.0.0' }, [
    '::warning::injected',
    'dist/a\n::warning::injected',
  ]);

  const { code, stdout } = await run(
    'publish.sh',
    {
      TARBALLS_DIRECTORY: directory,
      DRY_RUN: 'true',
      PUBLISH_NPM_TAG: 'latest',
    },
    getFakeNpm(false),
  );

  const lines = stdout.split('\n');
  const index = lines.indexOf('::warning::injected');
  const start = lines.findIndex((line) => line.startsWith('::stop-commands::'));
  const token = lines[start]?.slice('::stop-commands::'.length);
  const end = lines.indexOf(`::${token}::`);

  tapzero.equal(code, 0);
  tapzero.equal(start === -1, false);
  tapzero.equal(start < index && index < end, true);

  // `tar` prints the newline as an escape sequence, so the second path is on a
  // line of its own.
  tapzero.equal(lines.includes('dist/a\\n::warning::injected'), true);
});

test('makes the code block in the job summary longer than any backticks in it', async (tapzero) => {
  const directory = await createDirectory();
  await createTarball(directory, { name: 'a', version: '1.0.0' }, [
    'dist/````',
  ]);
  const summary = path.join(await createDirectory(), 'summary.md');

  const { code } = await run(
    'publish.sh',
    {
      TARBALLS_DIRECTORY: directory,
      GITHUB_STEP_SUMMARY: summary,
      DRY_RUN: 'true',
      PUBLISH_NPM_TAG: 'latest',
    },
    getFakeNpm(false),
  );

  const contents = await readFile(summary, 'utf8');

  tapzero.equal(code, 0);
  tapzero.equal(
    contents.includes('`````\ndist/````\npackage.json\n`````\n'),
    true,
  );
});

test('does not publish anything if a package has not been published before', async (tapzero) => {
  const directory = await createDirectory();
  await createTarball(directory, { name: 'a-old', version: '1.0.0' });
  await createTarball(directory, { name: 'b-new', version: '1.0.0' });

  const { code, stdout } = await run(
    'publish.sh',
    {
      TARBALLS_DIRECTORY: directory,
      DRY_RUN: 'false',
      PUBLISH_NPM_TAG: 'latest',
      ACTIONS_ID_TOKEN_REQUEST_URL: 'https://example.com',
    },
    path.join(__dirname, 'fixtures', 'npm-mixed'),
  );

  tapzero.equal(code, 1);
  tapzero.equal(
    stdout.includes(
      '::error::These packages have not been published before: b-new@1.0.0.',
    ),
    true,
  );
  tapzero.equal(stdout.includes('Published'), false);
});

test('warns about new packages at the top of the job summary', async (tapzero) => {
  const directory = await createDirectory();
  await createTarball(directory, { name: 'new-package', version: '1.0.0' });
  const summary = path.join(await createDirectory(), 'summary.md');

  const { code, stdout } = await run(
    'publish.sh',
    {
      TARBALLS_DIRECTORY: directory,
      GITHUB_STEP_SUMMARY: summary,
      DRY_RUN: 'true',
      PUBLISH_NPM_TAG: 'latest',
    },
    getFakeNpm(false),
  );

  const contents = await readFile(summary, 'utf8');

  tapzero.equal(code, 0);
  tapzero.equal(contents.startsWith('> [!WARNING]\n'), true);
  tapzero.equal(contents.includes('> - `new-package@1.0.0`'), true);
  tapzero.equal(contents.indexOf('## Release details') > 0, true);
  tapzero.equal(stdout.includes('::warning::'), true);
});

test('writes the new packages to the step outputs', async (tapzero) => {
  const directory = await createDirectory();
  await createTarball(directory, { name: 'a-old', version: '1.0.0' });
  await createTarball(directory, { name: 'b-new', version: '1.0.0' });
  const output = path.join(await createDirectory(), 'output');

  const { code } = await run(
    'publish.sh',
    {
      TARBALLS_DIRECTORY: directory,
      GITHUB_OUTPUT: output,
      DRY_RUN: 'true',
      PUBLISH_NPM_TAG: 'latest',
    },
    path.join(__dirname, 'fixtures', 'npm-mixed'),
  );

  const contents = await readFile(output, 'utf8');

  tapzero.equal(code, 0);
  tapzero.equal(contents, 'new-packages=["b-new@1.0.0"]\n');
});

test('reports the files that changed since the latest version', async (tapzero) => {
  const directory = await createDirectory();
  await createTarball(directory, { name: 'old-package', version: '1.0.0' });
  const summary = path.join(await createDirectory(), 'summary.md');

  const { code } = await run(
    'publish.sh',
    {
      TARBALLS_DIRECTORY: directory,
      GITHUB_STEP_SUMMARY: summary,
      DRY_RUN: 'true',
      PUBLISH_NPM_TAG: 'latest',
    },
    getFakeNpm(true),
  );

  const contents = await readFile(summary, 'utf8');
  const diff = await readFile(path.join(directory, 'old-package.diff'), 'utf8');

  tapzero.equal(code, 0);
  // The files are sorted by path, with their status.
  tapzero.equal(
    contents.includes(
      '```diff\n! dist/index.js\n+ dist/new.js\n- dist/old.js\n',
    ),
    true,
  );
  tapzero.equal(contents.includes('<summary>Files (1)</summary>'), true);
  tapzero.equal(
    contents.includes(
      '<summary>Files changed since <code>0.9.0</code> (1 added, 1 modified, 1 deleted)</summary>',
    ),
    true,
  );
  tapzero.equal(diff.includes('+++ b/dist/index.js'), true);
});

test('reports the changelog entry that the dry run wrote', async (tapzero) => {
  const directory = await createDirectory();
  await createTarball(directory, { name: 'old-package', version: '1.0.0' });
  await writeFile(
    path.join(directory, 'old-package.changelog.md'),
    '### Added\n\n- Something new\n',
  );
  const summary = path.join(await createDirectory(), 'summary.md');

  const { code } = await run(
    'publish.sh',
    {
      TARBALLS_DIRECTORY: directory,
      GITHUB_STEP_SUMMARY: summary,
      DRY_RUN: 'true',
      PUBLISH_NPM_TAG: 'latest',
    },
    getFakeNpm(true),
  );

  const contents = await readFile(summary, 'utf8');

  tapzero.equal(code, 0);
  tapzero.equal(
    contents.includes(
      '<summary>Changelog</summary>\n\n```markdown\n### Added\n\n- Something new\n```',
    ),
    true,
  );
});

test('does not compare packages that have not been published before', async (tapzero) => {
  const directory = await createDirectory();
  await createTarball(directory, { name: 'new-package', version: '1.0.0' });
  const summary = path.join(await createDirectory(), 'summary.md');

  const { code } = await run(
    'publish.sh',
    {
      TARBALLS_DIRECTORY: directory,
      GITHUB_STEP_SUMMARY: summary,
      DRY_RUN: 'true',
      PUBLISH_NPM_TAG: 'latest',
    },
    getFakeNpm(false),
  );

  const contents = await readFile(summary, 'utf8');

  tapzero.equal(code, 0);
  tapzero.equal(contents.includes('there are no changes to show'), true);
  tapzero.equal(contents.includes('Files changed since'), false);
});

test('does not warn about packages that have been published before', async (tapzero) => {
  const directory = await createDirectory();
  await createTarball(directory, { name: 'old-package', version: '1.0.0' });
  const summary = path.join(await createDirectory(), 'summary.md');

  const { code, stdout } = await run(
    'publish.sh',
    {
      TARBALLS_DIRECTORY: directory,
      GITHUB_STEP_SUMMARY: summary,
      DRY_RUN: 'true',
      PUBLISH_NPM_TAG: 'latest',
    },
    getFakeNpm(true),
  );

  const contents = await readFile(summary, 'utf8');

  tapzero.equal(code, 0);
  tapzero.equal(contents.startsWith('## Release details'), true);
  tapzero.equal(contents.includes('[!WARNING]'), false);
  tapzero.equal(stdout.includes('::warning::'), false);
});
