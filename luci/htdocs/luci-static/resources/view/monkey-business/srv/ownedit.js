'use strict';
'require baseclass';
'require view.monkey-business.api as api';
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
    var saving = null;

    function release(d) {
      var t = d && d.token;

      if (!t) return;
      d.token = null;
      api.ownerCaptureCancel(t).catch(function () {});
    }

    function paint(res) {
      c.show(
        [views.meta(meta.draft({ saved: draft.saved, captured: draft.captured }))].concat(editor.nodes),
        [cv.button(_('Cancel'), '', c.leave), btn],
        res,
      );
    }

    function verified(d, r) {
      var res = r.res || {};

      if (r.owner) d.token = null;
      if (d !== draft || !editor) {
        if (r.owner) c.saved(r.owner);
        if (r.identity) c.identity(r.identity);
        if (r.stage === 'fetch') c.reloaded(r.persisted !== false);

        return;
      }
      if (res.error === 'unknown subscription') return c.gone();
      if (r.owner) {
        draft.saved = r.owner;
        editor.saved();
        c.saved(r.owner);
      }
      if (r.identity) c.identity(r.identity);
      if (r.stage === 'fetch') c.reloaded(r.persisted !== false);
      if (r.stage === 'fetch' && !res.error) {
        editor = null;

        return c.home({ ok: true, text: _('Profile saved and verified: %d servers received.').format(res.added || 0) });
      }
      paint({ ok: false, text: suberror.text(res.error === 'fetch failed' ? 'owner_fetch_failed' : res.error) });
      if (res.error === 'owner_invalid_header') editor.reject(res);
    }

    function run() {
      var d = draft;

      if (!editor.check()) return;

      saving = ownsave
        .run({ sid: c.sid, pairs: editor.pairs(), source: d.source, token: d.token, persist: c.persist })
        .then(
          function (r) {
            verified(d, r);
          },
          function (e) {
            if (d === draft && editor) paint({ ok: false, text: (e && e.message) || String(e) });
          },
        )
        .finally(function () {
          saving = null;
        });

      return saving;
    }

    return {
      editor: function () {
        return editor;
      },
      saving: function () {
        return !!saving;
      },
      drop: function () {
        var d = draft;

        function rel() {
          release(d);
        }

        editor = null;
        draft = null;
        if (saving) saving.then(rel, rel);
        else rel();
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
