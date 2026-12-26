'use strict';
'require baseclass';
'require dom';
'require view.monkey-business.kit.seg as seg';

function now(el, identity) {
  var owner = identity === 'owner';

  el.className = 'mb-own-now' + (owner ? ' mb-warn' : '');
  dom.content(el, [
    E('span', { class: 'mb-own-dot' }),
    E('span', {}, [_('Now sent: '), E('b', {}, [owner ? _('the owner device profile') : _('the router ID')])]),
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

    now(state, o.identity);

    return {
      node: E('div', { class: 'mb-own-mode' }, [group, state]),
      view: function (v) {
        seg.select(group, v);
      },
      identity: function (id) {
        now(state, id);
      },
    };
  },
});
