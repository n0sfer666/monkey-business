import { test, assertEq, run } from '../harness.uc';
import { recoveryStep, policyRepairDue } from '../../src/lib/recovery.uc';
import { initial, round } from '../../src/lib/health.uc';
let context = { boot: 'b', outbound: 'o', runtime: 'r', method: 'm', network: 'n' };
function down(now) {
	let h = round(initial(context), context, 'failure', 'success', now - 15);
	return round(h, context, 'failure', 'success', now);
}
test('two confirmed HTTPS failures invoke existing four-step ladder then bounded backoff', function() {
	let state = null;
	for (let i = 0; i < 4; i++) {
		state = recoveryStep(state, down(1 + i * 45), true, 1 + i * 45);
		assertEq(state.action, '' + i); delete state.action;
	}
	state = recoveryStep(state, down(181), true, 181);
	assertEq([state.phase, state.action, state.next], ['down', 'stop', 241]); delete state.action;
	assertEq(recoveryStep(state, down(200), true, 200).action, null);
	assertEq(recoveryStep(state, down(241), true, 241).action, 'retry');
});
test('UDP down, partial HTTPS, unknown or stale do not initiate general recovery', function() {
	let h = round(initial(context), context, 'success', 'failure', 1);
	h = round(h, context, 'success', 'failure', 16);
	assertEq(recoveryStep(null, h, true, 16).phase, 'healthy');
	assertEq(recoveryStep(null, down(16), true, 62).phase, 'healthy');
	h = round(down(16), context, 'unknown', 'failure', 31);
	assertEq(recoveryStep(null, h, true, 31).phase, 'healthy');
	assertEq(recoveryStep(null, down(16), false, 16).phase, 'off');
});
test('missing corporate policy snapshot on healthy VPN requests re-apply without blocking the ladder', function() {
	function missing(now) {
		let h = round(initial(context), context, 'success', 'success', now - 15);
		return { ...round(h, context, 'success', 'success', now), policy_error: 'policy_snapshot_missing' };
	}
	let state = recoveryStep(null, missing(16), true, 16);
	assertEq([state.phase, state.action, state.next], ['healthy', 'policy', 0]); delete state.action;
	assertEq(recoveryStep(state, down(31), true, 31).action, '0');
	assertEq(recoveryStep(state, missing(31), true, 31, true).action, '0');
	let ok = round(initial(context), context, 'success', 'success', 285);
	ok = round(ok, context, 'success', 'success', 300);
	assertEq(recoveryStep(state, ok, true, 300), { phase: 'healthy', step: 0, next: 0, downtries: 0 });
	assertEq(recoveryStep(null, { ...down(16), policy_error: 'policy_snapshot_missing' }, true, 16).action, '0');
	assertEq(recoveryStep(null, missing(16), false, 16).action, null);
});
test('policy repair is rate limited independently of ladder state', function() {
	assertEq(policyRepairDue(null, 16), true);
	assertEq(policyRepairDue(16, 615), false);
	assertEq(policyRepairDue(16, 616), true);
});
exit(run());
