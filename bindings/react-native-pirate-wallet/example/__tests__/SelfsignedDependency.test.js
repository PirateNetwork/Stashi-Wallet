const {spawnSync} = require('node:child_process');
const path = require('node:path');

function runNode(script) {
  const result = spawnSync(process.execPath, ['-e', script], {
    cwd: path.resolve(__dirname, '..'),
    encoding: 'utf8',
    timeout: 10000,
  });

  expect(result.error).toBeUndefined();
  expect(result.stderr).toBe('');
  expect(result.status).toBe(0);
}

it('excludes selfsigned and node-forge from the locked and installed dependency tree', () => {
  runNode(`
    const assert = require('node:assert/strict');
    const {packages} = require('./package-lock.json');
    assert(!Object.keys(packages).some(packagePath =>
      /node_modules\\/(?:@types\\/)?(?:node-forge|selfsigned)$/.test(packagePath)
    ));
    for (const name of ['node-forge', 'selfsigned']) {
      assert.throws(() => require.resolve(name), {code: 'MODULE_NOT_FOUND'});
    }
  `);
});

it('serves the React Native inspector without loading selfsigned', () => {
  runNode(`
    const assert = require('node:assert/strict');
    const http = require('node:http');
    const {once} = require('node:events');
    const Module = require('node:module');
    const originalLoad = Module._load;

    // The inspector no longer needs a certificate generator.
    Module._load = function(request, ...args) {
      assert.notEqual(request, 'selfsigned');
      return originalLoad.call(this, request, ...args);
    };

    async function main() {
      const {createDevMiddleware} = require('@react-native/dev-middleware');
      const {middleware, websocketEndpoints} = createDevMiddleware({
        serverBaseUrl: 'http://127.0.0.1',
        unstable_experiments: {enableStandaloneFuseboxShell: false},
      });
      const server = http.createServer(middleware);
      try {
        server.listen(0, '127.0.0.1');
        await once(server, 'listening');
        const response = await fetch(
          'http://127.0.0.1:' + server.address().port + '/json/list'
        );
        assert.equal(response.status, 200);
        assert.deepEqual(await response.json(), []);
        assert.deepEqual(Object.keys(websocketEndpoints).sort(), [
          '/inspector/debug', '/inspector/device',
        ]);
      } finally {
        Module._load = originalLoad;
        for (const endpoint of Object.values(websocketEndpoints)) {
          endpoint.close();
        }
        await new Promise(resolve => server.close(resolve));
      }
    }

    main().catch(error => {
      console.error(error);
      process.exitCode = 1;
    });
  `);
});
