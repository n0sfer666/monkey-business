const MAX_PAIRS = 32;
const MAX_VALUE = 256;
const DENY = {
	host: true, connection: true, 'keep-alive': true, 'proxy-connection': true, 'proxy-authorization': true,
	te: true, trailer: true, 'transfer-encoding': true, upgrade: true, expect: true, 'content-length': true,
	'content-type': true, 'accept-encoding': true, cookie: true, authorization: true, origin: true, referer: true,
	'if-none-match': true, 'if-modified-since': true, range: true, forwarded: true, via: true, 'x-real-ip': true,
};

function allowedName(name) {
	return type(name) == 'string' && match(name, /^[a-z0-9][a-z0-9-]{0,63}$/) != null &&
		DENY[name] !== true && index(name, 'x-forwarded-') != 0;
}

function cleanValue(value) {
	if (type(value) != 'string')
		return null;
	let v = trim(value);
	return (length(v) >= 1 && length(v) <= MAX_VALUE && match(v, /[^ -~]/) == null) ? v : null;
}

function validHwid(value) {
	return value != null && match(value, /^[A-Za-z0-9=-]{10,64}$/) != null;
}

function invalid(field, at) {
	return { error: 'owner_invalid_header', field: field, index: at };
}

function validateHeaders(pairs) {
	if (type(pairs) != 'array' || length(pairs) < 1 || length(pairs) > MAX_PAIRS)
		return invalid('headers', null);
	let out = [], seen = {}, hwid = 0;
	for (let i = 0; i < length(pairs); i++) {
		let p = pairs[i];
		let name = (type(p) == 'array' && length(p) == 2 && type(p[0]) == 'string') ? lc(trim(p[0])) : null;
		if (!allowedName(name) || seen[name])
			return invalid('name', i);
		let value = cleanValue(p[1]);
		if (value == null || (name == 'x-hwid' && !validHwid(value)))
			return invalid('value', i);
		seen[name] = true;
		if (name == 'x-hwid')
			hwid++;
		push(out, [name, value]);
	}
	return hwid == 1 ? { headers: out } : invalid('x-hwid', null);
}

function captureHeaders(raw) {
	let out = [], dropped = [], seen = {}, hwid = false;
	for (let key in (type(raw) == 'object' ? raw : {})) {
		let name = key;
		if (seen[name] || !allowedName(name))
			continue;
		seen[name] = true;
		let value = cleanValue(raw[key]);
		if (value == null || (name == 'x-hwid' && !validHwid(value)) || length(out) >= MAX_PAIRS) {
			push(dropped, name);
			continue;
		}
		if (name == 'x-hwid')
			hwid = true;
		push(out, [name, value]);
	}
	return { headers: out, dropped: dropped, hwid: hwid };
}

export { MAX_VALUE, validateHeaders, captureHeaders };
