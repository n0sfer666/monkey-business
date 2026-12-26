'use strict';
'require baseclass';
'require view.monkey-business.kit.qr as qr';
'require view.monkey-business.kit.clip as clip';
'require view.monkey-business.kit.icons as icons';
'require view.monkey-business.model.ownermeta as meta';
'require view.monkey-business.srv.ownviews as views';

function once(click) {
  return function (ev) {
    if (ev.detail < 2) click(ev);
  };
}

function steps(gone) {
  return E(
    'ol',
    { class: 'mb-own-steps' + (gone ? ' mb-gone' : '') },
    [
      _('In Happ: “+” → add a subscription from a QR code or from the clipboard'),
      _('Wait for the “✅ Data received” node in Happ'),
      _('Delete this subscription in Happ, it is no longer needed'),
    ].map(function (t) {
      return E('li', {}, [t]);
    }),
  );
}

function card(url, gone) {
  var out = E('output', { class: 'mb-input' + (gone ? ' mb-gone' : ''), 'aria-label': _('Link for Happ') }, [url]);
  var hint = E('div', { class: 'mb-own-hint mb-muted mb-small', role: 'status' });
  var copy = E('button', { type: 'button', class: 'mb-btn' }, [views.svg(icons.COPY), _('Copy')]);

  copy.disabled = !!gone;
  copy.addEventListener('click', function () {
    clip.copy(out).then(function (ok) {
      hint.textContent = ok ? _('Link copied') : _('Copy it manually');
    });
  });

  return E('div', { class: 'mb-own-cap' }, [
    E('div', { class: 'mb-own-qr' + (gone ? ' mb-gone' : '') }, [
      qr.render(url, _('QR code of the link for Happ')),
      gone ? E('span', { class: 'mb-own-qr-x' }, [gone]) : '',
    ]),
    E('div', { class: 'mb-own-side' }, [steps(gone), E('div', { class: 'mb-own-url' }, [out, copy]), hint]),
  ]);
}

return baseclass.extend({
  button: function (label, cls, click) {
    return E('button', { type: 'button', class: 'mb-btn' + (cls ? ' ' + cls : ''), click: once(click) }, [label]);
  },

  creating: function () {
    return [
      E('div', { class: 'mb-own-wait', role: 'status' }, [E('span', { class: 'mb-own-pulse' }), _('Creating a link…')]),
    ];
  },

  live: function (url, rejected, clock) {
    return [
      card(url, ''),
      rejected
        ? views.note(
            _('Happ opened the link without a device ID. Turn on HWID sending in Happ and refresh this subscription.'),
            'mb-warn',
            icons.WARN,
            'alert',
          )
        : '',
      E('div', { class: 'mb-own-wait', role: 'status' }, [
        E('span', { class: 'mb-own-pulse' }),
        _('Waiting for a request from Happ…'),
        clock,
      ]),
    ];
  },

  gone: function (url, mark, text) {
    return [
      card(url, mark),
      E('div', { class: 'mb-own-wait mb-gone', role: 'status' }, [
        views.svg(icons.ALERT),
        text,
        E('span', { class: 'mb-own-left' }, [meta.left(0)]),
      ]),
    ];
  },

  unavailable: function (manual) {
    var text = _(
      'Capture is unavailable: the router has no %s module, so nothing can accept the request from Happ. You can enter the headers manually.',
    ).split('%s');

    return [
      views.note(
        [text[0], E('span', { class: 'mb-mono' }, ['uhttpd-mod-ucode']), text.slice(1).join('')],
        'mb-box',
        icons.ALERT,
      ),
      E('div', {}, [manual]),
    ];
  },
});
