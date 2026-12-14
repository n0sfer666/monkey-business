'use strict';
'require baseclass';
'require view.monkey-business.kit.style as style';
'require view.monkey-business.kit.switch as toggle';

style.add(
  'subhwid',
  [
    '.mb .mb-sub-hw{display:flex;align-items:center;gap:6px;font-size:12px;color:var(--mb-muted)}',
    '.mb .mb-sub-hw .mb-switch{width:30px;height:18px;border-radius:9px}',
    '.mb .mb-sub-hw .mb-switch::after{top:1px;left:1px;width:14px;height:14px}',
    '.mb .mb-sub-hw .mb-switch[aria-checked="true"]::after{left:13px}',
    '.mb .mb-sub-hw-long{display:none}',
    '.mb .mb-sub-hw-hint{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%);white-space:nowrap}',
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
    '}',
  ].join(''),
);

function hint(mode) {
  if (mode === '1') return _('The router’s hardware ID is sent with every fetch of this subscription.');
  if (mode === '0') return _('Turned off: the hardware ID is never sent, even if the provider asks for it.');

  return _('Off for now: turns on by itself when the provider asks for the device ID.');
}

return baseclass.extend({
  render: function (id, mode, commit, readonly) {
    var btn = toggle.render({
      checked: mode === '1',
      label: _('Send device ID (HWID)'),
      disabled: readonly,
      onChange: commit,
    });

    btn.setAttribute('aria-describedby', id);

    return E('div', { class: 'mb-sub-hw', title: hint(mode) }, [
      E('span', { class: 'mb-sub-hw-label' }, [
        E('span', { class: 'mb-sub-hw-short' }, ['HWID']),
        E('span', { class: 'mb-sub-hw-long' }, [_('Send device ID (HWID)')]),
        E('span', { id: id, class: 'mb-sub-hw-hint' }, [hint(mode)]),
      ]),
      btn,
    ]);
  },
});
