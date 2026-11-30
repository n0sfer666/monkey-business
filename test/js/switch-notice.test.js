'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { load } = require('./luci');
const message = load('view.monkey-business.model.switch-notice');

test('expected refusals carry an actionable warning for either operation', () => {
  for (const [code, action] of Object.entries({
    unsaved: /save or discard/i,
    unknown_server: /reload the page/i,
    unknown_subscription: /reload the page/i,
    invalid_ref: /reload the page/i,
    server_disabled: /enable it/i,
    hysteria_missing: /install it/i,
    subscription_expired: /has expired/i,
    subscription_exhausted: /run out of data/i,
    no_servers: /add a server/i,
    no_usable_servers: /enable a server/i,
    no_working_server: /could be confirmed/i,
    probe_deadline: /ran out of time/i,
    busy: /status to refresh/i,
    runtime_conflict: /status to refresh/i,
    candidate_conflict: /status to refresh/i,
    intent_conflict: /status to refresh/i,
    access_denied: /sign in/i,
  })) {
    const server = message.rejected('server', code);
    const subscription = message.rejected('subscription', code);

    assert.equal(server.level, 'warning', code);
    assert.equal(subscription.level, 'warning', code);
    assert.match(server.text, action, code);
    assert.match(subscription.text, /^Subscription not switched:/, code);
    assert.equal(server.detail, undefined);
  }
});

test('internal causes show a safe diagnostic code, not a raw exception or a restored-state claim', () => {
  const groups = {
    identity_conflict: /same identity/i,
    order_commit_failed: /storage has free space/i,
    subscription_commit_failed: /storage has free space/i,
    config_write_failed: /storage has free space/i,
    config_install_failed: /storage has free space/i,
    applied_snapshot_write_failed: /storage has free space/i,
    geo_missing: /update geo databases/i,
    xray_config_invalid: /Xray rejected/i,
    hysteria_unsupported: /does not support Hysteria/i,
    bridge_write_failed: /couldn't start/i,
    bridge_remove_failed: /couldn't start/i,
    runtime_reload_failed: /couldn't start/i,
    runtime_not_ready: /couldn't start/i,
    policy_snapshot_missing: /couldn't apply the VPN routes/i,
    policy_snapshot_failed: /couldn't apply the VPN routes/i,
    corporate_boot_policy_failed: /couldn't apply the VPN routes/i,
    runtime_firewall_failed: /couldn't apply the VPN routes/i,
    transition_recovery_required: /couldn't apply the VPN routes/i,
    transition_preparation_failed: /couldn't apply the VPN routes/i,
    transition_install_failed: /couldn't apply the VPN routes/i,
    transition_snapshot_failed: /couldn't apply the VPN routes/i,
    transition_release_failed: /couldn't apply the VPN routes/i,
    unsafe_runtime_directory: /internal error/i,
    mutation_failed: /internal error/i,
    internal_error: /internal error/i,
  };

  for (const [code, action] of Object.entries(groups)) {
    const result = message.rejected('server', code);

    assert.equal(result.level, 'error', code);
    assert.equal(result.detail, `Code: ${code}`);
    assert.match(result.text, action, code);
  }
  const rollback = message.rejected('subscription', 'rollback_failed');

  assert.match(rollback.text, /^The switch failed, and the router couldn't confirm/);
  assert.equal(rollback.detail, 'Code: rollback_failed');
  const unknown = message.rejected('server', 'https://private.example/token');

  assert.equal(unknown.detail, 'Code: internal_error');
  assert.doesNotMatch(unknown.text, /private\.example/);
});

test('distinguishes unknown outcome, unsent request and confirmed access denial', () => {
  const short = message.unsent();

  assert.match(short.text, /was not sent/);
  const timeout = message.requestError('server', new Error('XHR request timed out'));

  assert.match(timeout.text, /may have completed/);
  assert.doesNotMatch(timeout.text, /not switched|XHR/);
  const denied = message.requestError('subscription', {
    name: 'RPCError',
    message: 'RPC call to monkey-business/subscription_select failed with ubus code 6: Permission denied',
  });

  assert.match(denied.text, /sign in/i);
  const other = message.requestError('server', {
    name: 'RPCError',
    message: 'RPC call to monkey-business/server_connect failed with ubus code 60: not permission denied',
  });

  assert.match(other.text, /may have completed/);
});

test('recognizes the LuCI 25.12 JSON-RPC access denial for both switch methods', () => {
  for (const [kind, method] of [
    ['server', 'server_connect'],
    ['subscription', 'subscription_select'],
  ]) {
    const response = (code) => ({
      name: 'RPCError',
      message: `RPC call to monkey-business/${method} failed with error ${code}: Access denied`,
    });
    const denied = message.requestError(kind, response(-32002));

    assert.match(denied.text, /sign in/i);
    assert.doesNotMatch(denied.text, /-32002|Access denied|may have completed/);
    assert.match(message.requestError(kind, response(-320020)).text, /may have completed/);
  }
});

test('fallback copy distinguishes wanted and effective subscription, and ignores non-fallback outcomes', () => {
  const subscriptions = [
    { id: 'a', name: 'Chosen' },
    { id: 'b', name: 'Reserve' },
  ];

  assert.match(message.serverFallback('Target', 'Working').text, /“Target”.*“Working”/);
  const switched = { server: 'Working', server_sub: 'b' };

  assert.match(message.subscriptionFallback(switched, 'a', subscriptions).text, /“Chosen”.*“Working”.*“Reserve”/);
  for (const other of [
    { ...switched, server_sub: 'a' },
    { ...switched, server_sub: null },
    { server: 'Working' },
    { ...switched, skipped: 'disabled' },
    { ...switched, unchanged: true },
  ])
    assert.equal(message.subscriptionFallback(other, 'a', subscriptions), null);
});
