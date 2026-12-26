import * as uci from 'uci';
import { readfile } from 'fs';
import * as socket from 'socket';
import { privateDirectory, privateJson, atomicPrivate } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/private-store.uc';
import { sameContext, fresh } from '/usr/share/rpcd/ucode/lib/monkey-business/lib/health.uc';
import { healthContext } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/health-context.uc';
import { recoveryStep, policyRepairDue } from '/usr/share/rpcd/ucode/lib/monkey-business/lib/recovery.uc';
import { readHealth } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/health-context.uc';
import { loadApplied } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/applied.uc';
import { monotonic } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/routing-v2.uc';
import { spawnOwned, finished, collect, stopOwned, cleanOwnedDirectory } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/owned-process.uc';
import { incidentRecovery } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/incident-emit.uc';
if (!privateDirectory('/tmp/mb-runtime') || !privateDirectory('/tmp/mb-runtime/recovery') || !privateDirectory('/tmp/mb-runtime/leak')) exit(1);
cleanOwnedDirectory('/tmp/mb-runtime/recovery');
cleanOwnedDirectory('/tmp/mb-runtime/leak');
let state = null, child = null, generation = null, kind = null, exitDue = 0, exitContext = null, recoveryAction = null, policyAt = null;
while (true) {
	let c = uci.cursor(), enabled = c.get('monkey-business', 'global', 'enabled') == '1';
	let applied = loadApplied(), health = readHealth(function() { return uci.cursor(); });
	if (applied == null || health == null || health.context.outbound != applied.generation || health.context.boot != trim(readfile('/proc/sys/kernel/random/boot_id')))
		health = null;
	let leak = privateJson('/tmp/mb-runtime/leak.json', 4096), current = healthContext(function() { return uci.cursor(); });
	let confirmedLeak = current != null && leak != null && sameContext(leak.context, current.context) &&
		monotonic() >= leak.measured && monotonic() - leak.measured <= 600 && leak.state == 'leak';
	if (child != null && kind == 'leak' && fresh(health, monotonic()) && health.https.state == 'down' && health.https.sample == 'failure') {
		stopOwned(child); child = null;
	}
	if (child != null && (!enabled || finished(child))) {
		if (!enabled) {
			stopOwned(child);
			if (kind == 'recovery') incidentRecovery(recoveryAction, 'skipped', 'vpn_disabled');
		} else {
			let outcome = collect(child);
			if (kind == 'recovery') {
				if (outcome.code == 124 || outcome.code == 137) incidentRecovery(recoveryAction, 'failed', 'helper_timeout');
				else if (outcome.error != null || (outcome.code != 0 && outcome.code != 1))
					incidentRecovery(recoveryAction, 'failed', 'helper_failed');
			}
		}
		child = null;
	}
	if (child == null) {
		let previousPhase = state?.phase, now = monotonic();
		if (applied != null && generation != applied.generation) { state = null; generation = applied.generation; }
		state = recoveryStep(state, health, enabled, now, confirmedLeak);
		if (state.action == 'policy' && !policyRepairDue(policyAt, now)) delete state.action;
		if (state.action == 'policy') policyAt = now;
		if ((previousPhase == 'reconnecting' || previousPhase == 'down') && state.phase == 'healthy' &&
			!confirmedLeak && fresh(health, now) && health.https.state == 'up' && health.https.sample == 'success')
			incidentRecovery(null, 'recovered', 'fresh_https_success');
		if (state.action != null) {
			kind = 'recovery';
			recoveryAction = state.action;
			let cause = confirmedLeak ? 'confirmed_leak' : 'https_down';
			if (recoveryAction == 'policy') cause = 'policy_snapshot_missing';
			incidentRecovery(recoveryAction, 'attempt', cause);
			let expected = applied != null ? sprintf('%J', [applied.generation, applied.epoch, privateJson('/tmp/mb-runtime/intent.json', 4096)]) : '';
			child = spawnOwned(['ucode', '/usr/share/monkey-business/recovery-action.uc', state.action, expected], '/tmp/mb-runtime/recovery', 100);
			delete state.action;
			if (child.error != null) {
				incidentRecovery(recoveryAction, 'failed', 'spawn_failed');
				child = null;
			}
		}
		if (child == null && enabled && current != null && !current.missing && (monotonic() >= exitDue || exitContext != sprintf('%J', current.context))) {
			kind = 'leak'; exitDue = monotonic() + 300; exitContext = sprintf('%J', current.context);
			child = spawnOwned(['ucode', '/usr/share/monkey-business/leak-round.uc'], '/tmp/mb-runtime/leak', 10);
			if (child.error != null) child = null;
		}
		let published = sprintf('%J', { ...state, active: (child != null && kind == 'recovery') || state.phase == 'reconnecting', leak: confirmedLeak });
		if (readfile('/tmp/mb-runtime/recovery.json') != published) atomicPrivate('/tmp/mb-runtime/recovery.json', published);
	}
	socket.poll(1000);
}
