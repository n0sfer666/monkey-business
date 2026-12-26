'use strict';
'require baseclass';
'require view.monkey-business.api as api';

function fetch(o, out) {
  return o
    .persist(function () {
      return api.subscriptionUpdate(o.sid, '').then(function (res) {
        out.res = res || {};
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
    return api.subscriptionOwnerSave(o.sid, o.pairs, o.source, o.token || null).then(function (res) {
      if (!res || res.error) return { stage: 'save', res: res || {} };

      return api.subscriptionIdentitySet(o.sid, 'owner').then(function (set) {
        if (!set || set.error) return { stage: 'identity', owner: res.owner, res: set || {} };

        return fetch(o, { stage: 'fetch', owner: res.owner, identity: 'owner', res: {} });
      });
    });
  },
});
