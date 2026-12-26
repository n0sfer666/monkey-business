import * as uci from 'uci';
import * as socket from 'socket';
import { lstat, readfile } from 'fs';
import * as sh from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/shell.uc';
import { loadApplied } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/applied.uc';
import { acquireMutation } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/mutation.uc';
import { DIR, corporateRuntime, retainedDns } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/corporate.uc';
import { lookupDomains } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/corporate-dns.uc';
import { monotonic } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/routing-v2.uc';
import { localAddresses } from '/usr/share/rpcd/ucode/lib/monkey-business/lib/local-addresses.uc';
import { domainName } from '/usr/share/rpcd/ucode/lib/monkey-business/lib/corporate.uc';
import { updateDns } from '/usr/share/rpcd/ucode/lib/monkey-business/lib/corporate-dns.uc';

const corporate = corporateRuntime(sh);
function snapshot() {
	if (lstat(DIR + '/corporate-transition.json') != null || lstat(DIR + '/startup.json') != null) return null;
	let cursor = uci.cursor('/etc/config', DIR + '/uci');
	if (cursor.get('monkey-business', 'global', 'enabled') != '1') return null;
	let applied = loadApplied(), policy = corporate.read();
	if (applied == null || policy == null) return null;
	let rules = applied.config.corporate_rules || [];
	if (!length(rules)) return null;
	return { epoch: applied.epoch, rules, policy };
}

function tick() {
	let before, lock = acquireMutation();
	if (lock == null) return;
	try { before = snapshot(); } catch (e) { before = null; }
	lock.close();
	if (before == null) return;

	let measured = monotonic(), due = {};
	for (let rule in before.rules) {
		let name = domainName(rule.address);
		if (name != null && (before.policy.dns?.[name]?.retry_at ?? 0) <= measured) due[name] = true;
	}
	let names = keys(due);
	if (!length(names)) return;
	let fib = readfile('/proc/net/fib_trie');
	if (fib == null) return;
	let answers = lookupDomains(sh, names, localAddresses(fib));

	lock = acquireMutation();
	if (lock == null) return;
	try {
		let current = snapshot();
		if (current != null && current.epoch == before.epoch) {
			// The health observer may have changed routes during the lookup.
			// Keep its policies and never publish an answer for a replaced config.
			let dns = retainedDns(current.rules, current.policy.dns);
			for (let name in names) dns[name] = updateDns(dns[name], answers[name], measured);
			let error = corporate.install(current.rules, current.policy.policies, current.policy.revision, dns);
			if (error != null) warn('corporate DNS refresh: ' + error + '\n');
		}
	} catch (e) { warn('corporate DNS publication failed\n'); }
	lock.close();
}

while (true) {
	try { tick(); } catch (e) { warn('corporate DNS refresh failed\n'); }
	socket.poll(1000);
}
