'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { load } = require('./luci');

const model = load('view.monkey-business.model.routingsnapshot');

test('error responses from routing_get are not usable snapshots', () => {
  assert.equal(model.usable({ api_version: 2, error: 'policy_snapshot_missing' }), false);
  assert.equal(model.usable(undefined), false);
  assert.equal(model.usable({ revision: 'r1' }), false);
  assert.equal(model.usable({ revision: 'r1', candidate: { mode: 'global' } }), true);
});

test('missing policy snapshot explains automatic restoration and keeps the code', () => {
  const problem = model.problem({ api_version: 2, error: 'policy_snapshot_missing' });

  assert.match(problem.text, /restoring it/);
  assert.equal(problem.detail, 'Code: policy_snapshot_missing');
});

test('other routing errors ask for a reload with the diagnostic code', () => {
  assert.match(model.problem({ error: 'internal_error' }).text, /Reload the page/);
  assert.equal(model.problem(null).detail, 'Code: routing_unavailable');
});
