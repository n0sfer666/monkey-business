// Snapshot publication follows the successful nft transaction, never the intention.
import { readfile, rename, unlink, lstat } from 'fs';
import { effective } from '../lib/health.uc';
import { domainName, projectRules } from '../lib/corporate.uc';
import { update } from '../generator/corporate-nft.uc';
import { privateDirectory, atomicPrivate, privateJson, nonce } from './private-store.uc';

const DIR = '/tmp/mb-runtime';
const POLICY = DIR + '/corporate.json';
const SETS = DIR + '/corporate-sets.json';
const LIMIT = 1048576;

function retainedDns(rules, dns) {
	let retained = {};
	for (let rule in rules)
		if (dns != null && dns[rule.address] != null) retained[rule.address] = dns[rule.address];
	return retained;
}

function policySnapshot(rules, policies, dns, revision, now) {
	let projected = projectRules(rules, policies, dns, now);
	return { revision: revision, policies: policies, rules: rules, dns: dns || {},
		direct_dns: projected.direct_dns, conflicts: projected.conflicts };
}

function setsSnapshot(rules, policies, dns) {
	return sprintf('%J', { rules: rules, policies: policies, dns: dns || {} });
}

function ruleStatuses(rules, policy, now) {
	let status = {};
	for (let rule in rules) {
		let answer = policy?.dns?.[rule.address], state = null;
		if (domainName(rule.address) != null) {
			state = 'pending';
			if (answer != null) {
				if (now >= answer.stale_until || !length(answer.addresses)) state = 'unresolved';
				else if (answer.error != null) state = 'stale';
				else state = 'ready';
			}
		}
		let conflict = policy?.conflicts?.[rule.id] == true;
		if (state != null || conflict) status[rule.id] = { state: state, conflict: conflict };
	}
	return status;
}
function proxyPolicies(rules) {
	let out = {};
	for (let rule in rules || []) out[rule.id] = { route: 'proxy' };
	return out;
}
function planPolicy(rules, old, health, enabled, now, manual) {
	let out = {};
	for (let rule in rules) {
		let previous = old != null ? old[rule.id] : null;
		let item = effective(rule, previous, health, enabled, now);
		if (item.error != null) return { error: item.error };
		if (manual) {
			item.reset = false;
			item.last_return = previous != null ? previous.last_return : null;
		}
		out[rule.id] = item;
	}
	return { policies: out };
}
function corporateRuntime(sh, io) {
	io = io || { write: atomicPrivate, rename: rename };
	function read() { return privateJson(POLICY, LIMIT); }
	function install(rules, policies, revision, dns) {
		if (!privateDirectory(DIR)) return 'unsafe_runtime_directory';
		let before = read(), oldSets = readfile(SETS), oldPolicy = readfile(POLICY);
		if (before == null && length(rules)) return 'policy_snapshot_missing';
		let prefix = DIR + '/policy-' + nonce(), error = null, attempted = false, published = false;
		let files = ['.apply', '.rollback', '.sets', '.policy', '.old-sets', '.old-policy'];
		try {
			let now = +split(readfile('/proc/uptime') || '0', ' ')[0];
			// Stage publication before touching the kernel. Firewall reloads regenerate
			// relative timeouts from absolute deadlines rather than reusing an nft batch.
			let staged = io.write(prefix + '.apply', update(rules, policies, dns, now)) &&
				io.write(prefix + '.rollback', update(before?.rules || [], before?.policies || {}, before?.dns, now)) &&
				io.write(prefix + '.sets', setsSnapshot(rules, policies, dns)) &&
				io.write(prefix + '.policy', sprintf('%J', policySnapshot(rules, policies, dns, revision, now))) &&
				(oldSets == null || io.write(prefix + '.old-sets', oldSets)) &&
				(oldPolicy == null || io.write(prefix + '.old-policy', oldPolicy));
			if (!staged) error = 'policy_preparation_failed';
			else {
				attempted = true;
				if (!sh.runCapture('timeout 1 nft -f ' + prefix + '.apply').ok) error = 'nft_update_failed';
				else if (!io.rename(prefix + '.sets', SETS) || !io.rename(prefix + '.policy', POLICY)) error = 'policy_snapshot_failed';
				else published = true;
			}
		} catch (e) { error = 'policy_internal_error'; }
		if (attempted && !published) {
			let restored = false;
			try {
				restored = sh.runCapture('timeout 1 nft -f ' + prefix + '.rollback').ok;
				if (oldSets != null ? !io.rename(prefix + '.old-sets', SETS) : (lstat(SETS) != null && !unlink(SETS))) restored = false;
				if (oldPolicy != null ? !io.rename(prefix + '.old-policy', POLICY) : (lstat(POLICY) != null && !unlink(POLICY))) restored = false;
			} catch (e) { restored = false; }
			if (!restored) { unlink(POLICY); error = 'rollback_failed'; }
		}

		for (let suffix in files) unlink(prefix + suffix);
		return error;
	}

	return { read: read, install: install };
}
export { planPolicy, proxyPolicies, corporateRuntime, policySnapshot, setsSnapshot, retainedDns, ruleStatuses, DIR, POLICY, SETS, LIMIT };
