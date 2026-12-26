import { domainName, publicIpv4 } from './corporate.uc';

const MAX_DIG_OUTPUT = 65536;
// Bound the 32-rule runtime snapshot and local DNS replies. Never apply a
// route to only part of a usable answer.
const MAX_ADDRESSES = 64;

function failure(code) { return { error: 'dns_' + code }; }

function answerName(value) {
	if (length(value) > 254 || substr(value, -1) != '.') return null;
	let name = lc(substr(value, 0, length(value) - 1));
	for (let label in split(name, '.'))
		if (!match(label, /^[a-z0-9_-]{1,63}$/)) return null;
	return name;
}

function parseDig(name, output, localAddresses) {
	if (type(output) != 'string' || type(name) != 'string' || domainName(name) != name)
		return failure('invalid_response');
	if (length(output) > MAX_DIG_OUTPUT) return failure('too_large');
	let status = null, expected = null, counted = 0, inAnswer = false, records = {};
	for (let raw in split(output, '\n')) {
		let line = trim(raw);
		if (!line) continue;
		let header = match(line, /^;; ->>HEADER<<- opcode: QUERY, status: ([A-Z0-9]+), id: [0-9]+$/);
		if (header != null) {
			if (status != null) return failure('invalid_response');
			status = header[1];
			continue;
		}
		let flags = match(line, /^;; flags: ([a-z ]+); QUERY: ([0-9]+), ANSWER: ([0-9]+), AUTHORITY: [0-9]+, ADDITIONAL: [0-9]+$/);
		if (flags != null) {
			if (expected != null || int(flags[2]) != 1 || index(split(flags[1], ' '), 'qr') < 0 ||
				index(split(flags[1], ' '), 'tc') >= 0) return failure('invalid_response');
			expected = int(flags[3]);
			continue;
		}
		if (substr(line, 0, 2) == ';;') {
			if (match(line, /^;; [A-Z]+ SECTION:$/)) inAnswer = line == ';; ANSWER SECTION:';
			continue;
		}
		if (substr(line, 0, 1) == ';' || !inAnswer) continue;
		counted++;
		let row = match(line, /^(\S+)\s+([0-9]+)\s+IN\s+(\S+)\s+(.+)$/);
		if (row == null || int(row[2]) > 2147483647) return failure('invalid_response');
		if (row[3] != 'A' && row[3] != 'CNAME') continue;
		let owner = answerName(row[1]);
		if (owner == null) continue;
		let rr = records[owner] ??= { alias: null, ipv4: [], ttl: 2147483647, invalid: false };
		rr.ttl = min(rr.ttl, int(row[2]));
		if (row[3] == 'CNAME') {
			let target = answerName(row[4]);
			if (target == null || (rr.alias != null && rr.alias != target)) rr.invalid = true;
			else rr.alias = target;
		} else {
			if (!match(row[4], /^[0-9]{1,3}(\.[0-9]{1,3}){3}$/)) rr.invalid = true;
			push(rr.ipv4, row[4]);
		}
	}
	if (status == null || expected == null || expected != counted) return failure('invalid_response');
	if (status == 'NXDOMAIN') return failure('nxdomain');
	if (status != 'NOERROR') return failure('failed');
	let seen = {}, ttl = 2147483647;
	while (records[name] != null) {
		let rr = records[name];
		if (seen[name] || rr.invalid || (rr.alias != null && length(rr.ipv4))) return failure('invalid_response');
		seen[name] = true;
		ttl = min(ttl, rr.ttl);
		if (rr.alias != null) { name = rr.alias; continue; }
		let unique = {};
		for (let address in rr.ipv4)
			if (publicIpv4(address, localAddresses)) unique[address] = true;
		let addresses = sort(keys(unique));
		if (length(addresses) > MAX_ADDRESSES) return failure('too_large');
		if (length(addresses)) return { addresses, ttl };
		break;
	}
	return failure('no_public_ipv4');
}

function updateDns(previous, result, now) {
	if (type(result?.addresses) == 'array' && length(result.addresses) && type(result.ttl) == 'int' && result.ttl >= 0) {
		let expires = now + result.ttl;
		return { addresses: result.addresses, expires, stale_until: expires + 300,
			retry_at: max(now + 1, expires), error: null };
	}
	let expires = previous?.expires ?? now, stale_until = previous?.stale_until ?? now;
	let retry_at = now + 10;
	if (now < stale_until) retry_at = min(retry_at, stale_until);
	return { addresses: now < stale_until ? previous.addresses : [], expires, stale_until, retry_at,
		error: result?.error ?? 'dns_failed' };
}

export { MAX_DIG_OUTPUT, parseDig, updateDns };
