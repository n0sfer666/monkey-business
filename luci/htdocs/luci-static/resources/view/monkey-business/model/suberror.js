'use strict';
'require baseclass';

var TEXT = {
  hwid_required: _('The provider requires the device ID (HWID). Turn on the “HWID” switch of this subscription.'),
  hwid_rejected: _('The provider rejected this device ID.'),
  hwid_device_limit: _('The provider’s device limit is reached. Remove an old device in your provider account.'),
  hwid_unavailable: _('The provider requires the device ID (HWID), but this router has no hardware ID to send.'),
  hwid_dev: _('The provider requires the device ID (HWID), and the test stand never sends it.'),
  placeholder_servers: _('The provider returned placeholder servers instead of real ones.'),
  subscription_commit_failed: _(
    "The router couldn't save the VPN settings. Check that storage has free space and is writable.",
  ),
};

function known(code) {
  return Object.prototype.hasOwnProperty.call(TEXT, code);
}

function text(code) {
  return known(code) ? TEXT[code] : String(code);
}

return baseclass.extend({
  known: known,
  text: text,
});
