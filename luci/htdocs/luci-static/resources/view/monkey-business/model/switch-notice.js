'use strict';
'require baseclass';

function warning(code) {
  switch (code) {
    case 'unsaved':
      return _('Save or discard your changes on the Servers tab.');
    case 'unknown_server':
    case 'unknown_subscription':
    case 'invalid_ref':
      return _('The selected item is no longer available. Reload the page and select it again.');
    case 'server_disabled':
      return _('This server is disabled. Enable it on the Servers tab and try again.');
    case 'hysteria_missing':
      return _('This server needs the Hysteria client. Install it under Components or choose another server.');
    case 'subscription_expired':
      return _('The subscription has expired. Update it or choose another one.');
    case 'subscription_exhausted':
      return _('The subscription has run out of data. Update it or choose another one.');
    case 'no_servers':
      return _('There are no servers to connect to. Add a server or a subscription.');
    case 'no_usable_servers':
      return _('No servers are eligible. Enable a server or choose an active subscription.');
    case 'no_working_server':
      return _('No working server could be confirmed. Try another server or subscription.');
    case 'probe_deadline':
      return _('The server checks ran out of time. Try again or choose another server.');
    case 'busy':
    case 'runtime_conflict':
    case 'candidate_conflict':
    case 'intent_conflict':
      return _('The VPN settings are changing or have changed. Wait for the status to refresh, then try again.');
    case 'access_denied':
      return _("You don't have access to this action. Sign in to LuCI again or check your permissions.");
    case 'invalid_doh_backup_url':
      return _('Backup DoH requires a regular HTTPS DoH URL other than Google Public DNS.');
    case 'doh_backup_xray_unsupported':
      return _('Backup DoH requires Xray 26.10.31 or newer.');
    default:
      return null;
  }
}

function failure(code) {
  switch (code) {
    case 'identity_conflict':
      return _(
        'Two server entries have the same identity. Refresh the list. If the error persists, report the diagnostic code.',
      );
    case 'order_commit_failed':
    case 'subscription_commit_failed':
    case 'config_write_failed':
    case 'config_install_failed':
    case 'applied_snapshot_write_failed':
      return _("The router couldn't save the VPN settings. Check that storage has free space and is writable.");
    case 'geo_missing':
      return _('The GeoIP/GeoSite databases are missing. Choose “Update geo databases” on the Dashboard.');
    case 'xray_config_invalid':
      return _(
        'Xray rejected the VPN settings. Try another server; if the error persists, report the diagnostic code.',
      );
    case 'hysteria_unsupported':
      return _('This installation does not support Hysteria. Choose a different server type.');
    case 'bridge_write_failed':
    case 'bridge_remove_failed':
    case 'runtime_reload_failed':
    case 'runtime_not_ready':
      return _("The VPN couldn't start with the new settings. Check the VPN status and report the diagnostic code.");
    case 'policy_snapshot_missing':
    case 'policy_snapshot_failed':
    case 'corporate_boot_policy_failed':
    case 'runtime_firewall_failed':
    case 'transition_recovery_required':
    case 'transition_preparation_failed':
    case 'transition_install_failed':
    case 'transition_snapshot_failed':
    case 'transition_release_failed':
      return _("The router couldn't apply the VPN routes. Check the VPN status and report the diagnostic code.");
    case 'rollback_failed':
      return _(
        "The switch failed, and the router couldn't confirm that the previous settings were restored. Check the VPN status before retrying.",
      );
    case 'unsafe_runtime_directory':
    case 'mutation_failed':
    case 'internal_error':
      return _('The router reported an internal error. Check the VPN status and report the diagnostic code.');
    default:
      return null;
  }
}

function rejected(kind, code) {
  var prefix = kind === 'subscription' ? _('Subscription not switched:') : _('Server not switched:');
  var text = warning(code);

  if (text) return { text: prefix + ' ' + text, level: 'warning' };

  text = failure(code);
  if (!text) {
    code = 'internal_error';
    text = failure(code);
  }
  if (code !== 'rollback_failed') text = prefix + ' ' + text;

  return { text: text, level: 'error', detail: _('Code: %s').format(code) };
}

function unknown() {
  return {
    text: _(
      'The router did not confirm the result. The switch may have completed. Check the current server or subscription on the Dashboard before retrying.',
    ),
    level: 'warning',
  };
}

function requestError(kind, error) {
  var method = kind === 'subscription' ? 'subscription_select' : 'server_connect';
  var prefix = 'RPC call to monkey-business/' + method + ' failed with ';

  if (error && error.name === 'RPCError' && typeof error.message === 'string' && error.message.startsWith(prefix)) {
    var status = error.message.slice(prefix.length);

    if (/^(ubus code 6|HTTP error 40[13]|error -32002):/.test(status)) return rejected(kind, 'access_denied');
  }

  return unknown();
}

function unsent() {
  return { text: _('The server switch was not sent. Reload the page and try again.'), level: 'warning' };
}

function serverFallback(wanted, effective) {
  return {
    text: _('The selected server “%s” is not in use. The VPN is connected to “%s”.').format(wanted, effective),
    level: 'warning',
  };
}

function subscriptionFallback(response, wanted, subscriptions) {
  if (
    response.skipped ||
    response.unchanged ||
    !response.server ||
    !response.server_sub ||
    response.server_sub === wanted
  )
    return null;

  var selected = subscriptions.find(function (sub) {
    return sub.id === wanted;
  });
  var effective = subscriptions.find(function (sub) {
    return sub.id === response.server_sub;
  });

  if (!selected || !effective) return null;

  return {
    text: _('“%s” is now the active subscription. The VPN is using server “%s” from subscription “%s”.').format(
      selected.name,
      response.server,
      effective.name,
    ),
    level: 'warning',
  };
}

return baseclass.extend({
  rejected: rejected,
  requestError: requestError,
  unknown: unknown,
  unsent: unsent,
  serverFallback: serverFallback,
  subscriptionFallback: subscriptionFallback,
});
