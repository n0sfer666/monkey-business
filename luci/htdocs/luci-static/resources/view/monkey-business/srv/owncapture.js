'use strict';
'require baseclass';
'require view.monkey-business.api as api';
'require view.monkey-business.kit.icons as icons';
'require view.monkey-business.model.ownermeta as meta';
'require view.monkey-business.model.suberror as suberror';
'require view.monkey-business.srv.ownviews as views';
'require view.monkey-business.srv.owncapview as cv';

return baseclass.extend({
  create: function (o) {
    var token = null;
    var url = '';
    var left = 0;
    var timer = null;
    var ticks = 0;
    var polling = false;
    var rejected = false;
    var clock = null;
    var gen = 0;

    function cancelBtn() {
      return cv.button(_('Cancel'), '', function () {
        stop();
        o.onCancel();
      });
    }

    function halt() {
      if (timer) window.clearInterval(timer);
      timer = null;
      document.removeEventListener('visibilitychange', onVisible);
    }

    function stop() {
      var t = token;

      gen++;
      halt();
      token = null;
      if (t) api.ownerCaptureCancel(t).catch(function () {});
    }

    function paintLeft() {
      clock.textContent = _('%s left').format(meta.left(left));
    }

    function live() {
      clock = E('span', { class: 'mb-own-left', role: 'timer' });
      paintLeft();
      o.show(cv.live(url, rejected, clock), [cancelBtn()]);
    }

    function gone(mark, text) {
      halt();
      token = null;
      o.show(cv.gone(url, mark, text), [cancelBtn(), cv.button(_('New link'), 'mb-btn-primary', start)]);
    }

    function expired() {
      gone(_('Link expired'), _('Time is up, the link no longer works'));
    }

    function fail(code, text) {
      halt();
      token = null;
      if (code === 'unknown subscription') return o.onGone();
      if (code === 'capture_unavailable')
        return o.show(cv.unavailable(cv.button(_('Enter manually'), '', o.onManual)), [cancelBtn()]);
      o.show(
        [views.note(text || suberror.text(code || 'rpc_failed'), 'mb-warn', icons.WARN, 'alert')],
        [cancelBtn(), cv.button(_('New link'), 'mb-btn-primary', start)],
      );
    }

    function handle(res) {
      var t = token;

      if (res.error && left <= 2) return expired();
      if (res.error) return gone(_('Link is stale'), _('Another capture replaced this link or the router restarted'));
      if (res.state === 'expired') return expired();
      left = res.expires_in;
      paintLeft();
      if (res.state === 'captured') {
        halt();
        token = null;

        return o.onCaptured(res.headers, res.dropped || [], t);
      }
      if (!!res.reject !== rejected) {
        rejected = !!res.reject;
        live();
      }
    }

    function poll() {
      var t = token;

      if (!t || polling || document.visibilityState !== 'visible') return;
      polling = true;
      api
        .ownerCapturePoll(t)
        .then(
          function (res) {
            if (t === token && res && typeof res === 'object') handle(res);
          },
          function () {},
        )
        .finally(function () {
          polling = false;
        });
    }

    function onVisible() {
      if (document.visibilityState === 'visible') poll();
    }

    function tick() {
      left = Math.max(0, left - 1);
      paintLeft();
      if (left === 0) return expired();
      if (++ticks % 2 === 0) poll();
    }

    function start() {
      var my;

      stop();
      my = gen;
      rejected = false;
      o.show(cv.creating(), [cancelBtn()]);
      if (!o.available) return fail('capture_unavailable');

      return api.ownerCaptureStart(o.sid).then(
        function (res) {
          if (my !== gen) {
            if (res && res.token) api.ownerCaptureCancel(res.token).catch(function () {});

            return;
          }
          if (!res || typeof res !== 'object' || res.error) return fail(res && res.error);
          halt();
          token = res.token;
          url = res.url;
          left = res.expires_in;
          live();
          timer = window.setInterval(tick, 1000);
          document.addEventListener('visibilitychange', onVisible);
        },
        function (e) {
          if (my === gen) fail(null, (e && e.message) || String(e));
        },
      );
    }

    return { start: start, stop: stop };
  },
});
