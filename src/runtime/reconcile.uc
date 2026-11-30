// Boot uses committed routing plus the last applied outbound, never a new subscription.
import { engineIdentities, listenerOwner } from './engine-listener.uc';
import { beginTransition, endTransition, scope } from './corporate-transition.uc';
import { localAddresses } from '../lib/local-addresses.uc';
import { APPLIED } from './applied.uc';
import { readfile, unlink, lstat } from 'fs';
import { loadApplied } from './applied.uc';
import { readRouting, withRouting } from './routing-uci.uc';
import { atomicPrivate, privateDirectory, privateJson, nonce } from './private-store.uc';
import { acquireMutation } from './mutation.uc';
import { XRAY_CONF, DIRECT_DNS_CONF } from './paths.uc';
import { DIR, SETS, POLICY, LIMIT, planPolicy, policySnapshot, retainedDns, setsSnapshot } from './corporate.uc';
import { initial } from '../lib/health.uc';
import { fingerprint } from './fingerprint.uc';
import { generateJson } from '../generator/xray.uc';
import { hysteriaConfigJson, isHysteria } from '../generator/hysteria.uc';
import { DIRECT_DNS_PORT, directDnsEnabled, validateDnsProfile } from '../generator/direct-dns.uc';
import { renderDirectDns, validateDirectDns, directDnsOwner, guardDirectDns, clearDirectDnsGuard } from './direct-dns.uc';
import { xrayVersion } from './xray-version.uc';

function reconcile(sh, cursor, inherited) {
	let lock = inherited ? null : acquireMutation();
	if (!inherited && lock == null) return 'busy';
	let applied = loadApplied();
	// Unlike a new UCI draft, persisted opt-in remains in force before engine validation.
	if (directDnsEnabled(applied?.config.dns) &&
		!sh.runCapture('timeout 1 nft list chain inet monkey_business dns_dnat >/dev/null 2>&1').ok &&
		!sh.runCapture('MB_LAN_IFACE=' + sh.shq(applied.config.global.lan_iface || 'br-lan') +
			' MB_DNS_PORT=' + DIRECT_DNS_PORT + ' MB_DNS_ONLY=1 MB_DNS_BLOCK=1' +
			' timeout 5 sh /usr/share/monkey-business/firewall/apply.sh >/dev/null 2>&1').ok) {
		if (lock != null) lock.close();
		return 'runtime_firewall_failed';
	}
	let fib = readfile('/proc/net/fib_trie');
	let dnsError = validateDnsProfile(applied?.config.dns, () => xrayVersion(sh), localAddresses(fib, true), applied?.config.global);
	if (dnsError != null) { if (lock != null) lock.close(); return dnsError; }
	let error = null, guardInstalled = false, priorGuard = lstat(DIR + '/corporate-transition.json') != null;
	function guard(scopes) { let result = beginTransition(sh, scopes); guardInstalled = result == null; return result; }
	let files = [XRAY_CONF, '/etc/monkey-business/hysteria.json', APPLIED, SETS, POLICY], before = {};
	let oldDns = readfile(DIRECT_DNS_CONF), touchedDns = false;
	for (let path in files) before[path] = readfile(path);
	let tmp = DIR + '/reconcile-' + nonce() + '.json';
	try {
		let routing = readRouting(cursor);
		if (applied == null) error = 'applied_outbound_missing';
		else if (routing.error != null) error = routing.error;
		else {
			let config = withRouting(applied.config, routing.candidate);
			config.local_addresses = localAddresses(fib);
			let generated = generateJson(config), frontend = renderDirectDns(config);
			let boot = trim(readfile('/proc/sys/kernel/random/boot_id'));
			let policy = privateJson(POLICY, LIMIT);
			let oldPolicies = policy != null ? policy.policies : {}, prior = {};
			let rules = config.corporate_rules || [], dns = retainedDns(rules, policy?.dns);
			let now = +split(readfile('/proc/uptime'), ' ')[0];
			if (policy == null) for (let rule in applied.config.corporate_rules || []) oldPolicies[rule.id] = { route: 'proxy' };
			for (let rule in config.corporate_rules || [])
				for (let old in applied.config.corporate_rules || [])
					if (sprintf('%J', [old.id, old.address, old.port, old.enabled, old.requires_udp]) ==
						sprintf('%J', [rule.id, rule.address, rule.port, rule.enabled, rule.requires_udp])) prior[rule.id] = oldPolicies[rule.id];
			let health = initial({ boot: boot, outbound: applied.generation, runtime: applied.epoch || 'reconcile', method: 'reconcile', network: 'reconcile' });
			let planned = planPolicy(rules, prior, health, true, now, true);
			if (planned.error != null) die('reconcile_policy_failed');
			if (!privateDirectory(DIR) || !atomicPrivate(tmp, generated)) error = 'reconcile_write_failed';
			else if (!sh.runCapture('timeout 10 xray run -test -c ' + tmp + ' >/dev/null 2>&1').ok)
				error = 'reconcile_validation_failed';
			else if (!validateDirectDns(sh, frontend)) error = 'direct_dns_config_failed';
			else if (guard([scope(applied.config, oldPolicies, policy?.dns), scope(config, planned.policies, dns)]) != null) error = 'reconcile_guard_failed';
			else if (!atomicPrivate(DIR + '/startup.json', sprintf('%J', { before: before, old_config: applied.config,
				old_dns: oldDns, old_dns_live: oldDns != null && directDnsOwner(sh) != null, wants_dns: frontend != null,
				next_config: config, generation: applied.generation,
				old_dns_only: oldDns != null && sh.runCapture('timeout 1 nft list chain inet monkey_business dns_dnat >/dev/null 2>&1 && ! nft list chain inet monkey_business prerouting >/dev/null 2>&1').ok,
				old_dns_block: sh.runCapture('timeout 1 nft list chain inet monkey_business dns_startup >/dev/null 2>&1').ok,
				old_kernel: sh.runCapture('timeout 1 nft list table inet monkey_business >/dev/null 2>&1').ok,
				old_owner: listenerOwner('/sys/fs/cgroup/monkey-business-engines/live', 11800),
				old_bridge: listenerOwner('/sys/fs/cgroup/monkey-business-engines/live', 10810),
				blocked: engineIdentities('/sys/fs/cgroup/monkey-business-engines/live'), changed_xray: before[XRAY_CONF] != generated,
				changed_bridge: before['/etc/monkey-business/hysteria.json'] != (isHysteria(config.server) ? hysteriaConfigJson(config.server, { credentials: config.hysteria_credentials }) : null), wants_bridge: isHysteria(config.server) }))) error = 'reconcile_journal_failed';
			else if (!atomicPrivate(SETS, setsSnapshot(rules, planned.policies, dns)))
				error = 'reconcile_policy_failed';
			else if (readfile(XRAY_CONF) != generated && !atomicPrivate(XRAY_CONF, generated))
				error = 'reconcile_install_failed';
			else {
				let hy = '/etc/monkey-business/hysteria.json';
				if (isHysteria(config.server)) {
					if (!atomicPrivate(hy, hysteriaConfigJson(config.server, { credentials: config.hysteria_credentials }))) error = 'reconcile_hysteria_failed';
				} else unlink(hy);
				if (error == null && frontend != null) {
					touchedDns = !sh.runCapture('timeout 1 nft list table inet monkey_business_dns_guard >/dev/null 2>&1').ok;
					if (!guardDirectDns(sh, config.global)) error = 'direct_dns_guard_failed';
				}
				let snapshot = policySnapshot(rules, planned.policies, dns, fingerprint(routing.candidate), now);
				if (error == null && !atomicPrivate(POLICY, sprintf('%J', snapshot))) error = 'reconcile_policy_snapshot_failed';
			}
		}
		if (error == null) unlink(DIR + '/routing-journal.json');
	} catch (e) { error = 'reconcile_failed'; }
	if (error != null) {
		let restored = true;
		if (touchedDns) restored = clearDirectDnsGuard(sh);
		for (let path in files) {
			if (before[path] == null) { if (lstat(path) != null && !unlink(path)) restored = false; } else if (!atomicPrivate(path, before[path])) restored = false;
		}
		if (restored && (!guardInstalled || priorGuard || endTransition(sh) == null)) { if (!priorGuard) unlink(DIR + '/startup.json'); }
		else error = 'rollback_failed';
		atomicPrivate(DIR + '/routing-error.json', sprintf('%J', { error: error }));
	}
	unlink(tmp);
	if (lock != null) lock.close();
	return error;
}
export { reconcile };
