import { test, assert, assertEq, run } from '../harness.uc';
import { readfile, writefile, lsdir, lstat, rmdir } from 'fs';
import { probeExit } from '../../src/runtime/exit-probe.uc';

const DIR = '/tmp/mb-exit-probe-test';
function fixture(code, http, body) {
	return { runCapture: function(command) {
		assert(index(command, '--write-out') >= 0);
		assert(index(command, '--proto \'=https\'') >= 0);
		assert(index(command, '--max-time 6') >= 0 && index(command, 'timeout 8') >= 0);
		assert(index(command, '--location') < 0 && index(command, '--insecure') < 0);
		let config = match(command, /--config ([^ ]+)/)[1];
		assertEq(lstat(config).mode & 0o777, 0o600);
		assertEq(lstat(DIR).mode & 0o777, 0o700);
		let request = readfile(config), output = match(request, /output = "([^"]+)"/)[1];
		assert(index(request, 'url = "https://api.ip.sb/geoip"') >= 0);
		let responseCode = code, responseHttp = http, responseBody = body;
		if (http == 'provider') {
			if (index(request, 'user-agent = "monkey-business-exit-check"') >= 0) {
				responseCode = 0; responseHttp = '200'; responseBody = '{"ip":"203.0.113.1"}';
			} else {
				responseCode = 22; responseHttp = '403'; responseBody = 'synthetic-private-body';
			}
		}
		if (responseBody != null) writefile(output, responseBody);
		return { ok: responseCode == 0, code: responseCode, out: responseHttp };
	} };
}
function check(code, http, body) {
	let result = probeExit(fixture(code, http, body), false, null, DIR);
	assertEq(lsdir(DIR), [], 'temporary request and response removed');
	return result;
}
test('transport failures retain safe cause and HTTP metadata', function() {
	for (let item in [
		[6, 'resolve_failed', true], [7, 'connect_failed', true], [97, 'proxy_failed', true],
		[28, 'request_timeout', true], [124, 'request_timeout', true], [60, 'tls_failed', false],
		[63, 'response_too_large', false], [23, 'response_write_failed', false],
		[127, 'dependency_failed', false], [18, 'transfer_failed', true], [99, 'request_failed', false]
	]) {
		let result = check(item[0], '000', null);
		assertEq(result, { error: 'exit_probe_failed', reason: item[1], stage: 'request',
			curl_code: item[0], http_status: null, retryable: item[2] });
	}
	for (let status in [403, 429, 503]) {
		let result = check(22, '' + status, 'synthetic-private-body');
		assertEq(result.reason, 'http_error'); assertEq(result.http_status, status);
		assertEq(result.retryable, status != 403);
		assert(index(sprintf('%J', result), 'synthetic-private') < 0);
	}
});
test('successful HTTP requires bounded JSON with a valid IP', function() {
	assertEq(check(0, 'provider', null),
		{ probe: 'api.ip.sb', ip: '203.0.113.1', country: '', code: '' });
	assertEq(check(0, '200', '{').reason, 'invalid_json');
	assertEq(check(0, '200', 'null').reason, 'invalid_response');
	assertEq(check(0, '200', '{"country":"synthetic"}').reason, 'invalid_ip');
	assertEq(check(0, '200', '{"ip":{"unexpected":"object"}}').reason, 'invalid_ip');
	assertEq(check(0, '200', null).reason, 'invalid_response');
	assertEq(check(0, '302', '{"ip":"203.0.113.1"}').reason, 'http_error');
	assertEq(check(0, 'unexpected synthetic-private output', '{}').reason, 'invalid_response');
	let oversized = ''; for (let i = 0; i < 4097; i++) oversized += 'x';
	assertEq(check(0, '200', oversized).reason, 'response_too_large');
	assertEq(check(0, '200', '{"ip":"203.0.113.1","country_name":"Synthetic","country_code":"ZZ"}'),
		{ probe: 'api.ip.sb', ip: '203.0.113.1', country: 'Synthetic', code: 'ZZ' });
	assertEq(check(0, '200', '{"query":"2001:db8::1","country":{},"countryCode":17}'),
		{ probe: 'api.ip.sb', ip: '2001:db8::1', country: '', code: '' });
});
test('preflight errors do not start a request', function() {
	let sh = { runCapture: function() { die('unexpected request'); } };
	assertEq(probeExit(sh, false, 'host\n.invalid', DIR).error, 'invalid_exit_host');
	assertEq(probeExit(sh, { port: 1 }, null, DIR).error, 'live_listener_missing');
});
rmdir(DIR);
exit(run());
