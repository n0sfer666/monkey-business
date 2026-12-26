import { lstat, readfile } from 'fs';
import { atomicPrivate, privateDirectory, privateJson } from './private-store.uc';
import { processIdentity } from './listener.uc';
import { fresh } from '../lib/health.uc';
import { IFACES, oneOf } from './incident-vocabulary.uc';
import { enginePid, incidentIface } from './incident-emit.uc';
import { runBounded } from './shell.uc';
import { fingerprint } from './fingerprint.uc';

const ROOT = '/tmp/mb-runtime';
const ENGINE = ROOT + '/incident-xray.json';
const BOOT = '/proc/sys/kernel/random/boot_id';
const CONF = '/etc/monkey-business/xray.json';

function bootId() {
	let id = trim(readfile(BOOT, 64) || '');
	return match(id, /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/) != null ? id : null;
}

function commandOutput(command, limit) {
	let result = runBounded(command, limit);
	return result.ok ? result.out : null;
}

function wallClock(epoch) {
	if (epoch != null && (type(epoch) != 'int' || epoch < 0 || epoch > 999999999999)) return null;
	let value = trim(commandOutput('LC_ALL=C date ' + (epoch == null ? '' : '-d @' + epoch + ' ') + '+%Y-%m-%dT%H:%M:%S 2>/dev/null', 32) || '');
	return match(value, /^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}$/) != null ? value : null;
}

function resolverKey(value) {
	if (type(value) != 'string' || length(value) > 512 || !match(value, /^https:\/\/[^[:space:]]+$/)) return null;
	try { return fingerprint(value); } catch (_) { return null; }
}

function captureEngine(rawPid) {
	if (enginePid(+rawPid) == null || !privateDirectory(ROOT)) return;
	let identity = processIdentity(+rawPid), st = lstat(CONF), started = wallClock();
	if (identity == null || started == null || st?.type != 'file' || st.uid != 0 || st.size > 4194304) return;
	let config = json(readfile(CONF, 4194304)), primary = null, backup = null;
	if (type(config?.dns?.servers) != 'array') return;
	for (let server in config.dns.servers) {
		if (type(server) == 'string') primary = resolverKey(server) ?? primary;
		else if (server?.tag == 'doh-primary') primary = resolverKey(server.address);
		else if (server?.tag == 'doh-backup') backup = resolverKey(server.address);
	}
	// Use the resolver fingerprints belonging to this process rather than the current UCI.
	atomicPrivate(ENGINE, sprintf('%J', { pid: +rawPid, identity, started, primary, backup }));
}

function resolverRole(pid, url, wall) {
	let info = privateJson(ENGINE, 4096);
	if (info?.pid != pid || wall < info.started || processIdentity(pid) != info.identity || info.primary == info.backup) return null;
	let key = resolverKey(url);
	if (key == null) return null;
	if (key == info.primary) return 'primary';
	return key == info.backup ? 'backup' : null;
}

function observedRoute(iface, status) {
	if (iface != 'lan') {
		if (type(status?.route) != 'array') return null;
		let target = iface == 'wan6' ? '::' : '0.0.0.0';
		for (let route in status.route) if (route?.target == target && route.mask == 0) return 'up';
		return 'down';
	}
	let dev = status?.l3_device;
	if (type(dev) != 'string' || !match(dev, /^[A-Za-z0-9_][A-Za-z0-9_.:-]{0,14}$/)) return null;
	let v4 = commandOutput('ip -4 route show dev ' + dev + ' scope link 2>/dev/null', 32768);
	let v6 = commandOutput('ip -6 route show dev ' + dev + ' 2>/dev/null', 32768);
	if (v4 != null && trim(v4) != '') return 'up';
	for (let route in split(v6 ?? '', '\n'))
		if (match(route, /^[0-9a-f]*:/i) && !match(route, /^fe80:/i)) return 'up';
	return v4 != null && v6 != null ? 'down' : null;
}

function observeIface(iface, action) {
	if (!oneOf(IFACES, iface) || !oneOf(['ifup', 'ifdown', 'ifupdate', 'iflink'], action) || !privateDirectory(ROOT)) return;
	let path = ROOT + '/incident-iface-' + iface + '.json';
	let raw = commandOutput('ubus -t 1 call network.interface.' + iface + ' status 2>/dev/null', 32768);
	let status = raw == null ? null : json(raw);
	let previous = privateJson(path, 128) ?? { interface: 'unknown', route: 'unknown' };
	let next = { ...previous };
	if (action == 'ifup') next.interface = 'up';
	else if (action == 'ifdown') next.interface = 'down';
	else if (status?.up === true) next.interface = 'up';
	else if (status?.up === false) next.interface = 'down';
	if (next.interface == 'down') next.route = 'down';
	else if (next.interface == 'up') next.route = observedRoute(iface, status) ?? next.route;
	if ((next.interface != previous.interface || next.route != previous.route) && atomicPrivate(path, sprintf('%J', next))) {
		incidentIface(iface, 'interface', previous.interface, next.interface);
		incidentIface(iface, 'route', previous.route, next.route);
	}
}

function healthFreshness(boot, now, invalidated) {
	let health = privateJson(ROOT + '/health.json', 65536);
	if (health?.context?.boot != boot || health.measured == null) return null;
	return health.measured > invalidated && fresh(health, now) ? 'fresh' : 'stale';
}

export { ROOT, bootId, wallClock, captureEngine, resolverRole, observeIface, healthFreshness };
