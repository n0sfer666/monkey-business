// Всё, что ходит в сеть с устройства: подписка, пинг, эфемерная проба кандидата, проверка выхода.
// Фабрика, а не голые функции: сюда прокидываются запуск команд и рантайм hysteria.

import { readfile, lstat, unlink, rmdir } from 'fs';
import { privateDirectory, atomicPrivate, nonce } from './private-store.uc';
import { probeExit } from './exit-probe.uc';
import { acquireSlots, releaseSlots } from './probe-slots.uc';
import { sanitize, userAgent } from './device-headers.uc';
import { MAX_VALUE as OWNER_MAX } from '../lib/owner-headers.uc';
import { MAX_REDIRECTS, sameHostRedirect } from '../lib/redirect-target.uc';

const FETCH_SECS = 25;

function netRuntime(sh, hysteria, stat_) {
	let runCapture = sh.runCapture;

	function responseHeaders(text) {
		let userinfo = '', hwid = {}, location = '';
		for (let line in split(text || '', '\n')) {
			let name = lc(trim(substr(line, 0, index(line, ':')))), value = trim(substr(line, index(line, ':') + 1));
			if (index(line, 'HTTP/') == 0) { userinfo = ''; hwid = {}; location = ''; }
			else if (index(line, ':') < 1) continue;
			else if (name == 'subscription-userinfo') userinfo = value;
			else if (index(name, 'x-hwid-') == 0) hwid[name] = value;
			else if (name == 'location') location = value;
		}
		return { userinfo: userinfo, hwid: hwid, location: location };
	}

	function curlConfig(url, base, ua, pairs, max) {
		let config = 'url = ' + sprintf('%J', url) + '\noutput = ' + sprintf('%J', base + '/body') +
			'\ndump-header = ' + sprintf('%J', base + '/headers') + '\nwrite-out = "%{http_code}"\nuser-agent = ' +
			sprintf('%J', sanitize(ua, max)) + '\n';
		for (let pair in pairs)
			config += 'header = ' + sprintf('%J', pair[0] + (pair[1] == null ? ':' : ': ' + sanitize(pair[1], max))) + '\n';
		return config;
	}

	function fetchWith(url, ua, pairs, max, follow, budget) {
		if (type(url) != 'string' || length(url) > 8192 || match(url, /^https:\/\//i) == null ||
			match(url, /[[:space:][:cntrl:]]/) != null) return null;
		let base = '/tmp/mb-runtime/sub-' + nonce();
		if (!privateDirectory('/tmp/mb-runtime') || !privateDirectory(base)) return null;
		let result = null;
		try {
			if (!atomicPrivate(base + '/curl.conf', curlConfig(url, base, ua, pairs, max))) die('write_failed');
			let redirects = follow ? ' -L --proto-redir \'=https\' --max-redirs ' + MAX_REDIRECTS : '';
			let downloaded = runCapture('umask 077; timeout ' + (budget + 3) + ' curl --disable --globoff -sS --proto \'=https\'' +
				redirects + ' --max-time ' + budget + ' --max-filesize 2097152 --config ' + base + '/curl.conf 2>/dev/null');
			let code = match(trim(downloaded.out), /^[1-5][0-9][0-9]$/), status = code != null ? int(code[0]) : 0;
			let body = lstat(base + '/body'), header = lstat(base + '/headers'), success = status >= 200 && status < 300;
			if (!downloaded.ok || status == 0 || (success && (body == null || body.size < 1)) ||
				(body != null && body.size > 2097152) || header == null || header.size > 262144) die('fetch_failed');
			let parsed = responseHeaders(readfile(base + '/headers'));
			result = { status: status, body: body != null ? readfile(base + '/body') : '', userinfo: parsed.userinfo,
				hwid_headers: parsed.hwid };
			if (status >= 300 && status < 400) result.location = parsed.location;
		} catch (e) {}
		for (let file in ['curl.conf', 'body', 'headers']) unlink(base + '/' + file);
		rmdir(base); return result;
	}

	function fetchSubscription(url, headers) {
		headers = type(headers) == 'object' ? headers : {};
		return fetchWith(url, userAgent(), map(keys(headers), function(name) { return [ name, headers[name] ]; }), null, true, FETCH_SECS);
	}

	function fetchOwnerSubscription(url, pairs) {
		let ua = '', rest = [], accept = false;
		for (let pair in pairs) {
			if (pair[0] == 'user-agent') ua = pair[1];
			else push(rest, pair);
			if (pair[0] == 'accept') accept = true;
		}
		if (!accept) push(rest, [ 'accept', null ]);
		let deadline = time() + FETCH_SECS;
		for (let hop = 0; hop <= MAX_REDIRECTS; hop++) {
			let left = deadline - time();
			if (left < 1)
				return null;
			let result = fetchWith(url, ua, rest, OWNER_MAX, false, left);
			if (result == null || result.status < 300 || result.status > 399)
				return result;
			url = sameHostRedirect(url, result.location);
			if (url == null)
				return null;
		}
		return null;
	}

	return {
		fetchSubscription: fetchSubscription,
		fetchOwnerSubscription: fetchOwnerSubscription,
		checkExit: function(domain) {
			let slots = acquireSlots('manual', true);
			if (slots == null) return { error: 'busy' };
			let result = probeExit(sh, true, domain); releaseSlots(slots); return result;
		},
	};
}

export { netRuntime };
