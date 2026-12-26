'use strict';
'require baseclass';
'require view.monkey-business.api as api';
'require view.monkey-business.kit.notify as notice';
'require view.monkey-business.model.suberror as suberror';

return baseclass.extend({
  create: function (o) {
    return function (sid, on) {
      return o.hold(
        function () {
          return o
            .persist(function () {
              return api.subscriptionHwid(sid, on).then(function (res) {
                if (res && res.error)
                  notice.show(_('Device ID setting not saved:') + ' ' + suberror.text(res.error), 'warning');
              });
            })
            .catch(notice.fail(_('Device ID setting not saved:') + ' '));
        },
        function () {
          return o.root.querySelector('[data-sub="' + CSS.escape(sid) + '"] .mb-sub-hw .mb-switch');
        },
      );
    };
  },
});
