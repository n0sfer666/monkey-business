// Independent exit-IP/leak check. It never increments VPN availability streaks.
import { readfile, lstat, unlink } from 'fs';
import { ownsListener } from './listener.uc';
import { diagnosticCredentials, diagnosticPort } from '../lib/diagnostic.uc';
import { listenerOwner } from './engine-listener.uc';
import { privateDirectory, atomicPrivate, nonce } from './private-store.uc';

function failure(reason, stage, code, status) {
	return { error: 'exit_probe_failed', reason: reason, stage: stage,
		curl_code: type(code) == 'int' && code >= 0 && code <= 255 ? code : null,
		http_status: status,
		retryable: index(['resolve_failed', 'connect_failed', 'proxy_failed', 'request_timeout', 'transfer_failed'], reason) >= 0 ||
			(reason == 'http_error' && (status == 429 || status >= 500)) };
}
function transferFailure(code, status) {
	// Numeric curl statuses only: never publish stderr or provider response bodies.
	// https://curl.se/docs/manpage.html#EXIT-CODES
	let reason = 'request_failed';
	if (code == 5 || code == 6) reason = 'resolve_failed';
	else if (code == 7) reason = 'connect_failed';
	else if (code == 97) reason = 'proxy_failed';
	else if (code == 28 || code == 124) reason = 'request_timeout';
	else if (index([35, 51, 58, 59, 60, 64, 66, 77, 80, 82, 83, 90, 91], code) >= 0) reason = 'tls_failed';
	else if (code == 63) reason = 'response_too_large';
	else if (code == 23) reason = 'response_write_failed';
	else if (index([1, 2, 3, 4, 26, 27, 43, 48, 126, 127], code) >= 0) reason = 'dependency_failed';
	else if (index([18, 52, 55, 56], code) >= 0) reason = 'transfer_failed';
	else if (code == 22) reason = 'http_error';
	return failure(reason, 'request', code, status);
}
function decodeResponse(raw) {
	let body;
	try { body = json(raw); } catch (e) { return failure('invalid_json', 'response', 0, null); }
	if (type(body) != 'object') return failure('invalid_response', 'response', 0, null);
	let ip = type(body.ip) == 'string' ? body.ip : type(body.query) == 'string' ? body.query : '';
	let bytes = iptoarr(ip);
	if (bytes == null) return failure('invalid_ip', 'response', 0, null);
	let country = type(body.country) == 'string' ? body.country : type(body.country_name) == 'string' ? body.country_name : '';
	let code = type(body.country_code) == 'string' ? body.country_code : type(body.countryCode) == 'string' ? body.countryCode : '';
	return { ip: arrtoip(bytes), country: substr(country, 0, 80), code: match(code, /^[A-Z]{2}$/) != null ? code : '' };
}

function probeExit(sh, proxy, domain, directory) {
	domain = domain || 'api.ip.sb';
	if (type(domain) != 'string' || length(domain) > 253 || match(domain, /^[A-Za-z0-9.-]+$/) == null)
		return { error: 'invalid_exit_host' };
	let forced = type(proxy) == 'object' ? proxy : null;
	if (forced != null && (!diagnosticPort(forced.port) || !diagnosticCredentials(forced.credentials) || !ownsListener(forced.pid, forced.identity, forced.port))) return { error: 'live_listener_missing' };
	if (proxy && forced == null && listenerOwner('/sys/fs/cgroup/monkey-business-engines/live', 10808) == null)
		return { error: 'live_listener_missing' };
	directory = directory || '/tmp/mb-runtime';
	if (!privateDirectory(directory)) return { error: 'unsafe_probe_directory' };
	let base = directory + '/exit-' + nonce(), result, stage = 'prepare', status = null;
	try {
		let url = 'https://' + domain + (domain == 'api.ip.sb' ? '/geoip' : '/json?fields=status,message,query,country,countryCode');
		let config = 'url = ' + sprintf('%J', url) + '\nuser-agent = "monkey-business-exit-check"\n' +
			'output = ' + sprintf('%J', base + '.body') + '\n' +
			(proxy ? 'proxy = "socks5h://127.0.0.1:' + (forced != null ? forced.port : 10808) + '"\nnoproxy = ""\n' +
				(forced != null ? 'proxy-user = ' + sprintf('%J', forced.credentials.user + ':' + forced.credentials.pass) + '\n' : '') : 'proxy = ""\n');
		if (!atomicPrivate(base + '.conf', config)) {
			result = failure('write_failed', stage, null, null);
		} else {
			stage = 'request';
			let fetched = sh.runCapture('umask 077; timeout 8 curl --disable --globoff -fsS --proto \'=https\' --max-time 6 ' +
				'--max-filesize 4096 --write-out \'%{http_code}\' --config ' + base + '.conf 2>/dev/null');
			let output = trim(fetched.out || '');
			if (match(output, /^[1-5][0-9]{2}$/) != null) status = int(output);
			stage = 'response';
			let st = lstat(base + '.body');
			if (!fetched.ok) result = transferFailure(fetched.code, status);
			else if (status == null) result = failure('invalid_response', stage, 0, null);
			else if (status < 200 || status >= 300) result = failure('http_error', stage, 0, status);
			else if (st == null || st.type != 'file') result = failure('invalid_response', stage, 0, status);
			else if (st.size > 4096) result = failure('response_too_large', stage, 0, status);
			else {
				result = decodeResponse(readfile(base + '.body'));
				if (result.error != null) result.http_status = status;
				else result = { probe: domain, ...result };
			}
		}
	} catch (e) { result = failure('internal_error', stage, null, status); }
	unlink(base + '.conf'); unlink(base + '.body'); return result;
}
export { probeExit };
