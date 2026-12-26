// Only validated IPv4/decimal ports reach nft syntax. No names or user IDs are emitted.
import { normalizeRules, projectRules } from '../lib/corporate.uc';

const SETS = ['corp_exact_direct', 'corp_exact_proxy', 'corp_wild_direct', 'corp_wild_proxy'];
function elements(rules, policies, dns, now) {
	let checked = normalizeRules(rules);
	if (length(checked.errors)) die('invalid_corporate_rules');
	let out = {};
	for (let name in SETS) out[name] = [];
	let projection = projectRules(checked.rules, policies, dns, now);
	function add(tuple) {
		let exact = tuple.port != '';
		let value = tuple.address + (exact ? ' . ' + tuple.port : '');
		if (tuple.until != null) {
			let milliseconds = int((tuple.until - now) * 1000);
			if (milliseconds <= 0) return;
			value += ' timeout ' + milliseconds + 'ms';
		}
		push(out['corp_' + (exact ? 'exact_' : 'wild_') + tuple.route], value);
	}
	for (let tuple in projection.tuples) {
		let fallback = projection.fallback[tuple.address + ':' + tuple.port];
		// Same-route fallback is permanent. Otherwise the direct chain
		// match wins until expiry and exposes the already installed proxy.
		if (fallback == null || fallback.route != tuple.route) add(tuple);
		if (fallback != null) add(fallback);
	}
	return out;
}
function declarations(rules, policies, dns, now) {
	let values = elements(rules, policies, dns, now), out = '';
	for (let name in SETS) {
		let exact = index(name, 'exact') >= 0;
		out += '\n set ' + name + ' { type ' + (exact ? 'ipv4_addr . inet_service' : 'ipv4_addr') + '; flags timeout;';
		if (length(values[name])) out += ' elements = { ' + join(', ', values[name]) + ' };';
		out += ' }';
	}
	return out;
}
function update(rules, policies, dns, now) {
	let values = elements(rules, policies, dns, now), out = '';
	for (let name in SETS) {
		out += 'flush set inet monkey_business ' + name + '\n';
		if (length(values[name])) out += 'add element inet monkey_business ' + name +
			' { ' + join(', ', values[name]) + ' }\n';
	}
	return out;
}
export { declarations, update, elements };
