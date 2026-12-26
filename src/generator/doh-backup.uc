import { isTrue } from '../lib/val.uc';

const DEFAULT_DOH = 'https://1.1.1.1/dns-query';

function dohBackupEnabled(dns) {
	return dns != null && isTrue(dns.doh_backup);
}

function parseDoh(url) {
	if (type(url) != 'string' || index(url, '#') >= 0 ||
		index(replace(url, /%[0-9a-f]{2}/ig, ''), '%') >= 0) return null;
	for (let i = 0; i < length(url); i++) {
		let byte = ord(url, i);
		if (byte <= 32 || byte == 92 || byte == 127) return null;
	}

	let parts = match(url, /^https:\/\/([a-z0-9.-]+|\[[0-9a-f:.]+\])(:([0-9]{1,5}))?([\/?].*)?$/i);
	if (parts == null || (parts[3] != null && (int(parts[3], 10) < 1 || int(parts[3], 10) > 65535)))
		return null;
	let host = lc(parts[1]), port = parts[3] == null ? 443 : int(parts[3], 10);
	if (substr(host, 0, 1) == '[') {
		let bytes = iptoarr(substr(host, 1, length(host) - 2));
		return length(bytes) == 16 ? { host: arrtoip(bytes), port } : null;
	}
	let name = replace(host, /\.$/, '');
	if (length(name) > 253) return null;
	let labels = split(name, '.');
	// Only accept standard dotted decimal for numeric hosts, never alternate IP spellings.
	if (match(labels[-1], /^(0x[0-9a-f]*|[0-9]+)$/) != null)
		return length(iptoarr(name)) == 4 ? { host, port } : null;
	for (let label in labels)
		if (length(label) > 63 || match(label, /^[a-z0-9]([a-z0-9-]*[a-z0-9])?$/) == null)
			return null;
	return { host, port };
}

function validMainDoh(url) {
	let endpoint = parseDoh(url);
	if (endpoint == null) return false;
	let host = replace(endpoint.host, /\.$/, '');
	if (host == 'dns.google' || host == '8.8.8.8' || host == '8.8.4.4' ||
		host == '2001:4860:4860::8888' || host == '2001:4860:4860::8844') return false;
	let bytes = iptoarr(host);
	return !(length(bytes) == 16 && substr(host, 0, 7) == '::ffff:' && bytes[12] == 8 && bytes[13] == 8 &&
		bytes[14] == bytes[15] && (bytes[14] == 8 || bytes[14] == 4));
}

function supportsDohBackup(version) {
	// This is the first version verified for both per-server tags and finalQuery ordering.
	let matchVersion = type(version) == 'string'
		? match(version, /^Xray ([0-9]{1,4})\.([0-9]{1,2})\.([0-9]{1,2})([[:space:]]|$)/) : null;
	if (matchVersion == null) return false;
	return int(matchVersion[1], 10) * 10000 + int(matchVersion[2], 10) * 100 + int(matchVersion[3], 10) >= 261031;
}

function validateDohBackup(dns, readXrayVersion) {
	if (!dohBackupEnabled(dns)) return null;
	if (!validMainDoh(dns.doh_url || DEFAULT_DOH)) return 'invalid_doh_backup_url';
	if (type(readXrayVersion) != 'function' || !supportsDohBackup(readXrayVersion()))
		return 'doh_backup_xray_unsupported';
	return null;
}

export { DEFAULT_DOH, dohBackupEnabled, parseDoh, supportsDohBackup, validMainDoh, validateDohBackup };
