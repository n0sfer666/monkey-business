'use strict';
'require baseclass';

var MAX = 32;
var HWID = 'x-hwid';
var NAME = /^[a-z0-9][a-z0-9-]{0,63}$/;
var ASCII = /^[ -~]*$/;
var HWID_VALUE = /^[A-Za-z0-9=-]{10,64}$/;
var DENY = [
  'host',
  'connection',
  'keep-alive',
  'proxy-connection',
  'proxy-authorization',
  'te',
  'trailer',
  'transfer-encoding',
  'upgrade',
  'expect',
  'content-length',
  'content-type',
  'accept-encoding',
  'cookie',
  'authorization',
  'origin',
  'referer',
  'if-none-match',
  'if-modified-since',
  'range',
  'forwarded',
  'via',
  'x-real-ip',
];

function name(raw) {
  return String(raw == null ? '' : raw)
    .trim()
    .toLowerCase();
}

function value(raw) {
  return String(raw == null ? '' : raw).trim();
}

function denied(n) {
  return DENY.indexOf(n) >= 0 || n.indexOf('x-forwarded-') === 0;
}

function nameError(n, seen) {
  if (!n) return _('Enter a header name');
  if (!NAME.test(n)) return _('Use Latin letters, digits and hyphens, up to 64 characters');
  if (denied(n)) return _('%s is a transport header: the router sets its own, it must not be repeated').format(n);
  if (seen) return _('%s is already in the list').format(n);

  return null;
}

function valueError(n, v) {
  if (!v || v.length > 256) return _('The value must be 1 to 256 characters long');
  if (!ASCII.test(v)) return _('Only Latin letters, digits and ASCII symbols are allowed');
  if (n === HWID && !HWID_VALUE.test(v)) return _('The device ID is 10 to 64 Latin letters, digits, “=” or “-”');

  return null;
}

function check(rows) {
  var seen = {};

  return rows.map(function (row) {
    var n = name(row.name);
    var bad = nameError(n, Object.prototype.hasOwnProperty.call(seen, n));

    seen[n] = true;
    if (bad) return { field: 'name', text: bad };
    bad = valueError(n, value(row.value));

    return bad ? { field: 'value', text: bad } : null;
  });
}

function errors(rows) {
  return check(rows).map(function (e) {
    return e && e.text;
  });
}

function pairs(rows) {
  return rows.map(function (row) {
    return [name(row.name), value(row.value)];
  });
}

function mask(v) {
  var s = String(v == null ? '' : v);

  return (s.length > 8 ? s.slice(0, 8) : '') + '••••';
}

return baseclass.extend({
  MAX: MAX,
  HWID: HWID,
  check: check,
  errors: errors,
  pairs: pairs,
  mask: mask,
});
