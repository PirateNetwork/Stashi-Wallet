const {spawnSync} = require('node:child_process');
const path = require('node:path');

const {packages} = require('../package-lock.json');
const bracePackages = Object.entries(packages).filter(([packagePath]) =>
  packagePath.endsWith('/brace-expansion'),
);
const packagePaths = bracePackages.map(([packagePath]) =>
  path.resolve(__dirname, '..', packagePath),
);
// Duplicate installs share the same published code; exercise each release once
// for the large inputs while checking every installed copy's normal API above.
const distinctPackagePaths = Array.from(
  new Map(
    bracePackages.map(([packagePath, pkg]) => [
      pkg.version,
      path.resolve(__dirname, '..', packagePath),
    ]),
  ).values(),
);

it('expands ordinary patterns in every installed brace-expansion copy', () => {
  for (const packagePath of packagePaths) {
    const braceExpansion = require(packagePath);
    const expand = braceExpansion.expand ?? braceExpansion;
    expect(expand('file.{js,ts}')).toEqual(['file.js', 'file.ts']);
  }
});

it('bounds deeply nested, comma-heavy, and rewrite-heavy brace patterns', () => {
  expect(packagePaths.length).toBeGreaterThan(0);

  const parserScript = `
    const payloads = [
      '{'.repeat(12000) + 'a,b' + '}'.repeat(12000),
      '{' + '{a},'.repeat(12000) + 'b}',
      '{{x},' + 'a,'.repeat(130000) + 'b}',
      '{a}' + '}'.repeat(128000) + ',z}',
    ];

    for (const packagePath of ${JSON.stringify(distinctPackagePaths)}) {
      const braceExpansion = require(packagePath);
      const expand = braceExpansion.expand ?? braceExpansion;
      for (const pattern of payloads) {
        expand(pattern);
      }
    }
  `;
  const result = spawnSync(process.execPath, ['-e', parserScript], {
    cwd: path.resolve(__dirname, '..'),
    encoding: 'utf8',
    timeout: 10000,
  });

  expect(result.error).toBeUndefined();
  expect(result.stderr).toBe('');
  expect(result.status).toBe(0);
});
