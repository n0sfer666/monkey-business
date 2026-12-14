const PREFIX = 'monkey-business:';
const DMI_STUBS = [ '03000200-0400-0500-0006-000700080009', 'to be filled by o.e.m.', 'default string', '0123456789',
	'not specified' ];

function clean(raw) {
	if (type(raw) != 'string') return '';
	let nul = index(raw, chr(0));
	return trim(nul >= 0 ? substr(raw, 0, nul) : raw);
}

function junk(value) {
	let v = lc(value), alnum = replace(v, /[^0-9a-z]/g, '');
	return alnum == '' || match(alnum, /^0+$/) != null || match(alnum, /^f+$/) != null || index(DMI_STUBS, v) >= 0;
}

function serial(raw) {
	let v = clean(raw);
	return junk(v) ? null : v;
}

function mac(raw) {
	let v = lc(clean(raw));
	if (match(v, /^[0-9a-f]{2}(:[0-9a-f]{2}){5}$/) == null || junk(v) || (hex(substr(v, 0, 2)) & 1)) return null;
	return v;
}

function cpuSerial(io) {
	for (let line in split(io.readfile('/proc/cpuinfo') || '', '\n')) {
		let m = match(line, /^Serial[ \t]*:(.*)$/);
		if (m != null) return serial(m[1]);
	}
	return null;
}

function boardJson(io) {
	try {
		let b = json(io.readfile('/etc/board.json') || '');
		return type(b) == 'object' ? b : {};
	} catch (e) {
		return {};
	}
}

function labelMac(io) {
	let system = boardJson(io).system;
	return type(system) == 'object' ? mac(system.label_macaddr) : null;
}

function wanDevice(io) {
	let net = boardJson(io).network, wan = type(net) == 'object' ? net.wan : null;
	let name = type(wan) == 'object' ? (wan.device || wan.ifname) : null;
	return type(name) == 'string' && match(name, /^[A-Za-z0-9._-]+$/) != null ? name : null;
}

function nicMac(io) {
	let wan = wanDevice(io), names = wan != null ? [ wan ] : [];
	for (let n in sort(io.lsdir('/sys/class/net') || []))
		if (n != wan && match(n, /^eth[0-9]+$/) != null) push(names, n);
	for (let n in names) {
		let base = '/sys/class/net/' + n + '/';
		if (clean(io.readfile(base + 'addr_assign_type')) != '0') continue;
		let v = mac(io.readfile(base + 'address'));
		if (v != null) return v;
	}
	return null;
}

function phyMac(io) {
	for (let p in sort(io.lsdir('/sys/class/ieee80211') || [])) {
		let v = match(p, /^phy[0-9]+$/) != null ? mac(io.readfile('/sys/class/ieee80211/' + p + '/macaddress')) : null;
		if (v != null) return v;
	}
	return null;
}

const SOURCES = [
	function(io) { return serial(io.readfile('/sys/firmware/devicetree/base/serial-number')); },
	cpuSerial,
	function(io) { return serial(io.readfile('/sys/class/dmi/id/product_uuid')); },
	function(io) { return serial(io.readfile('/sys/class/dmi/id/board_serial')); },
	labelMac,
	nicMac,
	phyMac,
];

function hwidSource(io) {
	for (let source in SOURCES) {
		let v = source(io);
		if (v != null) return v;
	}
	return null;
}

function deviceHwid(io) {
	let value = hwidSource(io);
	if (value == null) return null;
	let digest = io.sha256(PREFIX + value);
	return type(digest) == 'string' && match(digest, /^[0-9a-f]{64}$/) != null ? substr(digest, 0, 32) : null;
}

export { hwidSource, deviceHwid };
