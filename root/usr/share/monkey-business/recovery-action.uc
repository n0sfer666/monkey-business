import * as uci from 'uci';
import { readfile } from 'fs';
import * as socket from 'socket';
import { acquireMutation } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/mutation.uc';
import { processIdentity } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/listener.uc';
import { loadApplied } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/applied.uc';
import { privateJson } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/private-store.uc';
import { monotonic } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/routing-v2.uc';
import * as sh from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/shell.uc';
import { incidentRecovery } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/incident-emit.uc';
import { directDnsEnabled } from '/usr/share/rpcd/ucode/lib/monkey-business/generator/direct-dns.uc';
import { directDnsOwner, guardDirectDns } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/direct-dns.uc';
let action = ARGV[0];
if (index(['0', '1', '2', '3', 'retry', 'stop', 'policy'], action) < 0) exit(1);
function finish(code, outcome, reason) {
	incidentRecovery(action, outcome, reason);
	exit(code);
}
function fence() {
	let c = uci.cursor(), applied = loadApplied();
	if (c.get('monkey-business', 'global', 'enabled') != '1' || applied == null) return null;
	return sprintf('%J', [applied.generation, applied.epoch, privateJson('/tmp/mb-runtime/intent.json', 4096)]);
}
let lock = acquireMutation();
if (lock == null) finish(1, 'failed', 'lock_unavailable');
let expected = ARGV[1];
if (type(expected) != 'string' || fence() != expected) { lock.close(); finish(0, 'skipped', 'context_changed'); }
let processes = [], signaled = true;
if (action == '0' || action == '1') {
	for (let raw in split(trim(readfile('/sys/fs/cgroup/monkey-business-engines/live/cgroup.procs') || ''), '\n')) {
		let pid = int(raw), identity = processIdentity(pid), cmd = readfile('/proc/' + pid + '/cmdline') || '';
		if (identity != null && (index(cmd, '/etc/monkey-business/xray.json') >= 0 || index(cmd, '/etc/monkey-business/hysteria.json') >= 0)) {
			push(processes, { pid: pid, identity: identity });
			if (system('kill -TERM ' + pid + ' 2>/dev/null') != 0) signaled = false;
		}
	}
}
lock.close();
if (action == '1') {
	let end = monotonic() + 8;
	while (monotonic() < end) {
		let alive = filter(processes, function(p) { return processIdentity(p.pid) == p.identity; });
		if (!length(alive)) break;
		socket.poll(50);
	}
}
if (action == '2' || action == '3' || action == 'retry' || action == 'policy') {
	// Candidate probes and all long network waits are outside the mutation lock.
	let request = sprintf('%J', { deadline: time() + 70, keep: action == 'policy' });
	let result = sh.runCapture('timeout 90 ubus -t 88 call monkey-business config_apply \'' + request + '\' 2>/dev/null');
	let application = null;
	try { application = result.ok ? json(result.out) : null; } catch (e) {}
	let accepted = application != null && application.ok === true && application.error == null && application.skipped == null;
	if (!accepted) finish(1, application?.skipped != null ? 'skipped' : 'failed',
		application?.skipped != null ? 'request_skipped' : 'apply_failed');
	if (action == '2' || action == 'retry' || action == 'policy') finish(0, 'applied', 'step_completed');
	// A successful candidate installation changes the fence deliberately.
	if (type(application.runtime_fence) != 'string' || fence() != application.runtime_fence)
		finish(0, 'skipped', 'context_changed');
	expected = application.runtime_fence;
}
lock = acquireMutation();
if (lock == null) finish(1, 'failed', 'lock_unavailable');
if (fence() != expected || expected == null) { lock.close(); finish(0, 'skipped', 'context_changed'); }
if (action == '1')
	for (let p in processes) if (processIdentity(p.pid) == p.identity) system('kill -KILL ' + p.pid + ' 2>/dev/null');
let result = true;
if (action == 'stop' || action == '3') {
	let keep = directDnsEnabled(loadApplied()?.config.dns) ? 'MB_KEEP_DNS=1 ' : '';
	result = sh.runCapture(keep + 'MB_APPLYING=1 timeout 20 /etc/init.d/monkey-business stop >/dev/null 2>&1').ok;
}
if (action == '1' || action == '3') {
	let config = loadApplied()?.config;
	let dnsReady = !directDnsEnabled(config?.dns) || (directDnsOwner(sh) != null && guardDirectDns(sh, config.global));
	result = dnsReady && sh.runCapture('MB_APPLYING=1 /etc/init.d/monkey-business start >/dev/null 2>&1').ok && result;
}
lock.close();
if (!result) finish(1, 'failed', 'service_failed');
if (action == '0' && length(processes) == 0) finish(0, 'skipped', 'no_live_engine');
if (action == '0' && !signaled) finish(0, 'failed', 'signal_failed');
finish(0, 'applied', 'step_completed');
