'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { load } = require('./luci');
const model = load('view.monkey-business.model.exitip');

test('lookup failures explain the cause separately from VPN health', () => {
  const messages = {
    resolve_failed: /resolve/,
    connect_failed: /connect/,
    proxy_failed: /proxy/,
    request_timeout: /timed out/,
    tls_failed: /certificates/,
    response_too_large: /oversized/,
    response_write_failed: /save/,
    write_failed: /prepare/,
    dependency_failed: /dependencies/,
    invalid_json: /invalid response/,
    invalid_ip: /valid IP/,
    busy: /Other checks/,
    live_listener_missing: /local IP-check proxy/,
    rpc_failed: /No reply/,
  };

  for (const [reason, expected] of Object.entries(messages)) {
    const info = model.info({ error: 'exit_probe_failed', reason, curl_code: 28 });

    assert.match(info.text, expected);
    assert.equal(info.failed, true);
    assert.match(info.detail, /does not by itself mean that the VPN is down/);
    assert.match(info.detail, new RegExp(reason));
  }
});

test('outer timeout does not claim the curl-specific six-second limit', () => {
  const info = model.info({ error: 'exit_probe_failed', reason: 'request_timeout', curl_code: 124 });

  assert.match(info.text, /timed out/);
  assert.doesNotMatch(info.text, /6 seconds/);
  assert.match(info.detail, /curl 124/);
});

test('HTTP throttling, service failures and rejection have distinct messages', () => {
  const info = (http_status) => model.info({ error: 'exit_probe_failed', reason: 'http_error', http_status });

  assert.match(info(429).text, /limiting requests/);
  assert.match(info(503).text, /temporarily unavailable/);
  assert.match(info(403).text, /rejected/);
  assert.match(info(503).detail, /HTTP 503/);
});

test('legacy, missing and unknown results remain readable without reflecting raw errors', () => {
  for (const result of [null, {}, { error: 'exit_probe_failed' }, { error: 'constructor' }, { error: 'new_failure' }]) {
    assert.match(model.info(result).text, /Could not determine/);
  }
  const info = model.info({ error: 'synthetic-private <unsafe>', reason: '<unsafe>', curl_code: '<unsafe>' });

  assert.doesNotMatch(info.text + info.detail, /unsafe|synthetic-private/);
});

test('successful IPv4 and IPv6 clear failure text and retain country information', () => {
  for (const ip of ['203.0.113.1', '2001:db8::1'])
    assert.deepEqual(model.info({ ip, country: 'Synthetic', code: 'ZZ' }), {
      text: ip + ' · ZZ',
      detail: 'Synthetic',
      failed: false,
    });
});
