import { captureHeaders } from '../lib/owner-headers.uc';
import { privateAddress } from '../lib/private-ip.uc';

const TITLE = 'monkey-business: захват';
const NAMES = {
	captured: '✅ Данные получены — удалите эту подписку',
	no_hwid: '⚠️ Включите отправку HWID в Happ и обновите подписку',
};
const NOT_FOUND = { status: '404 Not Found', headers: [], body: '' };
const FAILED = { status: '500 Internal Server Error', headers: [], body: '' };

function captureToken(path) {
	let m = match(type(path) == 'string' ? path : '', /^\/([0-9a-f]{32})$/);
	return m != null ? m[1] : null;
}

function percent(text) {
	let out = '';
	for (let i = 0; i < length(text); i++) {
		let c = ord(text, i);
		out += (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5a) || (c >= 0x61 && c <= 0x7a) ||
			c == 0x2d || c == 0x2e || c == 0x5f || c == 0x7e ? chr(c) : sprintf('%%%02X', c);
	}
	return out;
}

function stubLink(name) {
	return 'vless://00000000-0000-0000-0000-000000000000@127.0.0.1:1?security=none&type=tcp#' + percent(name);
}

function stub(name, head) {
	return { status: '200 OK', body: head ? '' : b64enc(stubLink(name)), headers: [
		['Content-Type', 'text/plain'], ['Profile-Title', 'base64:' + b64enc(TITLE)], ['Profile-Update-Interval', '24'],
	] };
}

function handleCapture(req, record, now) {
	if (!privateAddress(req.remote) || type(record) != 'object' || type(record.expires) != 'int' || record.expires <= now)
		return { response: NOT_FOUND, record: null };
	if (req.method != 'GET' && req.method != 'HEAD')
		return { response: { status: '405 Method Not Allowed', headers: [['Allow', 'GET, HEAD']], body: '' }, record: null };
	if (record.state == 'captured')
		return { response: stub(NAMES.captured, req.method == 'HEAD'), record: null };
	if (req.method == 'HEAD')
		return { response: stub(NAMES.no_hwid, true), record: null };
	let got = captureHeaders(req.headers);
	if (!got.hwid)
		return { response: stub(NAMES.no_hwid, false), record: { ...record, reject: 'no_hwid', dropped: got.dropped } };
	return { response: stub(NAMES.captured, false), record: { ...record, state: 'captured', reject: null,
		headers: got.headers, dropped: got.dropped, captured_at: now } };
}

function settleCapture(store, token, req, now) {
	return store.locked(function() {
		let out = handleCapture(req, token != null ? store.read(token) : null, now);
		if (out.record == null)
			return out.response;
		return store.write(token, out.record) ? out.response : FAILED;
	});
}

function cgiResponse(res) {
	let head = 'Status: ' + res.status + '\r\n';
	for (let h in res.headers)
		head += h[0] + ': ' + h[1] + '\r\n';
	return head + '\r\n' + res.body;
}

export { NAMES, NOT_FOUND, FAILED, captureToken, stubLink, handleCapture, settleCapture, cgiResponse };
