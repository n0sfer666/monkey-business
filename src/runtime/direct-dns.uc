import { lstat, lsdir, mkdir, readfile, readlink, unlink } from 'fs';
import * as socket from 'socket';
import { generateDirectDns } from '../generator/xray.uc';
import { DIRECT_DNS_PORT, DIRECT_DNS_RELAY } from '../generator/direct-dns.uc';
import { dohBackupEnabled } from '../generator/doh-backup.uc';
import { processIdentity, ownsListener } from './listener.uc';
import { atomicPrivate, nonce, privateJson } from './private-store.uc';
import { DIRECT_DNS_CONF } from './paths.uc';

const SERVICE = 'monkey-business-dns';
const INIT = '/etc/init.d/' + SERVICE;
const GUARD = 'monkey_business_dns_guard';
const DNS_GROUP = '/sys/fs/cgroup/' + SERVICE;
const LIVE_GROUP = 'monkey-business-engines/live';
const LIMIT = 1048576;

function renderDirectDns(config) {
	let value = config != null ? generateDirectDns(config) : null;
	return value == null ? null : sprintf('%.J', value);
}

function validateDirectDns(sh, body) {
	if (body == null) return true;
	let path = '/tmp/mb-runtime/dns-test-' + nonce() + '.json';
	if (!atomicPrivate(path, body)) return false;
	let result = sh.runCapture('timeout 10 xray run -test -c ' + path + ' >/dev/null 2>&1');
	unlink(path);
	return result.ok;
}

function listedPid(sh) {
	let result = sh.runCapture('timeout 1 ubus call service list \'{"name":"' + SERVICE + '"}\' 2>/dev/null');
	try { return result.ok ? int(json(result.out)[SERVICE]?.instances?.resolver?.pid) : null; }
	catch (e) { return null; }
}

function socketInodes(proto) {
	let port = sprintf(':%04X', DIRECT_DNS_PORT), inodes = {};
	for (let file in ['/proc/net/' + proto, '/proc/net/' + proto + '6']) {
		for (let line in split(readfile(file) || '', '\n')) {
			let fields = split(trim(line), /[[:space:]]+/);
			if (substr(fields[1] || '', -5) == port && (proto == 'udp' || fields[3] == '0A'))
				inodes[fields[9]] = true;
		}
	}
	return inodes;
}

function directDnsOwner(sh) {
	let pid = listedPid(sh), identity = processIdentity(pid);
	if (identity == null) return null;
	let proc = '/proc/' + pid;
	if (lstat(proc)?.uid != 0 || readfile(proc + '/cmdline') != '/usr/bin/xray\0run\0-c\0' + DIRECT_DNS_CONF + '\0')
		return null;
	let tcp = socketInodes('tcp'), udp = socketInodes('udp');
	if (!length(tcp) || !length(udp)) return null;
	for (let fd in (lsdir(proc + '/fd') || [])) {
		let sock = match(readlink(proc + '/fd/' + fd) || '', /^socket:\[([0-9]+)\]$/);
		if (sock != null) { delete tcp[sock[1]]; delete udp[sock[1]]; }
	}
	return !length(tcp) && !length(udp) && processIdentity(pid) == identity ? { pid, identity } : null;
}

function directDnsRelaysReady(owner, config) {
	if (owner == null) return false;
	let ports = dohBackupEnabled(config.dns) ? DIRECT_DNS_RELAY : [DIRECT_DNS_RELAY[0]];
	for (let port in ports)
		if (!ownsListener(owner.pid, owner.identity, port)) return false;
	return true;
}

function waitReady(sh, previous) {
	let until = +split(readfile('/proc/uptime'), ' ')[0] + 4;
	while (+split(readfile('/proc/uptime'), ' ')[0] < until) {
		let owner = directDnsOwner(sh);
		if (owner != null && (previous == null || owner.pid != previous.pid || owner.identity != previous.identity))
			return true;
		socket.poll(50);
	}
	return false;
}

function guardDirectDns(sh, global) {
	let lan = global.lan_iface || 'br-lan';
	if (match(lan, /^[A-Za-z0-9_.-]{1,15}$/) == null) return false;
	mkdir(DNS_GROUP, 0o755);
	let group = lstat(DNS_GROUP);
	if (group == null || group.type != 'directory' || group.uid != 0 || (group.mode & 0o022)) return false;
	if (lstat('/sys/fs/cgroup/' + LIVE_GROUP) == null &&
		!sh.runCapture('timeout 5 sh /usr/share/monkey-business/diagnostic-guard.sh >/dev/null 2>&1').ok) return false;
	let ports = join(', ', DIRECT_DNS_RELAY), table = 'table inet ' + GUARD;
	let lanDns = `iifname "${lan}" th dport ${DIRECT_DNS_PORT} ct status dnat ct original proto-dst 53`;
	let relay = `iifname "lo" ip daddr 127.0.0.1 tcp dport { ${ports} }`;
	// TCP request sockets between SYN and accept do not expose a socket cgroup.
	// Authenticate each SYN, then retain the verdict only for this connection.
	let syn = 'tcp flags & (syn | ack) == syn', other = 'tcp flags & (syn | ack) != syn';
	let bit = '0x20000000', mark = `ct mark set ct mark | ${bit}`, known = `ct mark & ${bit} != 0`;
	let rules = table + '\ndelete ' + table + '\n' + table + ` {
		chain input {
			type filter hook input priority filter; policy accept;
			meta l4proto udp ${lanDns} socket cgroupv2 level 1 "${SERVICE}" return
			meta l4proto tcp ${lanDns} ${syn} socket cgroupv2 level 1 "${SERVICE}" ${mark} return
			meta l4proto tcp ${lanDns} ${other} ${known} return
			meta l4proto { tcp, udp } th dport ${DIRECT_DNS_PORT} drop
			${relay} ${syn} socket cgroupv2 level 2 "${LIVE_GROUP}" ${mark} return
			${relay} ${other} ${known} return
			ip daddr 127.0.0.1 tcp dport { ${ports} } counter drop
		}
		chain output {
			type filter hook output priority filter; policy accept;
			oifname "lo" ip daddr 127.0.0.1 tcp dport { ${ports} } meta skuid != 0 counter reject
		}
	}`;
	return sh.runCapture('printf %s ' + sh.shq(rules) + ' | timeout 3 nft -f - >/dev/null 2>&1').ok;
}

function startDirectDns(sh, body, global) {
	if (body == null) return null;
	let previous = directDnsOwner(sh), existing = privateJson(DIRECT_DNS_CONF, LIMIT);
	let changed = existing == null || readfile(DIRECT_DNS_CONF) != body;
	if (!guardDirectDns(sh, global)) return 'direct_dns_guard_failed';
	if (!changed && previous != null) return null;
	if (changed && !atomicPrivate(DIRECT_DNS_CONF, body)) return 'direct_dns_config_failed';
	if (!sh.runCapture('timeout 8 ' + INIT + ' start >/dev/null 2>&1').ok || !waitReady(sh, changed ? previous : null))
		return 'direct_dns_not_ready';
	return null;
}

function clearDirectDnsGuard(sh) {
	let table = 'table inet ' + GUARD;
	let listed = sh.runCapture('timeout 2 nft list tables 2>/dev/null');
	return listed.ok && (index(split(trim(listed.out), '\n'), table) < 0 ||
		sh.runCapture('timeout 3 nft delete ' + table + ' >/dev/null 2>&1').ok);
}

function stopDirectDns(sh, keepGuard) {
	let before = listedPid(sh), identity = processIdentity(before), exists = lstat(DIRECT_DNS_CONF) != null;
	if (before > 1 || exists) {
		if (!sh.runCapture('timeout 8 ' + INIT + ' stop >/dev/null 2>&1').ok) return false;
		for (let n = 0; n < 60 && identity != null && processIdentity(before) == identity; n++) socket.poll(50);
		if (identity != null && processIdentity(before) == identity) return false;
	}
	if (keepGuard) return !exists || unlink(DIRECT_DNS_CONF);
	return clearDirectDnsGuard(sh) && (!exists || unlink(DIRECT_DNS_CONF));
}

export { renderDirectDns, validateDirectDns, directDnsOwner, directDnsRelaysReady, guardDirectDns, clearDirectDnsGuard, startDirectDns, stopDirectDns };