'use strict';
'require baseclass';
'require view.monkey-business.api as api';
'require view.monkey-business.availability as availability';
'require view.monkey-business.kit.notify as notice';
'require view.monkey-business.model.servers as model';
'require view.monkey-business.dash.sortping as sortping';
'require view.monkey-business.dash.unsaved as unsaved';
'require view.monkey-business.model.switch-notice as messages';

function pinged(apply) {
  return function (res) {
    if (res && res.error) return notice.show(_('Latency test failed: ') + res.error, 'warning');
    apply(res);
  };
}

function connected(s, res) {
  if (res && res.error) return notice.report(messages.rejected('server', res.error_code));
  if (!res || res.ok !== true) return notice.report(messages.unknown());
  if (res.unchanged) return notice.show(_('Already on %s.').format(s.tag), 'info');
  if (res.skipped === 'disabled')
    return notice.show(
      _('%s is now first. The VPN is off — it connects there when you turn it on.').format(s.tag),
      'info',
    );
  if (typeof res.server !== 'string' || !res.server || typeof res.server_id !== 'string' || !res.server_id)
    return notice.report(messages.unknown());
  var different = res.server_ref
    ? availability.key(res.server_ref) !== availability.key(availability.ref(s))
    : res.server_id !== s.id;

  if (different) return notice.report(messages.serverFallback(s.tag, res.server));
  notice.show(_('Connected to %s.').format(s.tag), 'info');
}

function sorted(res) {
  if (res.error) return notice.show(_('Not sorted: ') + res.error, 'warning');
  if (res.unchanged) return notice.show(_('Already sorted by ping.'), 'info');
  if (res.apply_error) return notice.show(_('Sorted by ping, but apply failed: ') + res.apply_error, 'warning');
  if (res.skipped === 'disabled')
    return notice.show(_('Sorted by ping. The VPN is off — the order applies when you turn it on.'), 'info');
  notice.show(_('Sorted by ping.'), 'info');
}

return baseclass.extend({
  pingAll: function (apply) {
    return availability
      .run('all')
      .then(pinged(apply))
      .catch(notice.fail(_('Latency test failed: ')));
  },

  ping: function (id, apply) {
    return availability
      .one(id)
      .then(pinged(apply))
      .catch(notice.fail(_('Latency test failed: ')));
  },

  connect: function (s) {
    return unsaved.check(false).then(
      function (err) {
        if (err) return notice.report(messages.rejected('server', 'unsaved'));

        return api.serverConnect(s.id, availability.ref(s)).then(
          function (res) {
            connected(s, res);
          },
          function (error) {
            notice.report(messages.requestError('server', error));
          },
        );
      },
      function () {
        notice.report(messages.unsent());
      },
    );
  },

  sort: function (items, byId, enabled) {
    var ids = items.map(function (s) {
      return s.id;
    });
    var rankOf = function (id) {
      return model.rank(model.pingOf(byId(id) || {}));
    };

    return sortping
      .sort(ids, rankOf, enabled)
      .then(function (res) {
        sorted(res || {});
      })
      .catch(notice.fail(_('Not sorted: ')));
  },
});
