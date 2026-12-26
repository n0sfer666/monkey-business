'use strict';
'require baseclass';
'require view.monkey-business.api as api';

function bad(res) {
  return !res || typeof res !== 'object' || !!res.error;
}

function failed(res) {
  return res && typeof res === 'object' ? res : { error: 'rpc_failed' };
}

function fetch(o, out) {
  return o
    .persist(function () {
      return api.subscriptionUpdate(o.sid, '').then(function (res) {
        out.res = failed(res);
      });
    })
    .then(
      function () {
        return out;
      },
      function (e) {
        out.res = { error: (e && e.message) || String(e) };
        out.persisted = false;

        return out;
      },
    );
}

return baseclass.extend({
  run: function (o) {
    return api.subscriptionOwnerSave(o.sid, o.pairs, o.source, o.token || '').then(function (res) {
      if (bad(res)) return { stage: 'save', res: failed(res) };

      return api.subscriptionIdentitySet(o.sid, 'owner').then(function (set) {
        if (bad(set)) return { stage: 'identity', owner: res.owner, res: failed(set) };

        return fetch(o, { stage: 'fetch', owner: res.owner, identity: 'owner', res: {} });
      });
    });
  },
});
