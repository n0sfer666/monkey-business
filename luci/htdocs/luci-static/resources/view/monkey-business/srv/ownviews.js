'use strict';
'require baseclass';
'require view.monkey-business.kit.icons as icons';
'require view.monkey-business.srv.ownhdrs as hdrs';

function svg(markup) {
  var box = E('span');

  box.innerHTML = markup;

  return box.firstChild;
}

function note(text, cls, icon, role) {
  return E('div', { class: 'mb-own-note' + (cls ? ' ' + cls : ''), role: role || null }, [
    icon ? svg(icon) : '',
    E('span', {}, [].concat(text)),
  ]);
}

return baseclass.extend({
  svg: svg,
  note: note,

  warn: function () {
    return E('div', { class: 'mb-own-warn', role: 'note' }, [
      svg(icons.WARN),
      E('div', {}, [
        E('b', {}, [_('This bypasses the provider terms:')]),
        ' ',
        _(
          'the router poses as your device. The provider may detect it (a different TLS fingerprint, one device from two IPs when you are away) and block the subscription. If the router has already sent its own ID, remove its device in the provider account.',
        ),
      ]),
    ]);
  },

  result: function (r) {
    if (!r) return '';

    return E('div', { class: 'mb-own-res ' + (r.ok ? 'mb-ok' : 'mb-err'), role: r.ok ? 'status' : 'alert' }, [
      svg(r.ok ? icons.CHECK : icons.ALERT),
      E('span', {}, [r.text]),
    ]);
  },

  meta: function (pair) {
    return E('div', { class: 'mb-own-meta' }, [E('span', {}, [pair[0]]), E('span', {}, [pair[1] || ''])]);
  },

  router: function (info) {
    var out = [
      hdrs.render(info.router && info.router.headers),
      note(_('These headers are sent with every subscription fetch while the HWID switch is on.')),
    ];

    if (info.dev) out.push(note(_('The test stand does not send HWID')));
    else if (!(info.router && info.router.hwid_available)) out.push(note(_('No ID source found on this hardware')));

    return out;
  },
});
