'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { load } = require('./luci');

const se = load('view.monkey-business.model.suberror');
const CODES = [
  'hwid_required',
  'hwid_rejected',
  'hwid_device_limit',
  'hwid_unavailable',
  'hwid_dev',
  'placeholder_servers',
  'owner_rejected',
  'owner_profile_missing',
  'owner_dev',
  'owner_ack_required',
  'owner_invalid_header',
  'owner_store_failed',
  'owner_fetch_failed',
  'capture_unavailable',
  'capture_busy',
];

test('every HWID, owner and placeholder code reads as a sentence, not as the code', () => {
  for (const code of CODES) {
    assert.strictEqual(se.known(code), true, code);
    assert.notStrictEqual(se.text(code), code);
    assert.match(se.text(code), /\.$/);
  }
});

test('hwid_required points at the switch by its visible label', () => {
  assert.match(se.text('hwid_required'), /“HWID”/);
});

test('unknown and legacy codes pass through unchanged', () => {
  assert.strictEqual(se.known('fetch failed'), false);
  assert.strictEqual(se.text('fetch failed'), 'fetch failed');
  assert.strictEqual(se.text('subscription_too_large'), 'subscription_too_large');
  assert.strictEqual(se.known('toString'), false);
  assert.strictEqual(se.text('constructor'), 'constructor');
});

test('only the HWID errors the owner device can fix offer it', () => {
  for (const code of ['hwid_rejected', 'hwid_device_limit', 'hwid_unavailable']) {
    assert.strictEqual(se.ownerFixable(code), true, code);
  }
  const others = ['hwid_required', 'hwid_dev', 'placeholder_servers', 'owner_rejected', 'rpc_failed', null];

  for (const code of others) {
    assert.strictEqual(se.ownerFixable(code), false, String(code));
  }
});
