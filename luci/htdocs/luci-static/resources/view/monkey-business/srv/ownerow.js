'use strict';
'require baseclass';
'require view.monkey-business.kit.inline as inline';
'require view.monkey-business.kit.icons as icons';
'require view.monkey-business.model.ownerheaders as rules';
'require view.monkey-business.srv.ownhdrs as hdrs';
'require view.monkey-business.srv.ownviews as views';

var seq = 0;

function fit(ta) {
  ta.style.height = 'auto';
  ta.style.height = ta.scrollHeight + 'px';
}

function bad(el, on, id) {
  if (!el || !el.classList) return;
  el.classList.toggle('mb-bad', on);
  el.setAttribute('aria-invalid', on ? 'true' : 'false');
  if (on) el.setAttribute('aria-describedby', id);
  else el.removeAttribute('aria-describedby');
}

return baseclass.extend({
  fit: fit,

  render: function (item, o) {
    var id = 'mb-own-err-' + ++seq;
    var shown = true;
    var ta = E('textarea', { class: 'mb-inl mb-own-v', rows: '1', spellcheck: 'false' });
    var name = item.hwid
      ? E('span', { class: 'mb-own-fixed' }, [rules.HWID])
      : E('input', { type: 'text', class: 'mb-inl mb-n', value: item.name, spellcheck: 'false' });
    var tail;
    var err = null;
    var node;

    function label() {
      var n = item.hwid ? rules.HWID : name.value.trim() || _('header');

      ta.setAttribute('aria-label', _('Value of %s').format(n));
      if (!item.hwid) tail.setAttribute('aria-label', _('Remove header %s').format(n));
    }

    ta.value = item.value;
    ta.addEventListener('keydown', function (ev) {
      if (ev.key === 'Enter') ev.preventDefault();
    });
    ta.addEventListener('input', function () {
      if (/[\r\n]/.test(ta.value)) ta.value = ta.value.replace(/[\r\n]+/g, '');
      item.value = ta.value;
      fit(ta);
      o.onInput();
    });
    ta.addEventListener('blur', o.onBlur);

    if (item.hwid) {
      tail = hdrs.eye(!item.value, function (on) {
        shown = on;
        ta.readOnly = !on;
        ta.value = on ? item.value : rules.mask(item.value);
        fit(ta);
      });
    } else {
      name.setAttribute('aria-label', _('Header name'));
      name.addEventListener('input', function () {
        item.name = name.value;
        label();
        o.onInput();
      });
      name.addEventListener('blur', o.onBlur);
      tail = E('button', { type: 'button', class: 'mb-btn mb-icon mb-own-x', click: o.onRemove });
      tail.innerHTML = icons.CROSS;
    }

    label();
    node = E('div', { class: 'mb-own-erow' }, [name, ta, tail]);
    window.requestAnimationFrame(function () {
      fit(ta);
    });

    return {
      node: node,
      name: name,
      value: ta,
      shown: function () {
        return shown;
      },
      err: function (e) {
        bad(name, !!e && e.field === 'name', id);
        bad(ta, !!e && e.field === 'value', id);
        if (err) node.removeChild(err);
        err = e ? E('span', { class: 'mb-own-err', id: id }, [views.svg(icons.ALERT), e.text]) : null;
        if (err) node.appendChild(err);
      },
      focus: function (e) {
        var el = e && e.field === 'name' && !item.hwid ? name : ta;

        if (el === ta && !shown) tail.click();
        el.focus();
      },
    };
  },
});
