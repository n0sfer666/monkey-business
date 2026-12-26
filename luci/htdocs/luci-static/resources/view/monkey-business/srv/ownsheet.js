'use strict';
'require baseclass';
'require dom';
'require view.monkey-business.api as api';
'require view.monkey-business.kit.sheet as sheet';
'require view.monkey-business.kit.notify as notice';
'require view.monkey-business.model.suberror as suberror';
'require view.monkey-business.srv.owncss as owncss';
'require view.monkey-business.srv.ownmode as ownmode';
'require view.monkey-business.srv.ownviews as views';
'require view.monkey-business.srv.ownsetup as ownsetup';
'require view.monkey-business.srv.owncapture as owncapture';
'require view.monkey-business.srv.ownprofile as ownprofile';
'require view.monkey-business.srv.ownguard as ownguard';
'require view.monkey-business.srv.ownedit as ownedit';

var NOT_SAVED = _('Device ID setting not saved: ');

return baseclass.extend({
  open: function (o) {
    var info = o.info;
    var view = info.identity === 'owner' ? 'owner' : 'router';
    var changed = false;
    var slot = E('div', { class: 'mb-own-slot' });
    var mode = ownmode.render({ view: view, identity: info.identity, onChange: pick });
    var flow = ownedit.create({
      sid: o.sid,
      persist: o.persist,
      show: show,
      home: home,
      gone: gone,
      leave: function () {
        guard.leave().then(function (ok) {
          if (ok) home();
        });
      },
      saved: function (owner) {
        info.owner = owner;
        changed = true;
      },
      identity: function (id) {
        info.identity = id;
        mode.identity(id);
      },
      reloaded: function (ok) {
        changed = !ok;
      },
    });
    var guard = ownguard.create({ editor: flow.editor });
    var capture = owncapture.create({
      sid: o.sid,
      available: info.capture_available,
      show: show,
      onCancel: home,
      onGone: gone,
      onManual: manual,
      onCaptured: function (headers, dropped, token) {
        flow.open({ source: 'capture', headers: headers, dropped: dropped, token: token, captured: Date.now() / 1000 });
      },
    });
    var s = sheet.open({
      cls: 'mb-own',
      title: _('Device ID for the provider'),
      hint: _('%s · which headers the router sends when fetching the subscription').format(o.name),
      body: [mode.node, slot],
      back: o.back,
      locked: function () {
        return guard.hold(function () {
          flow.drop();
          s.close();
        });
      },
      onClose: function () {
        capture.stop();
        o.onClose(changed);
      },
    });
    var foot = s.node.querySelector('.mb-sheet-foot');

    function show(body, actions, res) {
      dom.content(slot, view === 'owner' ? [views.result(res), views.warn()].concat(body) : body);
      dom.content(foot, actions);
      if (o.readonly)
        s.node.querySelectorAll('.mb-sheet-body button, .mb-sheet-foot button, input, textarea').forEach(function (el) {
          if (!el.classList.contains('mb-own-eye')) el.disabled = true;
        });
      if (!s.node.contains(document.activeElement)) (slot.querySelector('[data-autofocus]') || s.node).focus();
    }

    function gone() {
      notice.show(_('The subscription was deleted.'), 'warning');
      flow.drop();
      s.close();
    }

    function problem(code) {
      if (code === 'unknown subscription') return gone();
      notice.show(NOT_SAVED + suberror.text(code), 'warning');
    }

    function manual() {
      flow.open({ source: 'manual' });
    }

    function setup() {
      show(
        ownsetup.render({
          ack: info.ack,
          broken: info.identity === 'owner' && !info.owner,
          onAck: ack,
          onCapture: capture.start,
          onManual: manual,
        }),
        [],
      );
    }

    function deleted(res) {
      if (res && res.error) return problem(res.error);
      info.owner = null;
      info.identity = 'router';
      changed = true;
      mode.identity('router');
      setup();
    }

    function home(res) {
      var p;

      flow.drop();
      if (view === 'router') return show(views.router(info), []);
      if (!info.owner || !info.ack) return setup();
      p = ownprofile.render(info.owner, {
        sid: o.sid,
        onRecapture: capture.start,
        onEdit: function () {
          flow.open({ source: 'manual', headers: info.owner.headers, saved: info.owner });
        },
        onDeleted: deleted,
        onFail: notice.fail(_('Profile not deleted: ')),
      });
      show(p.body, p.foot, res);
    }

    function ack(box) {
      return api.subscriptionOwnerAck(o.sid).then(
        function (res) {
          if (res && res.ack) {
            info.ack = true;

            return setup();
          }
          box.checked = false;
          problem(res && res.error);
        },
        function (e) {
          box.checked = false;
          notice.fail(NOT_SAVED)(e);
        },
      );
    }

    function identity(id) {
      return api.subscriptionIdentitySet(o.sid, id).then(function (res) {
        if (res && !res.error) {
          info.identity = res.identity;
          changed = true;

          return mode.identity(info.identity);
        }
        if (res && res.error === 'owner_profile_missing') info.owner = null;
        if (view === 'owner' && !info.owner) setup();
        problem(res && res.error);
      }, notice.fail(NOT_SAVED));
    }

    function pick(v) {
      if (v === view) return;
      guard.leave().then(function (ok) {
        if (!ok) return mode.view(view);
        capture.stop();
        view = v;
        home();
        if (v === 'router' && info.identity === 'owner') identity('router');
        if (v === 'owner' && info.owner && info.ack && info.identity !== 'owner') identity('owner');
      });
    }

    home();

    return s;
  },
});
