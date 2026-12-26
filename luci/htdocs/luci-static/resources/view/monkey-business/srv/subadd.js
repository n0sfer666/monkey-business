'use strict';
'require baseclass';
'require view.monkey-business.api as api';
'require view.monkey-business.store as store';
'require view.monkey-business.model.subs as model';
'require view.monkey-business.srv.subsheet as subsheet';
'require view.monkey-business.srv.subreport as report';

return baseclass.extend({
  create: function (o) {
    function adding(owner) {
      return function (name, url) {
        return o.hold(function () {
          return o.persist(function () {
            return api.subscriptionAdd(name, url, owner).then(function (res) {
              if (res && res.owner_pending) o.onAdded();
              else if (!(res && res.error)) {
                o.onAdded();
                report.fetch(name, res);
              }

              return res;
            });
          });
        }, null);
      };
    }

    return {
      open: function () {
        var list = store.sections('subscription');
        var active = model.activeId(list, store.get('global', 'active_sub'));
        var first = model.vacant(active && store.get(active), store.sections('server'));

        subsheet.open({
          name: model.defaultName(list.length),
          hint: first ? _('Becomes the active subscription') : _('A reserve until you switch to it on the Dashboard'),
          back: o.back,
          onAdd: adding(false),
          onOwner: adding(true),
          owner: o.owner,
        });
      },
    };
  },
});
