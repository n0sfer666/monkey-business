import { SWITCH_CODES } from '../runtime/incident-vocabulary.uc';

const LEGACY = {
	'unknown server': 'unknown_server',
	'unknown subscription': 'unknown_subscription',
	'server is off: turn it on first': 'server_disabled',
	'hysteria client is not installed: install it under Components first': 'hysteria_missing',
	'hysteria is not installed — install the client on the dashboard first': 'hysteria_missing',
	'hysteria is not supported by this runtime': 'hysteria_unsupported',
	'subscription is expired: update it or pick an alive one': 'subscription_expired',
	'subscription is exhausted: update it or pick an alive one': 'subscription_exhausted',
	'no servers — add a subscription or a manual server first': 'no_servers',
	'no usable servers — all are disabled or in expired subscriptions; enable a server or switch the subscription': 'no_usable_servers',
	'deadline passed before config_apply started': 'probe_deadline',
	'could not save the server order (read-only config?)': 'order_commit_failed',
	'could not save the subscription choice (read-only config?)': 'subscription_commit_failed',
	'failed to write config (disk full?)': 'config_write_failed',
	'geo databases missing — press "Update geo databases" on the Dashboard first': 'geo_missing',
	'xray config validation failed': 'xray_config_invalid',
};

function switchErrorCode(error) {
	if (type(error) != 'string') return 'internal_error';
	return LEGACY[error] || (index(SWITCH_CODES, error) >= 0 ? error : 'internal_error');
}

function switchResponse(result) {
	if (result != null && result.error != null)
		result.error_code = switchErrorCode(result.error_code ?? result.error);
	return result;
}

export { switchErrorCode, switchResponse };
