import { VERSION } from './version.uc';

const MAX = 128;

function sanitize(value, max) {
	return trim(substr(trim(replace(type(value) == 'string' ? value : '', /[^ -~]/g, '')), 0, max || MAX));
}

function releaseField(text, key) {
	for (let line in split(text || '', '\n'))
		if (index(line, key + '=') == 0)
			return replace(trim(substr(line, length(key) + 1)), /^['"]|['"]$/g, '');
	return '';
}

function userAgent() {
	return 'monkey-business/' + VERSION;
}

function deviceHeaders(readfile) {
	let release = readfile('/etc/openwrt_release'), out = {};
	let values = { 'x-device-os': releaseField(release, 'DISTRIB_ID'), 'x-ver-os': releaseField(release, 'DISTRIB_RELEASE'),
		'x-device-model': readfile('/tmp/sysinfo/model') };
	for (let name in values) {
		let v = sanitize(values[name]);
		if (v != '') out[name] = v;
	}
	return out;
}

export { sanitize, userAgent, deviceHeaders };
