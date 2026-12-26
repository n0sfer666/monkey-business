import { test, assert, assertEq, run } from '../harness.uc';
import { readfile } from 'fs';
import { atomicPrivate } from '../../src/runtime/private-store.uc';
import { netRuntime } from '../../src/runtime/net.uc';
import { sameHostRedirect } from '../../src/lib/redirect-target.uc';

const URL = 'https://sub.example.net/a?t=1';
const PAIRS = [ [ 'user-agent', 'Happ/3.13.0' ], [ 'x-hwid', '270DD26E-1A2B-4C3D-9E8F-0123456789AB' ], [ 'accept', 'text/plain' ] ];

function hop(status, location) {
	return { status: status, body: null, headers: 'HTTP/1.1 ' + status + ' Moved\r\nLocation: ' + location + '\r\n' };
}

function fixture(replies) {
	let calls = [], urls = [], configs = [];
	let net = netRuntime({ runCapture: function(cmd) {
		push(calls, cmd);
		let config = match(cmd, /--config ([^ ]+\/curl.conf)/)[1], directory = replace(config, /\/curl.conf$/, '');
		let text = readfile(config);
		push(configs, text);
		push(urls, json(substr(split(text, '\n')[0], 6)));
		let reply = replies[length(calls) - 1] || { status: '200', body: 'ok', headers: 'HTTP/1.1 200 OK\r\n' };
		if (reply.body != null) atomicPrivate(directory + '/body', reply.body);
		atomicPrivate(directory + '/headers', reply.headers);
		return { ok: true, code: 0, out: reply.status };
	} });
	return { net: net, calls: calls, urls: urls, configs: configs };
}

test('same-host target: absolute path and same origin pass, other host, http and scheme-relative do not', function() {
	assertEq(sameHostRedirect(URL, '/b?x=1'), 'https://sub.example.net/b?x=1');
	assertEq(sameHostRedirect(URL, 'https://SUB.example.net/c'), 'https://SUB.example.net/c');
	assertEq(sameHostRedirect(URL, 'https://evil.example/c'), null);
	assertEq(sameHostRedirect(URL, 'https://sub.example.net:8443/c'), null);
	assertEq(sameHostRedirect(URL, 'http://sub.example.net/c'), null);
	assertEq(sameHostRedirect(URL, '//evil.example/c'), null);
	assertEq(sameHostRedirect(URL, 'https://sub.example.net@evil.example/c'), null);
	assertEq(sameHostRedirect(URL, ''), null);
});

test('owner fetch follows same-host redirects itself, curl never follows', function() {
	let f = fixture([ hop('302', '/b'), hop('301', 'https://sub.example.net/c') ]);
	let result = f.net.fetchOwnerSubscription(URL, PAIRS);
	assertEq(result.status, 200);
	assertEq(f.urls, [ URL, 'https://sub.example.net/b', 'https://sub.example.net/c' ]);
	for (let cmd in f.calls) assert(index(cmd, ' -L') < 0 && index(cmd, 'max-redirs') < 0, cmd);
	assert(index(f.configs[2], 'header = "x-hwid: ') >= 0, f.configs[2]);
});

test('a redirect to another host fails without sending the profile there', function() {
	let f = fixture([ hop('302', 'https://evil.example/x') ]);
	assertEq(f.net.fetchOwnerSubscription(URL, PAIRS), null);
	assertEq(f.urls, [ URL ]);
});

test('more than five redirects fail', function() {
	let f = fixture(map([ 1, 2, 3, 4, 5, 6 ], function(i) { return hop('302', '/r' + i); }));
	assertEq(f.net.fetchOwnerSubscription(URL, PAIRS), null);
	assertEq(length(f.calls), 6);
});

test('a profile accept header is kept, no empty accept is added; the router path still lets curl follow', function() {
	let f = fixture([]);
	f.net.fetchOwnerSubscription(URL, PAIRS);
	assert(index(f.configs[0], 'header = "accept: text/plain"') >= 0, f.configs[0]);
	assert(index(f.configs[0], 'header = "accept:"') < 0, f.configs[0]);
	f.net.fetchSubscription(URL);
	assert(index(f.calls[1], ' -L --proto-redir \'=https\' --max-redirs 5') >= 0, f.calls[1]);
	assert(index(f.calls[1], 'timeout 28 ') >= 0 && index(f.calls[1], '--max-time 25 ') >= 0, f.calls[1]);
	let budget = int(match(f.calls[0], /--max-time ([0-9]+) /)[1]);
	assert(budget >= 1 && budget <= 25, f.calls[0]);
});

exit(run());
