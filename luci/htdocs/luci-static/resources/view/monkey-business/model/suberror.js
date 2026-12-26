'use strict';
'require baseclass';

var TEXT = {
  hwid_required: _('The provider requires the device ID (HWID). Turn on the “HWID” switch of this subscription.'),
  hwid_rejected: _('The provider rejected this device ID.'),
  hwid_device_limit: _('The provider’s device limit is reached. Remove an old device in your provider account.'),
  hwid_unavailable: _('The provider requires the device ID (HWID), but this router has no hardware ID to send.'),
  hwid_dev: _('The provider requires the device ID (HWID), and the test stand never sends it.'),
  placeholder_servers: _('The provider returned placeholder servers instead of real ones.'),
  owner_rejected: _(
    'The provider rejected the owner device profile: placeholders came instead of servers. The server list is unchanged, the profile is saved.',
  ),
  owner_profile_missing: _('The owner device profile is missing or damaged. Capture or enter it again.'),
  owner_dev: _('The test stand sends the owner device profile only to a private address.'),
  owner_ack_required: _('Confirm that you understand the risk of the subscription being blocked.'),
  owner_invalid_header: _('The router rejected one of the headers.'),
  owner_store_failed: _("The router couldn't save the profile. Check that storage has free space and is writable."),
  capture_unavailable: _('Capture is unavailable on this router.'),
  capture_busy: _('Too many captures are running. Wait a few minutes and try again.'),
  owner_fetch_failed: _('The profile is saved, but the provider did not answer or returned an error. Try again later.'),
  rpc_failed: _('No reply from the router. Refresh its status and try again.'),
  subscription_commit_failed: _(
    "The router couldn't save the VPN settings. Check that storage has free space and is writable.",
  ),
};

var OWNER_FIXABLE = ['hwid_rejected', 'hwid_device_limit', 'hwid_unavailable'];

function ownerFixable(code) {
  return OWNER_FIXABLE.indexOf(code) !== -1;
}

function known(code) {
  return Object.prototype.hasOwnProperty.call(TEXT, code);
}

function text(code) {
  return known(code) ? TEXT[code] : String(code);
}

return baseclass.extend({
  known: known,
  ownerFixable: ownerFixable,
  text: text,
});
