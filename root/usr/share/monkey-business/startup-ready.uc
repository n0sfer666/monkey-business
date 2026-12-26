// External init holds the shared mutation/procd locks throughout this hook.
import { readfile, unlink, lstat } from 'fs';
import * as socket from 'socket';
import * as sh from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/shell.uc';
import { privateJson, atomicPrivate } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/private-store.uc';
import { listenerOwner, engineIdentities, acceptedOwner } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/engine-listener.uc';
import { endTransition } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/corporate-transition.uc';
import { directBypass } from '/usr/share/rpcd/ucode/lib/monkey-business/lib/bypass.uc';
import { DIRECT_DNS_PORT } from '/usr/share/rpcd/ucode/lib/monkey-business/generator/direct-dns.uc';
import { DIRECT_DNS_CONF } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/paths.uc';
import { renderDirectDns, directDnsRelaysReady, startDirectDns, stopDirectDns } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/direct-dns.uc';
import { storeApplied } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/applied.uc';
let path = '/tmp/mb-runtime/startup.json', pending = privateJson(path, 6291456);
if (pending == null) exit(1);
let group = '/sys/fs/cgroup/monkey-business-engines/live', mode = ARGV[0];
let errorPath = '/tmp/mb-runtime/routing-error.json';
function fail(error) {
	atomicPrivate(errorPath, sprintf('%J', { error: error }));
	warn(error + '\n');
	exit(1);
}
function restoreFiles() {
	let restored = true;
	for (let file in pending.before) {
		let value = pending.before[file];
		if (value == null ? lstat(file) != null && !unlink(file) : !atomicPrivate(file, value)) restored = false;
	}
	return restored;
}
function waitEngines(wantsXray, wantsBridge, config, rollback) {
	let blocked = rollback ? pending.rollback_blocked : pending.blocked;
	let oldXray = rollback ? pending.old_owner : null, oldBridge = rollback ? pending.old_bridge : null;
	let until = +split(readfile('/proc/uptime'), ' ')[0] + 6;
	while (+split(readfile('/proc/uptime'), ' ')[0] < until) {
		let x = listenerOwner(group, 11800), h = listenerOwner(group, 10810);
		let xReady = wantsXray ? x != null && (!pending.changed_xray || acceptedOwner(x, blocked, oldXray)) : x == null;
		let hReady = wantsBridge ? h != null && (!pending.changed_bridge || acceptedOwner(h, blocked, oldBridge)) : h == null;
		if (xReady && hReady && (config == null || directDnsRelaysReady(x, config))) return true;
		socket.poll(20);
	}
	return false;
}
function firewall(g, dns, onlyDns, block) {
	return sh.runCapture('MB_LAN_IFACE=' + sh.shq(g.lan_iface || 'br-lan') + ' MB_TPROXY_PORT=' + int(g.tproxy_port || 12345) +
		' MB_KILL_SWITCH=' + (g.kill_switch == '0' ? '0' : '1') + ' MB_DIRECT_BYPASS=' + (directBypass(g) ? '1' : '0') +
		(dns ? ' MB_DNS_PORT=' + DIRECT_DNS_PORT : '') + (onlyDns ? ' MB_DNS_ONLY=1' : '') +
		(block ? ' MB_DNS_BLOCK=1' : '') + ' MB_FORCE_PROXY=' + sh.shq(g.custom_proxy || '') +
		' timeout 5 sh /usr/share/monkey-business/firewall/apply.sh >/dev/null 2>&1').ok;
}
function restoreKernel() {
	if (!pending.old_kernel) {
		if (pending.wants_dns) return firewall(pending.next_config.global, true, true, true);
		return sh.runCapture('timeout 5 sh /usr/share/monkey-business/firewall/flush.sh >/dev/null 2>&1').ok;
	}
	return firewall(pending.old_config.global, pending.old_dns != null || pending.old_dns_block,
		pending.old_dns_only || pending.old_dns_block, pending.old_dns_block);
}
function restoreDns() {
	if (pending.old_dns_live)
		return startDirectDns(sh, pending.old_dns, pending.old_config.global) == null;
	if (!pending.wants_dns && pending.old_dns == null) return true;
	// procd removal is asynchronous; retain relay ACL until the next Apply or Off.
	let stopped = stopDirectDns(sh, pending.wants_dns || (pending.old_kernel && pending.old_dns != null));
	return (pending.old_dns == null || atomicPrivate(DIRECT_DNS_CONF, pending.old_dns)) && stopped;
}
function dnsOnlyFallback(dnsRestored) {
	if (!pending.wants_dns && pending.old_dns == null)
		return sh.runCapture('timeout 5 sh /usr/share/monkey-business/firewall/flush.sh >/dev/null 2>&1').ok;
	let g = pending.old_kernel ? pending.old_config.global : pending.next_config.global;
	if (firewall(g, true, true, !pending.old_dns_live || !dnsRestored)) return true;
	return sh.runCapture('MB_KEEP_DNS=1 timeout 5 sh /usr/share/monkey-business/firewall/flush.sh >/dev/null 2>&1').ok;
}

if (mode == 'restore-files') {
	if (!restoreFiles()) exit(3);
	if (pending.old_owner != null) {
		pending.rollback_blocked = engineIdentities(group);
		if (!atomicPrivate(path, sprintf('%J', pending))) exit(3);
	}
	exit(pending.old_owner ? 0 : 2);
}
if (mode == 'restore-runtime' || mode == 'abort-before-submit') {
	let filesRestored = mode != 'abort-before-submit' || restoreFiles();
	if (mode == 'abort-before-submit') pending.rollback_blocked = pending.blocked;
	let oldRelay = pending.old_owner != null && pending.old_dns != null ? pending.old_config : null;
	let enginesRestored = waitEngines(pending.old_owner != null, pending.old_bridge != null, oldRelay, true);
	let dnsRestored = restoreDns();
	let kernelRestored = enginesRestored && dnsRestored ? restoreKernel() : dnsOnlyFallback(dnsRestored);
	if (!enginesRestored || !filesRestored || !dnsRestored || !kernelRestored || endTransition(sh) != null)
		fail('rollback_failed');
	unlink(path);
	if (mode == 'abort-before-submit') fail('runtime_firewall_failed');
	exit(0);
}
if (mode == 'rollback-without-engine') {
	dnsOnlyFallback(restoreDns());
	fail('rollback_failed');
}
if (!waitEngines(true, pending.wants_bridge, pending.wants_dns ? pending.next_config : null, false)) fail('startup_not_ready');
if (pending.wants_dns) {
	let error = startDirectDns(sh, renderDirectDns(pending.next_config), pending.next_config.global);
	if (error != null) fail(error);
	if (!firewall(pending.next_config.global, true, false, false)) fail('runtime_firewall_failed');
}
if (!pending.wants_dns && pending.old_dns != null && !stopDirectDns(sh)) fail('direct_dns_stop_failed');
if (!storeApplied(pending.next_config, pending.generation)) fail('reconcile_snapshot_failed');
let barrier = endTransition(sh);
if (barrier != null) fail(barrier);
unlink(path); unlink(errorPath);
