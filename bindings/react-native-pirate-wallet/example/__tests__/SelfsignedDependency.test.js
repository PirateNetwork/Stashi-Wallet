const {spawnSync} = require('node:child_process');
const path = require('node:path');

function runNode(script) {
  // React Native 0.74 still loads Node's built-in punycode. Node 24
  // prints DEP0040 even when the middleware and certificate checks succeed.
  const result = spawnSync(process.execPath, ['--disable-warning=DEP0040', '-e', script], {
    cwd: path.resolve(__dirname, '..'),
    encoding: 'utf8',
    timeout: 10000,
  });

  expect(result.error).toBeUndefined();
  expect(result.stderr).toBe('');
  expect(result.status).toBe(0);
}

it('excludes node-forge from the locked and installed dependency tree', () => {
  runNode(`
    const assert = require('node:assert/strict');
    const {packages} = require('./package-lock.json');
    assert(!Object.keys(packages).some(packagePath =>
      /node_modules\\/(?:@types\\/)?node-forge$/.test(packagePath)
    ));
    assert.throws(() => require.resolve('node-forge'), {
      code: 'MODULE_NOT_FOUND',
    });
  `);
});

it('serves the React Native inspector without loading selfsigned', () => {
  runNode(`
    const assert = require('node:assert/strict');
    const http = require('node:http');
    const {once} = require('node:events');
    const Module = require('node:module');
    const originalLoad = Module._load;

    // The old selfsigned dependency belongs to upstream tests, not this
    // shipped middleware. Fail if a future runtime starts using its API.
    Module._load = function(request, ...args) {
      assert.notEqual(request, 'selfsigned');
      return originalLoad.call(this, request, ...args);
    };

    async function main() {
      const {createDevMiddleware} = require('@react-native/dev-middleware');
      const {middleware, websocketEndpoints} = createDevMiddleware({
        projectRoot: process.cwd(),
        serverBaseUrl: 'http://127.0.0.1',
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

it('generates a verifiable local certificate with the maintained selfsigned API', () => {
  runNode(`
    const assert = require('node:assert/strict');
    const {X509Certificate, createPublicKey} = require('node:crypto');
    const selfsigned = require('selfsigned');

    async function main() {
      // Use fresh in-memory test keys only.
      const pending = selfsigned.generate([
        {name: 'commonName', value: 'localhost'},
      ], {algorithm: 'sha256', keySize: 2048});
      assert.equal(typeof pending.then, 'function');
      const pems = await pending;
      const cert = new X509Certificate(pems.cert);
      assert(cert.verify(createPublicKey(pems.public)));
      assert(cert.checkPrivateKey(require('node:crypto').createPrivateKey(pems.private)));
      assert.equal(cert.checkHost('localhost'), 'localhost');
    }

    main().catch(error => {
      console.error(error);
      process.exitCode = 1;
    });
  `);
});
