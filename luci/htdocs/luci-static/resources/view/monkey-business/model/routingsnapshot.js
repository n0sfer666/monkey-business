'use strict';
'require baseclass';

function usable(snapshot) {
  return !!snapshot && !snapshot.error && !!snapshot.candidate;
}

function repairable(snapshot) {
  return !!snapshot && snapshot.error === 'policy_snapshot_missing';
}

function problem(snapshot) {
  var code = (snapshot && snapshot.error) || 'routing_unavailable';
  var text =
    code === 'policy_snapshot_missing'
      ? _(
          'The router lost its routing state and is restoring it automatically. Routing settings will return here once it is done. To restore now, press Repair now: the VPN reconnects for a few seconds.',
        )
      : _("Routing settings couldn't be loaded. Reload the page; if the error persists, report the diagnostic code.");

  return { text: text, detail: _('Code: %s').format(code) };
}

return baseclass.extend({ usable: usable, repairable: repairable, problem: problem });
