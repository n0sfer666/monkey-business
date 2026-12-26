'use strict';
'require baseclass';
'require view.monkey-business.api as api';
'require view.monkey-business.kit.guard as guard';
'require view.monkey-business.kit.style as style';
'require view.monkey-business.dash.routing as routing';
'require view.monkey-business.model.routingsnapshot as routingsnapshot';

style.add(
  'dash-routing-panel',
  [
    '.mb .mb-dash-rslot{display:contents}',
    '.mb .mb-dash-routing[hidden]{display:none}',
    '.mb .mb-btn.mb-dash-rfix{align-self:flex-start}',
    '.mb .mb-btn.mb-dash-rfix[hidden]{display:none}',
    '.mb .mb-dash-rnote:empty{display:none}',
  ].join(''),
);

return baseclass.extend({
  render: function (o) {
    var view = null;
    var text = E('p', { role: 'status', 'aria-live': 'polite' });
    var detail = E('p', { class: 'mb-muted' });
    var repair = E(
      'button',
      { type: 'button', class: 'mb-btn mb-btn-primary mb-dash-rfix', disabled: o.readonly ? '' : null },
      [_('Repair now')],
    );
    var note = E('p', { class: 'mb-muted mb-dash-rnote', role: 'status', 'aria-live': 'polite' });
    var notice = E('section', { class: 'mb-panel mb-dash-routing', 'aria-label': _('Routing') }, [
      E('h2', {}, [_('Routing')]),
      text,
      detail,
      repair,
      note,
    ]);
    var slot = E('div', { class: 'mb-dash-rslot' }, [notice]);

    function show(snapshot) {
      var problem = routingsnapshot.problem(snapshot);

      if (text.textContent !== problem.text) text.textContent = problem.text;
      if (detail.textContent !== problem.detail) detail.textContent = problem.detail;
      repair.hidden = !routingsnapshot.repairable(snapshot);
    }

    function update(next) {
      var usable = routingsnapshot.usable(next);

      notice.hidden = usable;
      if (view) view.node.hidden = !usable;
      if (!usable) return show(next);
      note.textContent = '';
      if (view) return view.update(next);
      view = routing.render(Object.assign({}, o, { snapshot: next }));
      slot.appendChild(view.node);
    }

    function restored(result) {
      if (result && result.error) {
        note.textContent = _('Not restored. Code: %s').format(result.error);

        return;
      }
      note.textContent = '';

      return api.routingGet().then(update);
    }

    repair.addEventListener('click', function () {
      guard.run(repair, function () {
        note.textContent = _('Restoring…');

        return api
          .routingRepair(0, true)
          .then(restored)
          .catch(function () {
            note.textContent = _('Response lost. Reload the page to see the current state.');
          });
      });
    });

    update(o.snapshot);

    return { node: slot, update: update };
  },
});
