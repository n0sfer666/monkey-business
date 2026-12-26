'use strict';
'require baseclass';
'require view.monkey-business.kit.icons as icons';
'require view.monkey-business.model.ownerheaders as rules';

function eye(shown, apply) {
  var btn = E('button', { type: 'button', class: 'mb-own-eye' });

  function paint() {
    btn.setAttribute('aria-pressed', shown ? 'true' : 'false');
    btn.setAttribute('aria-label', shown ? _('Hide ID') : _('Show ID'));
    btn.innerHTML = shown ? icons.EYE_OFF : icons.EYE;
    apply(shown);
  }

  btn.addEventListener('click', function () {
    shown = !shown;
    paint();
  });
  paint();

  return btn;
}

function row(pair) {
  var value = E('span', { class: 'mb-own-hv' }, [pair[1]]);
  var tail =
    pair[0] === rules.HWID
      ? eye(false, function (on) {
          value.textContent = on ? pair[1] : rules.mask(pair[1]);
        })
      : E('span');

  return E('div', { class: 'mb-own-hrow' }, [E('span', { class: 'mb-own-hn' }, [pair[0]]), value, tail]);
}

return baseclass.extend({
  eye: eye,

  render: function (headers) {
    return E('div', { class: 'mb-own-hdrs' }, (headers || []).map(row));
  },
});
