'use strict';

// Derived from the MIT-licensed deepmerge 4.3.1 standalone runtime:
// https://github.com/TehShrike/deepmerge/tree/5b87756a5671635679001cbac72aa42f23472c81
// GHSA-gcqx-w48m-w2h4: reject prototype keys in both copy paths before
// reading their values, and define own properties without invoking setters.

var isMergeableObject = function isMergeableObject(value) {
  return isNonNullObject(value) && !isSpecial(value);
};

function isNonNullObject(value) {
  return !!value && typeof value === 'object';
}

function isSpecial(value) {
  var stringValue = Object.prototype.toString.call(value);
  return (
    stringValue === '[object RegExp]' ||
    stringValue === '[object Date]' ||
    isReactElement(value)
  );
}

var canUseSymbol = typeof Symbol === 'function' && Symbol.for;
var REACT_ELEMENT_TYPE = canUseSymbol ? Symbol.for('react.element') : 0xeac7;
var REACT_TRANSITIONAL_ELEMENT_TYPE = canUseSymbol
  ? Symbol.for('react.transitional.element')
  : 0xeac7;

function isReactElement(value) {
  var elementType = value.$$typeof;
  return (
    elementType === REACT_ELEMENT_TYPE ||
    elementType === REACT_TRANSITIONAL_ELEMENT_TYPE
  );
}

function emptyTarget(value) {
  return Array.isArray(value) ? [] : {};
}

function cloneUnlessOtherwiseSpecified(value, options) {
  return options.clone !== false && options.isMergeableObject(value)
    ? deepmerge(emptyTarget(value), value, options)
    : value;
}

function defaultArrayMerge(target, source, options) {
  return target.concat(source).map(function (element) {
    return cloneUnlessOtherwiseSpecified(element, options);
  });
}

function getMergeFunction(key, options) {
  if (!options.customMerge) {
    return deepmerge;
  }
  var customMerge = options.customMerge(key);
  return typeof customMerge === 'function' ? customMerge : deepmerge;
}

function getEnumerableOwnPropertySymbols(target) {
  return Object.getOwnPropertySymbols
    ? Object.getOwnPropertySymbols(target).filter(function (symbol) {
        return Object.prototype.propertyIsEnumerable.call(target, symbol);
      })
    : [];
}

function getKeys(target) {
  return Object.keys(target).concat(getEnumerableOwnPropertySymbols(target));
}

function propertyIsForbidden(key) {
  return key === '__proto__' || key === 'constructor' || key === 'prototype';
}

function propertyIsOnObject(object, property) {
  // Null and primitive placeholders have no properties to merge recursively.
  // Proxy failures remain errors for the inherited-property safety guard.
  if (
    object === null ||
    (typeof object !== 'object' && typeof object !== 'function')
  ) {
    return false;
  }
  return property in object;
}

function propertyIsUnsafe(target, key) {
  try {
    return (
      propertyIsOnObject(target, key) &&
      !(
        Object.prototype.hasOwnProperty.call(target, key) &&
        Object.prototype.propertyIsEnumerable.call(target, key)
      )
    );
  } catch (_) {
    return true;
  }
}

function setOwnProperty(destination, key, value) {
  Object.defineProperty(destination, key, {
    value: value,
    enumerable: true,
    configurable: true,
    writable: true,
  });
}

function mergeObject(target, source, options) {
  var destination = {};
  if (options.isMergeableObject(target)) {
    getKeys(target).forEach(function (key) {
      if (!propertyIsForbidden(key)) {
        setOwnProperty(
          destination,
          key,
          cloneUnlessOtherwiseSpecified(target[key], options),
        );
      }
    });
  }
  getKeys(source).forEach(function (key) {
    if (propertyIsForbidden(key) || propertyIsUnsafe(target, key)) {
      return;
    }
    if (
      propertyIsOnObject(target, key) &&
      options.isMergeableObject(source[key])
    ) {
      setOwnProperty(
        destination,
        key,
        getMergeFunction(key, options)(target[key], source[key], options),
      );
    } else {
      setOwnProperty(
        destination,
        key,
        cloneUnlessOtherwiseSpecified(source[key], options),
      );
    }
  });
  return destination;
}

function deepmerge(target, source, options) {
  options = options || {};
  options.arrayMerge = options.arrayMerge || defaultArrayMerge;
  options.isMergeableObject = options.isMergeableObject || isMergeableObject;
  options.cloneUnlessOtherwiseSpecified = cloneUnlessOtherwiseSpecified;
  var sourceIsArray = Array.isArray(source);
  var targetIsArray = Array.isArray(target);
  var sourceAndTargetTypesMatch = sourceIsArray === targetIsArray;
  if (!sourceAndTargetTypesMatch) {
    return cloneUnlessOtherwiseSpecified(source, options);
  } else if (sourceIsArray) {
    return options.arrayMerge(target, source, options);
  } else {
    return mergeObject(target, source, options);
  }
}

deepmerge.all = function deepmergeAll(array, options) {
  if (!Array.isArray(array)) {
    throw new Error('first argument should be an array');
  }
  return array.reduce(function (previous, next) {
    return deepmerge(previous, next, options);
  }, {});
};

module.exports = deepmerge;
