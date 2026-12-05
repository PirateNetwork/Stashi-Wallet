const {glob, globSync, hasMagic} = require('glob-modern');

function platformOptions(options) {
  return {...options, windowsPathsNoEscape: process.platform === 'win32'};
}

function orderMatches(paths, options) {
  return options?.nosort
    ? paths
    : paths.sort((left, right) => left.localeCompare(right, 'en'));
}

// Jest, Istanbul, and React Native codegen still use the glob v7 API.
function match(pattern, options, callback) {
  if (typeof options === 'function') {
    callback = options;
    options = undefined;
  }

  glob(pattern, platformOptions(options)).then(
    paths => callback(null, orderMatches(paths, options)),
    error => callback(error),
  );
}

match.sync = (pattern, options) =>
  orderMatches(globSync(pattern, platformOptions(options)), options);
match.hasMagic = (pattern, options) =>
  hasMagic(pattern, {magicalBraces: true, ...platformOptions(options)});

module.exports = match;
