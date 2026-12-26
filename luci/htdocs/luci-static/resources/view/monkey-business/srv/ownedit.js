'use strict';
'require baseclass';
'require view.monkey-business.kit.busybtn as busybtn';
'require view.monkey-business.model.ownermeta as meta';
'require view.monkey-business.model.suberror as suberror';
'require view.monkey-business.srv.owneditor as owneditor';
'require view.monkey-business.srv.ownsave as ownsave';
'require view.monkey-business.srv.ownviews as views';
'require view.monkey-business.srv.owncapview as cv';

return baseclass.extend({
  create: function (c) {
    var draft = null;
    var editor = null;
    var btn = null;

    function paint(res) {
      c.show(
        [views.meta(meta.draft({ saved: draft.saved, captured: draft.captured }))].concat(editor.nodes),
        [cv.button(_('Cancel'), '', c.leave), btn],
        res,
      );
    }

    function verified(r) {
      var res = r.res || {};

      if (res.error === 'unknown subscription') return c.gone();
      if (r.owner) {
        draft.saved = r.owner;
        draft.token = null;
        editor.saved();
        c.saved(r.owner);
      }
      if (r.identity) c.identity(r.identity);
      if (r.stage === 'fetch') c.reloaded(r.persisted !== false);
      if (r.stage === 'fetch' && !res.error) {
        editor = null;

        return c.home({ ok: true, text: _('Profile saved and verified: %d servers received.').format(res.added || 0) });
      }
      paint({ ok: false, text: suberror.text(res.error) });
      if (res.error === 'owner_invalid_header') editor.reject(res);
    }

    function run() {
      if (!editor.check()) return;

      return ownsave
        .run({ sid: c.sid, pairs: editor.pairs(), source: draft.source, token: draft.token, persist: c.persist })
        .then(verified, function (e) {
          paint({ ok: false, text: (e && e.message) || String(e) });
        });
    }

    return {
      editor: function () {
        return editor;
      },
      drop: function () {
        editor = null;
      },
      open: function (d) {
        draft = d;
        btn = busybtn.render({ cls: 'mb-btn-primary', label: _('Save and verify'), busy: _('Verifying…'), run: run });
        editor = owneditor.create({
          headers: d.headers,
          dropped: d.dropped,
          fresh: !!d.captured,
          onState: function (bad) {
            btn.disabled = bad;
          },
        });
        paint(null);
      },
    };
  },
});
