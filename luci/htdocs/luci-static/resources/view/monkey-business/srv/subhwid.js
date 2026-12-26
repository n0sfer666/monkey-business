'use strict';
'require baseclass';
'require view.monkey-business.kit.style as style';
'require view.monkey-business.kit.switch as toggle';
'require view.monkey-business.kit.icons as icons';

style.add(
  'subhwid',
  [
    '.mb .mb-sub-hw{display:flex;align-items:center;gap:6px;font-size:12px;color:var(--mb-muted)}',
    '.mb .mb-sub-hw .mb-switch{width:30px;height:18px;border-radius:9px}',
    '.mb .mb-sub-hw .mb-switch::after{top:1px;left:1px;width:14px;height:14px}',
    '.mb .mb-sub-hw .mb-switch[aria-checked="true"]::after{left:13px}',
    '.mb .mb-sub-hw-long{display:none}',
    '.mb .mb-sub-hw-hint{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%);white-space:nowrap}',
    '.mb .mb-sub-gear{width:22px;height:22px;padding:0;border:0;border-radius:4px;background:transparent;color:var(--mb-muted)}',
    '.mb .mb-sub-gear svg{width:15px;height:15px}',
    '.mb .mb-sub-gear:hover{color:var(--mb-text)}',
    '.mb .mb-sub-gear.mb-own{color:var(--mb-warn);background:var(--mb-warn-tint)}',
    '.mb .mb-sub-hw-hint.mb-own{color:var(--mb-warn-text)}',
    style.MOBILE + '{',
    '.mb .mb-sub-hw{gap:10px;padding:10px;font-size:13px;color:var(--mb-text);background:var(--mb-bg);',
    'border:1px solid var(--mb-line);border-radius:8px}',
    '.mb .mb-sub-hw-label{display:flex;flex-direction:column;gap:2px;flex:1;min-width:0}',
    '.mb .mb-sub-hw-short{display:none}',
    '.mb .mb-sub-hw-long{display:inline}',
    '.mb .mb-sub-hw-hint{position:static;width:auto;height:auto;overflow:visible;clip-path:none;white-space:normal;',
    'font-size:12px;color:var(--mb-muted)}',
    '.mb .mb-sub-hw .mb-switch{width:44px;height:26px;border-radius:13px}',
    '.mb .mb-sub-hw .mb-switch::after{top:2px;left:2px;width:20px;height:20px}',
    '.mb .mb-sub-hw .mb-switch[aria-checked="true"]::after{left:20px}',
    '.mb .mb-sub-gear{position:relative;width:36px;height:36px;border:1px solid var(--mb-line-strong);border-radius:8px;',
    'background:var(--mb-btn)}',
    '.mb .mb-sub-gear::after{content:"";position:absolute;inset:-5px}',
    '.mb .mb-sub-gear svg{width:18px;height:18px}',
    '.mb .mb-sub-gear.mb-own{border-color:var(--mb-warn-edge)}',
    '}',
  ].join(''),
);

function hint(mode, owner, missing) {
  if (mode === '1' && owner && missing)
    return _('Nothing is sent: the owner device profile is missing. Capture it again in the settings.');
  if (mode === '1' && owner) return _('The owner device profile is sent: the Happ headers from your phone.');
  if (mode === '1') return _('The router’s hardware ID is sent with every fetch of this subscription.');
  if (mode === '0') return _('Turned off: the hardware ID is never sent, even if the provider asks for it.');

  return _('Off for now: turns on by itself when the provider asks for the device ID.');
}

function gear(o, owner) {
  var label = _('Configure the device ID sent');
  var state = o.missing ? _('the owner device profile is missing') : _('the owner device profile is sent');
  var btn = E('button', {
    type: 'button',
    class: 'mb-btn mb-icon mb-sub-gear' + (owner ? ' mb-own' : ''),
    'aria-haspopup': 'dialog',
    'aria-label': owner ? label + ': ' + state : label,
    title: owner ? label + ': ' + state : label,
    click: o.onOwner,
  });

  btn.innerHTML = icons.GEAR;

  return btn;
}

return baseclass.extend({
  render: function (o) {
    var owner = o.identity === 'owner';
    var tip = hint(o.mode, owner, o.missing);
    var btn = toggle.render({
      checked: o.mode === '1',
      label: _('Send device ID (HWID)'),
      disabled: o.readonly,
      onChange: o.onChange,
    });

    btn.setAttribute('aria-describedby', o.id);

    return E('div', { class: 'mb-sub-hw', title: tip }, [
      E('span', { class: 'mb-sub-hw-label' }, [
        E('span', { class: 'mb-sub-hw-short' }, ['HWID']),
        E('span', { class: 'mb-sub-hw-long' }, [_('Send device ID (HWID)')]),
        E('span', { id: o.id, class: 'mb-sub-hw-hint' + (o.mode === '1' && owner ? ' mb-own' : '') }, [tip]),
      ]),
      btn,
      o.mode === '1' ? gear(o, owner) : '',
    ]);
  },
});
