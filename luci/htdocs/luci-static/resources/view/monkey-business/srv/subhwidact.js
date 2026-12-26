'use strict';
'require baseclass';
'require view.monkey-business.api as api';
'require view.monkey-business.kit.gesture as gesture';
'require view.monkey-business.kit.notify as notice';
'require view.monkey-business.model.suberror as suberror';
'require view.monkey-business.srv.subhwidsave as subhwidsave';
'require view.monkey-business.srv.ownsheet as ownsheet';

var UNAVAILABLE = _('Device ID settings are unavailable:') + ' ';

return baseclass.extend({
  create: function (o) {
    var opening = false;
    var missing = [];
    var stale = false;

    function redraw() {
      stale = o.root.contains(document.activeElement);
      if (!stale) o.redraw();
    }

    function refresh() {
      return api.subscriptionOwnerMissing().then(
        function (res) {
          if (!res || typeof res !== 'object' || !Array.isArray(res.missing)) return;
          if (res.missing.join('\n') === missing.join('\n')) return;
          missing = res.missing;
          redraw();
        },
        function () {},
      );
    }

    function gear(sid) {
      return o.root.querySelector('[data-sub="' + CSS.escape(sid) + '"] .mb-sub-gear');
    }

    function persist(fn) {
      return o.hold(function () {
        return o.persist(fn);
      });
    }

    function closed(sid, changed) {
      if (!changed) return;
      o.hold(
        function () {
          return o
            .persist(function () {})
            .then(refresh)
            .catch(notice.fail(_('Reload failed:') + ' '));
        },
        function () {
          return gear(sid);
        },
      );
    }

    function open(sid, name, info) {
      if (!info || info.error) return notice.show(UNAVAILABLE + suberror.text(info && info.error), 'warning');
      ownsheet.open({
        sid: sid,
        name: name,
        info: info,
        persist: persist,
        back: function () {
          return gear(sid);
        },
        onClose: function (changed) {
          closed(sid, changed);
        },
      });
    }

    o.root.addEventListener('focusout', function (ev) {
      if (stale && !o.root.contains(ev.relatedTarget)) gesture.after(redraw);
    });
    refresh();

    return {
      missing: function (sid) {
        return missing.indexOf(sid) !== -1;
      },
      save: subhwidsave.create(o),
      owner: function (sid, name) {
        if (opening) return;
        opening = true;
        api
          .subscriptionIdentity(sid)
          .then(function (info) {
            open(sid, name, info);
          }, notice.fail(UNAVAILABLE))
          .finally(function () {
            opening = false;
          });
      },
    };
  },
});
