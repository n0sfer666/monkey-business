import { IFACES, STATES, HEALTH_REASONS, RECOVERY_ACTIONS, RECOVERY_RESULTS, oneOf, rpcCode } from './incident-vocabulary.uc';

const MAX_LINE = 4096;
const ERROR = ['err', 'crit', 'alert', 'emerg'];
const COMPONENTS = {
	kernel: 'kernel', procd: 'procd', netifd: 'network', firewall: 'firewall', dnsmasq: 'dnsmasq',
	odhcpd: 'dhcp', odhcp6c: 'dhcp', udhcpc: 'dhcp', rpcd: 'rpcd', uhttpd: 'luci', dropbear: 'ssh',
	crond: 'cron', cron: 'cron', logd: 'logd', ubusd: 'ubus', 'monkey-business': 'monkey_business',
	'mb-event': 'monkey_business', 'mb-incident': 'monkey_business', 'mb-nicwatch': 'network',
	'mb-subupdate': 'subscriptions', 'engine-run.sh': 'vpn_engine', xray: 'xray', hysteria: 'hysteria'
};
const FACILITIES = ['kern', 'user', 'mail', 'daemon', 'auth', 'syslog', 'lpr', 'news', 'uucp', 'cron', 'authpriv',
	'ftp', 'local0', 'local1', 'local2', 'local3', 'local4', 'local5', 'local6', 'local7'];
const LINKS = ['wan', 'wan6', 'lan', 'br-lan', 'eth0', 'eth1', 'lan1', 'lan2', 'lan3', 'lan4'];
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const PROCD_SERVICES = { log: 'logd', rpcd: 'rpcd', uhttpd: 'luci', network: 'network', dnsmasq: 'dnsmasq',
	odhcpd: 'dhcp', firewall: 'firewall' };

function transition(component, source, event, previous, current, reason) {
	let out = { component, source, event, previous, current };
	if (reason != null) out.reason = reason;
	return out;
}

function protocol(message, now) {
	let m = match(message, /^v1 (-|[0-9]{1,10}(\.[0-9]{1,3})?) ([a-z0-9_. -]{1,160})$/);
	if (m == null) return null;
	let p = split(m[3], ' '), out;
	switch (p[0]) {
	case 'rpc':
		if (length(p) != 3 || rpcCode(p[1], p[2]) != p[2]) return null;
		out = { component: 'rpc', event: 'failure', method: p[1], code: p[2] };
		break;
	case 'health':
		if (length(p) != 5 || !oneOf(['https', 'udp'], p[1]) || !oneOf(STATES, p[2]) ||
			!oneOf(STATES, p[3]) || p[2] == p[3] || (p[4] != '-' && !oneOf(HEALTH_REASONS, p[4]))) return null;
		out = transition('observer', p[1], 'health', p[2], p[3], p[4] == '-' ? null : p[4]);
		break;
	case 'health_context_changed':
		if (length(p) != 2 || !match(p[1], /^[0-9]{1,10}\.[0-9]{2}$/) || +p[1] > now) return null;
		out = transition('observer', 'freshness', 'health', 'fresh', 'stale', 'context_changed');
		out.invalidated_measurement = +p[1];
		break;
	case 'iface':
		if (length(p) != 5 || !oneOf(IFACES, p[1]) || !oneOf(['interface', 'route'], p[2]) ||
			!oneOf(STATES, p[3]) || !oneOf(STATES, p[4]) || p[3] == p[4]) return null;
		out = transition('network', p[1], p[2], p[3], p[4]);
		break;
	case 'listener': {
		if (length(p) != 3 || (p[2] == '-' && oneOf(['-', 'down'], p[1]))) return null;
		let known = oneOf(['-', 'down'], p[1]);
		let pids = known ? [p[2]] : [p[1], p[2]];
		for (let pid in pids)
			if (pid != '-' && (!match(pid, /^[0-9]{1,7}$/) || +pid < 2 || +pid > 4194304)) return null;
		let previous = p[1] == '-' ? 'unknown' : (known ? 'down' : 'up');
		out = transition('xray', 'listener', 'listener', previous, p[2] == '-' ? 'down' : 'up');
		if (!known) out.previous_instance = +p[1];
		if (p[2] != '-') out.instance = +p[2];
		break;
	}
	case 'recovery':
		if (length(p) != 4 || !oneOf(keys(RECOVERY_RESULTS), p[2]) || !oneOf(RECOVERY_RESULTS[p[2]], p[3]) ||
			(p[2] == 'recovered' ? p[1] != '-' : !oneOf(RECOVERY_ACTIONS, p[1]))) return null;
		out = { component: 'recovery', event: p[2], reason: p[3] };
		if (p[1] != '-') out.step = p[1];
		break;
	default:
		return null;
	}
	if (m[1] != '-' && +m[1] <= now) out.uptime = +m[1];
	return out;
}

function dnsFailure(message, pid, wall, lookupRole) {
	if (!match(message, /\[Error\]( \[[0-9]+\])? (app|proxy)\/dns:/)) return null;
	let reason = 'dns_error';
	if (match(message, /deadline exceeded|i\/o timeout|timed? out|timeout/i)) reason = 'timeout';
	else if (match(message, /SERVFAIL|server failure/i)) reason = 'servfail';
	else if (match(message, /failed to retrieve|failed to exchange|connection (reset|closed|refused)|broken pipe|unexpected EOF|stream error/i))
		reason = 'transfer_failure';
	let endpoints = match(message, /(^| )Post "(https?:\/\/[^"[:space:]]+)"/g);
	let role = pid != null && length(endpoints ?? []) == 1 ? lookupRole(pid, endpoints[0][2], wall) : null;
	return { component: 'xray', event: 'dns_failure', reason, role: oneOf(['primary', 'backup'], role) ? role : 'unknown' };
}

function kernelError(message) {
	if (match(message, /Out of memory:|oom-kill:|oom_reaper:|invoked oom-killer/)) return ['memory', 'oom'];
	if (match(message, /EXT4-fs.*(Remounting filesystem read-only|read-only filesystem)/i)) return ['storage', 'ext4_read_only'];
	if (match(message, /EXT4-fs (error|warning)|JBD2:.*(error|abort)/i)) return ['storage', 'ext4_error'];
	if (match(message, /I\/O error|mmc[0-9]+:.*(error|timed out)|Buffer I\/O/i)) return ['storage', 'disk_io'];
	if (match(message, /(^| )usb [0-9][0-9.-]*: USB disconnect( |,|$)/)) return ['usb', 'usb_disconnect'];
	return null;
}

function makeClassifier(lookupRole) {
	let links = {};
	return function(line, now) {
		if (type(line) != 'string' || length(line) > MAX_LINE || index(line, '\x00') >= 0) return null;
		let m = match(line, /^((Mon|Tue|Wed|Thu|Fri|Sat|Sun) (Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) [ 0-9][0-9] [0-9]{2}:[0-9]{2}:[0-9]{2} [0-9]{4}) ([a-z0-9-]+)\.(emerg|alert|crit|err|warn|warning|notice|info|debug) (.*)$/);
		if (m == null) return null;
		let entry = match(m[6], /^([a-zA-Z0-9_./-]{1,64})(\[([0-9]{1,7})\])?: (.*)$/);
		let tag = entry?.[1], severity = m[5] == 'warn' ? 'warning' : m[5], message = entry?.[4] ?? m[6], out, stamp;
		if (tag == 'mb-incident-log') return null;
		let facility = oneOf(FACILITIES, m[4]) ? m[4] : 'unknown';
		let wall = sprintf('%s-%02d-%02dT%s', substr(m[1], 20, 4), index(MONTHS, m[3]) + 1,
			+substr(m[1], 8, 2), substr(m[1], 11, 8));
		let pid = +entry?.[3];
		if (pid <= 1 || pid > 4194304) pid = null;
		let component = tag != null && exists(COMPONENTS, tag) ? COMPONENTS[tag] : 'unknown';
		if (tag == 'mb-incident') out = protocol(message, now);
		else if (component == 'cron' && facility == 'cron' && severity == 'err' &&
			match(message, /^(USER [^[:space:]]+ pid [0-9]+ cmd .+|\([^()]+\) CMD \(.*\))$/)) return null;
		else if (tag == 'mb-event') {
			if (match(message, /^boothealth: unclean shutdown detected \(/)) out = { component: 'boot', event: 'unclean_shutdown' };
			else if (match(message, /^boothealth: root fs was read-only at boot /)) out = { component: 'storage', event: 'fault', reason: 'ext4_read_only' };
		} else if (tag == 'xray' || tag == 'engine-run.sh') {
			if (match(message, /(^| )from [^[:space:]]+ accepted /)) return null;
			out = dnsFailure(message, pid, wall, lookupRole);
			if (out == null && match(message, /\[Warning\] core: Xray [0-9][^[:space:]]* started$/))
				out = { component: 'xray', event: 'started' };
			if (out != null && pid != null) out.instance = pid;
		} else if (tag == 'procd') {
			let crash = match(message, /^(Instance|Service) ([a-z-]+)::([a-zA-Z0-9_-]+) .*crash loop/);
			if (crash != null && crash[2] == 'monkey-business' && crash[3] == 'instance1')
				out = { component: 'xray', event: 'stopped', reason: 'crash_loop' };
			else if (crash != null && crash[2] == 'monkey-business' && crash[3] == 'hysteria')
				out = { component: 'hysteria', event: 'stopped', reason: 'crash_loop' };
			else if (crash != null && exists(PROCD_SERVICES, crash[2]))
				out = { component: PROCD_SERVICES[crash[2]], event: 'restart_failed', reason: 'crash_loop' };
		} else if (facility == 'kern' && tag == 'kernel') {
			let timed = match(message, /^\[ *([0-9]{1,10}\.[0-9]{1,9})\] ?(.*)$/);
			if (timed != null) { stamp = +timed[1]; message = timed[2]; }
			let fault = kernelError(message);
			if (fault != null) out = { component: fault[0], event: 'fault', reason: fault[1] };
		}
		if (out == null && (tag == 'netifd' || (facility == 'kern' && tag == 'kernel'))) {
			let carrier;
			if (tag == 'netifd') {
				carrier = match(message, /^Network device '([^']+)' link is (up|down)$/);
				if (carrier == null) {
					let found = match(message, /^Interface '([^']+)' has link connectivity( loss)?$/);
					if (found != null) carrier = [found[0], found[1], found[2] ? 'down' : 'up'];
				}
			}
			else {
				let found = match(message, /(^| )([a-z0-9-]+): Link is (Up|Down)( |$)/);
				if (found != null) carrier = [found[0], found[2], found[3]];
			}
			if (carrier != null && oneOf(LINKS, carrier[1])) {
				let source = carrier[1], state = lc(carrier[2]), previous = links[source] ?? 'unknown';
				if (state == previous) return null;
				out = transition('network', source, 'carrier', previous, state);
				links[source] = state;
			}
		}
		if (out == null && oneOf(ERROR, severity)) {
			out = { component, event: 'system_error' };
			if (component == 'unknown') out.facility = facility;
		}
		if (out == null) return null;
		out.time = wall;
		out.severity = severity;
		if (out.event == 'dns_failure' && !oneOf(ERROR, severity)) {
			out.syslog_severity = severity;
			out.severity = 'err';
		}
		if (stamp != null && stamp <= now) out.uptime = stamp;
		return out;
	};
}

export { MAX_LINE, makeClassifier };
