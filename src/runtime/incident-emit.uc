import { readfile } from 'fs';
import { IFACES, STATES, HEALTH_REASONS, RECOVERY_ACTIONS, RECOVERY_RESULTS, oneOf, rpcCode } from './incident-vocabulary.uc';

function uptime() {
	let value = match(readfile('/proc/uptime', 64) || '', /^([0-9]{1,10}\.[0-9]{1,3}) /);
	return value == null ? null : +value[1];
}

function emit(severity, fields) {
	try {
		let stamp = uptime();
		system('logger -p daemon.' + severity + ' -t mb-incident "v1 ' + (stamp ?? '-') + ' ' + join(' ', fields) + '" 2>/dev/null');
	} catch (_) {}
}

function incidentRpc(method, code) {
	let safe = rpcCode(method, code);
	if (safe != null) emit('err', ['rpc', method, safe]);
}

function incidentHealth(kind, before, after, reason) {
	if (!oneOf(['https', 'udp'], kind) || !oneOf(STATES, before) || !oneOf(STATES, after) || before == after) return;
	emit(after == 'down' ? 'warning' : 'info', ['health', kind, before, after, oneOf(HEALTH_REASONS, reason) ? reason : '-']);
}

function incidentHealthContext(measured) {
	emit('warning', ['health_context_changed', sprintf('%.2f', measured)]);
}

function incidentIface(iface, kind, before, after) {
	if (!oneOf(IFACES, iface) || !oneOf(['interface', 'route'], kind) || !oneOf(STATES, before) ||
		!oneOf(STATES, after) || before == after) return;
	emit(after == 'down' ? 'warning' : 'info', ['iface', iface, kind, before, after]);
}

function enginePid(value) {
	return type(value) == 'int' && value > 1 && value <= 4194304 ? value : null;
}

function incidentListener(previous, current, known) {
	let before = enginePid(previous?.pid), after = enginePid(current?.pid);
	if ((before == null && after == null) || (before == after && previous?.identity == current?.identity)) return;
	emit(after == null ? 'warning' : 'info', ['listener', before ?? (known ? 'down' : '-'), after ?? '-']);
}

function incidentRecovery(action, result, reason) {
	if (!oneOf(keys(RECOVERY_RESULTS), result) || !oneOf(RECOVERY_RESULTS[result], reason)) return;
	if (result == 'recovered') action = '-';
	else if (!oneOf(RECOVERY_ACTIONS, action)) return;
	emit(result == 'failed' ? 'err' : 'info', ['recovery', action, result, reason]);
}

export { uptime, enginePid, incidentRpc, incidentHealth, incidentHealthContext, incidentIface, incidentListener, incidentRecovery };
