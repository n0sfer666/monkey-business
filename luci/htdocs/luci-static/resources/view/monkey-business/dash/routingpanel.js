'use strict';
'require baseclass';
'require view.monkey-business.kit.style as style';
'require view.monkey-business.dash.routing as routing';
'require view.monkey-business.model.routingsnapshot as routingsnapshot';

style.add('dash-routing-panel', '.mb .mb-dash-rslot{display:contents}.mb .mb-dash-routing[hidden]{display:none}');

return baseclass.extend({
  render: function (o) {
    var view = null;
    var text = E('p', { role: 'status', 'aria-live': 'polite' });
    var detail = E('p', { class: 'mb-muted' });
    var notice = E('section', { class: 'mb-panel mb-dash-routing', 'aria-label': _('Routing') }, [
      E('h2', {}, [_('Routing')]),
      text,
      detail,
    ]);
    var slot = E('div', { class: 'mb-dash-rslot' }, [notice]);

    function show(snapshot) {
      var problem = routingsnapshot.problem(snapshot);

      if (text.textContent !== problem.text) text.textContent = problem.text;
      if (detail.textContent !== problem.detail) detail.textContent = problem.detail;
    }

    function update(next) {
      var usable = routingsnapshot.usable(next);

      notice.hidden = usable;
      if (view) view.node.hidden = !usable;
      if (!usable) return show(next);
      if (view) return view.update(next);
      view = routing.render(Object.assign({}, o, { snapshot: next }));
      slot.appendChild(view.node);
    }

    update(o.snapshot);

    return { node: slot, update: update };
  },
});
