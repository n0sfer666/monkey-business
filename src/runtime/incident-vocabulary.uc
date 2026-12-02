const RPC_METHODS = ['status', 'routing_get', 'servers_list', 'server_connect', 'subscription_select'];
const INTERNAL_CODES = ['internal_error', 'runtime_error'];
const SWITCH_CODES = [
	'unknown_server', 'unknown_subscription', 'invalid_ref', 'server_disabled', 'hysteria_missing',
	'subscription_expired', 'subscription_exhausted', 'no_servers', 'no_usable_servers',
	'no_working_server', 'probe_deadline', 'busy', 'runtime_conflict', 'candidate_conflict', 'intent_conflict',
	'identity_conflict', 'order_commit_failed', 'subscription_commit_failed', 'config_write_failed',
	'config_install_failed', 'applied_snapshot_write_failed', 'geo_missing', 'xray_config_invalid',
	'hysteria_unsupported', 'bridge_write_failed', 'bridge_remove_failed', 'runtime_reload_failed',
	'runtime_not_ready', 'policy_snapshot_missing', 'policy_snapshot_failed', 'corporate_boot_policy_failed',
	'runtime_firewall_failed', 'transition_recovery_required', 'transition_preparation_failed',
	'transition_install_failed', 'transition_snapshot_failed', 'transition_release_failed',
	'unsafe_runtime_directory', 'mutation_failed', 'invalid_doh_backup_url', 'doh_backup_xray_unsupported',
	'invalid_direct_dns_backup', 'direct_dns_backup_xray_unsupported', 'invalid_direct_dns_backup_doh_url',
	'direct_dns_port_conflict', 'direct_dns_guard_failed', 'direct_dns_config_failed', 'direct_dns_not_ready', 'direct_dns_stop_failed',
	'startup_journal_cleanup_failed', 'rollback_failed', 'internal_error'
];
const IFACES = ['wan', 'wan6', 'lan'];
const STATES = ['unknown', 'up', 'down'];
const HEALTH_REASONS = ['live_engine_missing', 'observer_method_error', 'round_deadline', 'https_probe_failed', 'udp_probe_failed'];
const RECOVERY_ACTIONS = ['0', '1', '2', '3', 'retry', 'stop', 'policy'];
const RECOVERY_RESULTS = {
	attempt: ['https_down', 'confirmed_leak', 'policy_snapshot_missing'],
	skipped: ['context_changed', 'vpn_disabled', 'no_live_engine', 'request_skipped'],
	failed: ['spawn_failed', 'lock_unavailable', 'apply_failed', 'service_failed', 'signal_failed', 'helper_failed', 'helper_timeout'],
	applied: ['step_completed'],
	recovered: ['fresh_https_success']
};

function oneOf(values, value) { return index(values, value) >= 0; }

function rpcCode(method, code) {
	if (!oneOf(RPC_METHODS, method)) return null;
	let codes = method == 'server_connect' || method == 'subscription_select' ? SWITCH_CODES : INTERNAL_CODES;
	return oneOf(codes, code) ? code : 'internal_error';
}

function routineRpcResult(method, result) {
	return method == 'routing_get' &&
		(result?.error == 'policy_snapshot_missing' ||
		(result?.error == null && result?.runtime_error?.error == 'transition_pending'));
}

export { SWITCH_CODES, IFACES, STATES, HEALTH_REASONS, RECOVERY_ACTIONS, RECOVERY_RESULTS, oneOf, rpcCode, routineRpcResult };
