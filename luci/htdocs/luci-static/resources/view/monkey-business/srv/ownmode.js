'use strict';
'require baseclass';
'require dom';
'require view.monkey-business.kit.seg as seg';

function sent(owner, missing) {
  if (owner && missing) return _('nothing, the profile is missing');

  return owner ? _('the owner device profile') : _('the router ID');
}

function now(el, identity, missing) {
  var owner = identity === 'owner';

  el.className = 'mb-own-now' + (owner ? ' mb-warn' : '');
  dom.content(el, [
    E('span', { class: 'mb-own-dot' }),
    E('span', {}, [_('Now sent:'), ' ', E('b', {}, [sent(owner, missing)])]),
  ]);
}

return baseclass.extend({
  render: function (o) {
    var state = E('div');
    var group = seg.render({
      label: _('Whose ID to send'),
      options: [
        { value: 'router', label: _('Router') },
        { value: 'owner', label: _('Owner device') },
      ],
      value: o.view,
      onChange: o.onChange,
    });

    now(state, o.identity, o.missing);

    return {
      node: E('div', { class: 'mb-own-mode' }, [group, state]),
      view: function (v) {
        seg.select(group, v);
      },
      identity: function (id, missing) {
        now(state, id, missing);
      },
    };
  },
});
