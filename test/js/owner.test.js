'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { load } = require('./luci');

const oh = load('view.monkey-business.model.ownerheaders');
const meta = load('view.monkey-business.model.ownermeta');
const qr = load('view.monkey-business.kit.qr');

const HWID = '270DD26E-1A2B-4C3D-9E8F-0123456789AB';
const row = (name, value) => ({ name, value });

test('mask keeps the first 8 characters of the device ID', () => {
  assert.strictEqual(oh.mask(HWID), '270DD26E••••');
  assert.strictEqual(oh.mask('short'), '••••');
  assert.strictEqual(oh.mask(null), '••••');
});

test('a captured profile passes the same rules as the backend', () => {
  const rows = [row('User-Agent', ' Happ/3.13.0 '), row('x-hwid', HWID), row('x-device-os', 'iOS')];

  assert.deepStrictEqual(oh.errors(rows), [null, null, null]);
  assert.deepStrictEqual(oh.pairs(rows), [
    ['user-agent', 'Happ/3.13.0'],
    ['x-hwid', HWID],
    ['x-device-os', 'iOS'],
  ]);
});

test('transport headers are rejected with the header name', () => {
  for (const name of ['host', 'Cookie', 'x-forwarded-for', 'x-real-ip', 'accept-encoding']) {
    const [err] = oh.errors([row(name, 'v')]);

    assert.ok(err && err.includes(name.toLowerCase()), name);
  }
});

test('names follow the header name pattern', () => {
  assert.ok(oh.errors([row('', 'v')])[0]);
  assert.ok(oh.errors([row('-dash', 'v')])[0]);
  assert.ok(oh.errors([row('under_score', 'v')])[0]);
  assert.ok(oh.errors([row('a'.repeat(65), 'v')])[0]);
  assert.strictEqual(oh.errors([row('a'.repeat(64), 'v')])[0], null);
});

test('a repeated name is flagged on the second row only', () => {
  const errs = oh.errors([row('accept', '*/*'), row('Accept', 'text/plain')]);

  assert.strictEqual(errs[0], null);
  assert.ok(errs[1]);
});

test('check names the field that carries the error', () => {
  const res = oh.check([row('accept', '*/*'), row('accept', 'x'), row('user-agent', '')]);

  assert.strictEqual(res[0], null);
  assert.strictEqual(res[1].field, 'name');
  assert.strictEqual(res[2].field, 'value');
});

test('values are printable ASCII, 1 to 256 characters after trim', () => {
  assert.ok(oh.errors([row('a', '   ')])[0]);
  assert.ok(oh.errors([row('a', 'x'.repeat(257))])[0]);
  assert.strictEqual(oh.errors([row('a', 'x'.repeat(256))])[0], null);
  assert.ok(oh.errors([row('x-device-model', 'iPhone de Пётр')])[0]);
  assert.ok(oh.errors([row('a', 'tab\there')])[0]);
});

test('the device ID follows the Remnawave rule', () => {
  assert.strictEqual(oh.errors([row('x-hwid', HWID)])[0], null);
  assert.strictEqual(oh.errors([row('x-hwid', 'abc=def-12')])[0], null);
  assert.ok(oh.errors([row('x-hwid', 'short')])[0]);
  assert.ok(oh.errors([row('x-hwid', 'a'.repeat(65))])[0]);
  assert.ok(oh.errors([row('x-hwid', 'has space 123')])[0]);
});

test('timestamps read as local date and time', () => {
  const ts = Math.floor(new Date(2026, 11, 25, 14, 3).getTime() / 1000);

  assert.strictEqual(meta.stamp(ts), '25.12.2026 14:03');
  assert.deepStrictEqual(meta.profile({ source: 'capture', captured_at: ts }), [
    'Captured from the device 25.12.2026 14:03',
  ]);
  assert.deepStrictEqual(meta.profile({ source: 'manual', captured_at: null }), ['Entered manually']);
  assert.deepStrictEqual(meta.draft({ saved: { saved_at: ts + 120, captured_at: ts } }), [
    'Profile saved 25.12.2026 14:05',
    'captured 14:03',
  ]);
});

test('the countdown reads as mm:ss and never goes negative', () => {
  assert.strictEqual(meta.left(582), '09:42');
  assert.strictEqual(meta.left(0), '00:00');
  assert.strictEqual(meta.left(-3), '00:00');
});

test('QR wrapper reproduces the libqrencode matrix for a known string', () => {
  assert.deepStrictEqual(qr.matrix('HELLO WORLD'), [
    '111111101000101111111',
    '100000101000101000001',
    '101110100000001011101',
    '101110101010101011101',
    '101110100111001011101',
    '100000100011101000001',
    '111111101010101111111',
    '000000001111100000000',
    '101101110101101001011',
    '011000010111111101100',
    '000001111101010100011',
    '101011011001000101010',
    '100010110110110000101',
    '000000001011001100101',
    '111111101011111110000',
    '100000101110010101111',
    '101110100100101001000',
    '101110101110001001110',
    '101110101100100100100',
    '100000100111011110001',
    '111111101101010100000',
  ]);
});

test('a capture URL fits a version 5 code and draws dark runs as rectangles', () => {
  assert.strictEqual(qr.matrix('http://192.168.1.1:8099/mb-capture/9f3c2a7e5b1d4c8fa06e2d7b3c9f1a54').length, 37);
  assert.strictEqual(qr.path(['0110', '1000']), 'M1 0h2v1h-2zM0 1h1v1h-1z');
});
