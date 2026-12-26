// Subscription transfer security replaces the removed TCP latency implementation.
import { test, assert, assertEq, run } from '../harness.uc';
import { readfile, lstat } from 'fs';
import { atomicPrivate } from '../../src/runtime/private-store.uc';
import { netRuntime } from '../../src/runtime/net.uc';
import { VERSION } from '../../src/runtime/version.uc';

const URL = 'https://endpoint.example/sub?token=synthetic-token';
const HWID = 'feedfacefeedfacefeedfacefeedface';

function fixture(ok, reply) {
	let calls = [], configs = [];
	reply = reply || { status: '200', body: 'synthetic-prefix', headers: 'HTTP/1.1 200 OK\r\nSubscription-Userinfo: total=1234\r\n' };
	let net = netRuntime({ runCapture: function(cmd) {
		push(calls, cmd);
		assert(index(cmd, 'synthetic-token') < 0, 'URL leaked into argv');
		assert(index(cmd, HWID) < 0, 'HWID leaked into argv');
		let config = match(cmd, /--config ([^ ]+\/curl.conf)/)[1];
		assertEq(lstat(config).mode & 0o777, 0o600);
		let directory = replace(config, /\/curl.conf$/, '');
		assertEq(lstat(directory).mode & 0o777, 0o700);
		push(configs, readfile(config));
		if (reply.body != null) atomicPrivate(directory + '/body', reply.body);
		if (reply.headers != null) atomicPrivate(directory + '/headers', reply.headers);
		return { ok: ok, code: ok ? 0 : 18, out: reply.status };
	} });
	return { net: net, calls: calls, configs: configs };
}

test('protected URL/config and successful HTTPS response with bounded metadata', function() {
	let f = fixture(true), result = f.net.fetchSubscription(URL);
	assertEq(result, { status: 200, body: 'synthetic-prefix', userinfo: 'total=1234', hwid_headers: {} });
	assertEq(length(f.calls), 1);
	assert(index(f.configs[0], 'synthetic-token') >= 0);
});

test('curl runs without -f so the HTTP status is reported', function() {
	let f = fixture(true);
	f.net.fetchSubscription(URL);
	assert(match(f.calls[0], / -[a-zA-Z]*f[a-zA-Z]* /) == null, 'fail-on-error flag is back');
	assert(index(f.configs[0], 'write-out = "%{http_code}"') >= 0);
});

test('User-Agent monkey-business/<ver> is always sent, device headers only when given', function() {
	let f = fixture(true);
	f.net.fetchSubscription(URL);
	assert(index(f.configs[0], 'user-agent = "monkey-business\\/' + VERSION + '"') >= 0 ||
		index(f.configs[0], 'user-agent = "monkey-business/' + VERSION + '"') >= 0, f.configs[0]);
	assert(index(lc(f.configs[0]), 'x-hwid') < 0, 'x-hwid without a request');
	f.net.fetchSubscription(URL, { 'x-hwid': HWID, 'x-device-os': 'ImmortalWrt' });
	assert(index(f.configs[1], 'header = "x-hwid: ' + HWID + '"') >= 0, f.configs[1]);
	assert(index(f.configs[1], 'header = "x-device-os: ImmortalWrt"') >= 0, f.configs[1]);
	assert(index(f.configs[1], 'user-agent') >= 0);
});

test('owner fetch: profile UA replaces ours, no UA means an empty one, order and 256 cap kept', function() {
	let f = fixture(true), long = replace(sprintf('%0300d', 0), /0/g, 'v');
	f.net.fetchOwnerSubscription(URL, [ [ 'x-hwid', HWID ], [ 'user-agent', 'Happ/3.13.0' ], [ 'x-device-model', long ] ]);
	let lines = split(trim(f.configs[0]), '\n');
	assertEq(lines[4], 'user-agent = "Happ/3.13.0"');
	assertEq(lines[5], 'header = "x-hwid: ' + HWID + '"');
	assertEq(lines[6], 'header = "x-device-model: ' + substr(long, 0, 256) + '"');
	assertEq(lines[7], 'header = "accept:"');
	assertEq(length(lines), 8);
	assert(index(f.configs[0], 'monkey-business') < 0, 'our UA leaked into the owner request');
	f.net.fetchOwnerSubscription(URL, [ [ 'x-hwid', HWID ] ]);
	assert(index(f.configs[1], '\nuser-agent = ""\n') >= 0, f.configs[1]);
	f.net.fetchSubscription(URL, { 'x-device-model': long });
	assert(index(f.configs[2], 'header = "x-device-model: ' + substr(long, 0, 128) + '"') >= 0, f.configs[2]);
});

test('header values cannot inject config lines', function() {
	let f = fixture(true);
	f.net.fetchSubscription(URL, { 'x-device-model': 'R2S"\noutput = /tmp/evil' });
	assertEq(length(split(trim(f.configs[0]), '\n')), 6);
	assert(index(f.configs[0], '\noutput = /tmp/evil') < 0);
});

test('404 with an empty body is returned with x-hwid-* from the final response only', function() {
	let headers = 'HTTP/1.1 302 Found\r\nx-hwid-limit: 9\r\nLocation: /b\r\n\r\nHTTP/1.1 404 Not Found\r\nX-Hwid-Active: true\r\nx-hwid-not-supported: false\r\n';
	let result = fixture(true, { status: '404', body: null, headers: headers }).net.fetchSubscription(URL);
	assertEq(result, { status: 404, body: '', userinfo: '', hwid_headers: { 'x-hwid-active': 'true', 'x-hwid-not-supported': 'false' } });
});

test('truncated transfer is rejected despite a nonempty, parseable prefix', function() {
	assertEq(fixture(false).net.fetchSubscription(URL), null);
});

test('2xx without a body, missing status or missing headers is a failed fetch', function() {
	assertEq(fixture(true, { status: '200', body: null, headers: 'HTTP/1.1 200 OK\r\n' }).net.fetchSubscription(URL), null);
	assertEq(fixture(true, { status: '000', body: 'x', headers: 'HTTP/1.1 200 OK\r\n' }).net.fetchSubscription(URL), null);
	assertEq(fixture(true, { status: '200', body: 'x', headers: null }).net.fetchSubscription(URL), null);
});

test('HTTP/URL controls cannot start a transfer', function() {
	let f = fixture(true);
	assertEq(f.net.fetchSubscription('http://endpoint.example/sub'), null);
	assertEq(f.net.fetchSubscription('https://endpoint.example/\noutput=/tmp/unsafe'), null);
	assertEq(f.calls, []);
});
exit(run());
