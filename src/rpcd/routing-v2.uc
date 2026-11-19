import { normalizeRouting, changedDomainRules, dnsErrors, domainName } from '../lib/corporate.uc';
import { applyRouting } from '../lib/routing-transaction.uc';

function routingGet(ctx) {
	let snapshot = ctx.routingSnapshot();
	if (snapshot.error != null) return { api_version: 2, error: snapshot.error };
	return { api_version: 2, candidate: snapshot.candidate, revision: snapshot.revision,
		generation: snapshot.generation, health: ctx.healthStatus ? ctx.healthStatus() : snapshot.health, effective_policy: snapshot.policies,
		enabled: snapshot.enabled, runtime_error: snapshot.runtime_error, corporate_status: snapshot.corporate_status };
}
function routingValidate(ctx, args) {
	let addresses;
	try { addresses = ctx.localAddresses(); } catch (e) { return { api_version: 2, valid: false, items: [{ field: 'corporate_rules', code: 'interface_query_failed' }] }; }
	let result = normalizeRouting(args != null ? args.candidate : null, addresses);
	let items = result.errors;
	if (!length(items) && length(filter(result.candidate.corporate_rules, function(rule) {
		return domainName(rule.address) != null && (!args.rule_id || args.rule_id == rule.id);
	}))) {
		let stored = ctx.routingStored();
		if (stored.error != null) items = [{ field: 'corporate_rules', code: stored.error }];
		else {
			let changed = changedDomainRules(result.candidate.corporate_rules, stored.candidate.corporate_rules, args.rule_id || null);
			if (length(changed)) items = dnsErrors(changed, ctx.lookupCorporate(changed, addresses));
		}
	}
	if (length(items)) return { api_version: 2, valid: false, items: items };
	return { api_version: 2, valid: true, items: [], candidate: result.candidate };
}
function routingApply(ctx, args) {
	let result = applyRouting(ctx, args);
	result.api_version = 2;
	return result;
}
export { routingGet, routingValidate, routingApply };
