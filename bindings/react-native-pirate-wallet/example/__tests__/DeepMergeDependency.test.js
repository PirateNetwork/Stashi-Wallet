const {spawnSync} = require('node:child_process');
const path = require('node:path');
const React = require('react');

const merge = require('deepmerge');

function payload() {
  return JSON.parse('{"__proto__":{"isAdmin":true}}');
}

function expectCleanPrototype(value) {
  expect(Object.getPrototypeOf(value)).toBe(Object.prototype);
  expect(value.isAdmin).toBeUndefined();
  expect(Object.prototype.isAdmin).toBeUndefined();
}

it('uses the safe implementation for every CLI and Jest dependency', () => {
  const result = spawnSync(
    process.execPath,
    [
      '-e',
      `
        const assert = require('node:assert/strict');
        const fs = require('node:fs');
        const {createRequire} = require('node:module');
        const path = require('node:path');
        const merge = require('deepmerge');
        const entry = fs.realpathSync(require.resolve('deepmerge'));
        assert.equal(require('deepmerge/package.json').name, '@stashi/deepmerge-safe');
        for (const parent of [
          '@react-native-community/cli',
          '@react-native-community/cli-config',
          '@react-native-community/cli-doctor',
          'jest-config',
        ]) {
          const fromParent = createRequire(require.resolve(parent + '/package.json'));
          assert.equal(fs.realpathSync(fromParent.resolve('deepmerge')), entry);
          assert.equal(fromParent('deepmerge'), merge);
        }
        const configDirectory = path.dirname(
          require.resolve('@react-native-community/cli-config/package.json')
        );
        const cliMerge = require(path.join(configDirectory, 'build', 'merge.js')).default;
        const sourceCommands = [{name: 'new-command'}];
        const config = cliMerge(
          {commands: [{name: 'old-command'}], project: {android: {sourceDir: 'android'}}},
          {commands: sourceCommands, project: {ios: {sourceDir: 'ios'}}}
        );
        assert.equal(config.commands, sourceCommands);
        assert.deepEqual(config.project, {
          android: {sourceDir: 'android'}, ios: {sourceDir: 'ios'},
        });
      `,
    ],
    {
      cwd: path.resolve(__dirname, '..'),
      encoding: 'utf8',
      timeout: 10000,
    },
  );
  expect(result.error).toBeUndefined();
  expect(result.stderr).toBe('');
  expect(result.status).toBe(0);
});

it('rejects prototype injection when the target has no prototype', () => {
  const result = merge(Object.create(null), payload());
  expectCleanPrototype(result);
  expect(Object.keys(result)).toEqual([]);
});

it.each([null, undefined, 0, false, 'placeholder'])(
  'rejects prototype injection through a nested %p placeholder',
  placeholder => {
    const source = {session: payload()};
    source.session.user = 'Alice';
    const result = merge({session: placeholder}, source);
    expectCleanPrototype(result.session);
    expect(result.session.user).toBe('Alice');
  },
);

it('does not copy a malicious own prototype key from the target', () => {
  const target = payload();
  target.user = 'Alice';
  const result = merge(target, {});
  expectCleanPrototype(result);
  expect(result.user).toBe('Alice');
});

it('rejects dangerous keys in both nested copy paths and array clones', () => {
  const dangerous = () =>
    JSON.parse(
      '{"__proto__":{"isAdmin":true},"constructor":{"prototype":{"isAdmin":true}},"prototype":{"isAdmin":true},"safe":1}',
    );
  const result = merge(
    {settings: dangerous(), entries: [dangerous()]},
    {settings: dangerous(), entries: [dangerous()]},
  );
  for (const value of [result.settings, ...result.entries]) {
    expectCleanPrototype(value);
    expect(Object.keys(value)).toEqual(['safe']);
    expect(value.safe).toBe(1);
  }
});

it('skips forbidden properties before invoking their getters', () => {
  const read = jest.fn(() => {
    throw new Error('Forbidden property getter ran');
  });
  const object = () => {
    const value = Object.create(null);
    for (const key of ['__proto__', 'constructor', 'prototype']) {
      Object.defineProperty(value, key, {enumerable: true, get: read});
    }
    value.safe = 1;
    return value;
  };
  const result = merge(object(), object());
  expectCleanPrototype(result);
  expect(result.safe).toBe(1);
  expect(read).not.toHaveBeenCalled();
});

it('retains inherited and non-enumerable property guards and fails closed', () => {
  const target = Object.create({inherited: 'keep private'});
  Object.defineProperty(target, 'hidden', {value: 'keep private'});
  const result = merge(target, {
    inherited: 'replace',
    hidden: 'replace',
    toString: 'replace',
    visible: 'allowed',
  });
  expect(Object.keys(result)).toEqual(['visible']);
  expect(result.visible).toBe('allowed');

  const unreadable = new Proxy(
    {},
    {
      has() {
        throw new Error('Cannot inspect target');
      },
    },
  );
  expect(merge(unreadable, {visible: 'not proven safe'})).toEqual({});
});

it('merges ordinary objects and symbol keys without mutating its inputs', () => {
  const symbol = Symbol('settings');
  const target = {nested: {left: 1}, list: [{left: 1}], [symbol]: {left: 1}};
  const source = {nested: {right: 2}, list: [{right: 2}], [symbol]: {right: 2}};
  const result = merge(target, source);
  expect(result).toEqual({
    nested: {left: 1, right: 2},
    list: [{left: 1}, {right: 2}],
    [symbol]: {left: 1, right: 2},
  });
  expect(result.list[0]).not.toBe(target.list[0]);
  expect(result.list[1]).not.toBe(source.list[0]);
  expect(target.nested).toEqual({left: 1});
  expect(source.nested).toEqual({right: 2});
});

it('passes cloning helpers to custom array merging used by tooling', () => {
  const source = [{right: 2}];
  const arrayMerge = jest.fn((target, incoming, options) => {
    expect(options.isMergeableObject(incoming[0])).toBe(true);
    return incoming.map(value =>
      options.cloneUnlessOtherwiseSpecified(value, options),
    );
  });
  const result = merge({list: [{left: 1}]}, {list: source}, {arrayMerge});
  expect(result).toEqual({list: [{right: 2}]});
  expect(result.list[0]).not.toBe(source[0]);
  expect(arrayMerge).toHaveBeenCalled();
});

it('retains custom object merging and the default fallback', () => {
  const result = merge(
    {settings: {left: 1}, other: {left: 1}},
    {settings: {right: 2}, other: {right: 2}},
    {
      customMerge: key =>
        key === 'settings'
          ? (left, right) => ({custom: [left.left, right.right]})
          : undefined,
    },
  );
  expect(result).toEqual({
    settings: {custom: [1, 2]},
    other: {left: 1, right: 2},
  });
});

it('retains clone:false and custom mergeable-object behavior', () => {
  const nested = {id: 1};
  expect(merge({}, {nested}, {clone: false}).nested).toBe(nested);

  class Box {
    constructor() {
      this.id = 1;
    }
  }
  const box = new Box();
  const result = merge(
    {},
    {box},
    {
      isMergeableObject: value =>
        value !== null && Object.getPrototypeOf(value) === Object.prototype,
    },
  );
  expect(result.box).toBe(box);
});

it('preserves React elements, dates and regular expressions as atomic values', () => {
  const element = React.createElement('View', {testID: 'example'});
  const date = new Date('2026-01-01T00:00:00Z');
  const expression = /wallet/;
  const result = merge({}, {element, date, expression});
  expect(result.element).toBe(element);
  expect(result.date).toBe(date);
  expect(result.expression).toBe(expression);
});

it('supports merge.all and rejects invalid merge-all input', () => {
  expect(merge.all([{nested: {left: 1}}, {nested: {right: 2}}])).toEqual({
    nested: {left: 1, right: 2},
  });
  expect(merge.all([])).toEqual({});
  expect(() => merge.all({})).toThrow('first argument should be an array');
});
