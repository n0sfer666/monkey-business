'use strict';
'require baseclass';
'require view.monkey-business.api as api';
'require view.monkey-business.kit.style as style';
'require view.monkey-business.kit.guard as guard';
'require view.monkey-business.model.exitip as model';

style.add(
  'dash-exit',
  [
    '.mb .mb-dash-exitrow{display:flex;align-items:center;gap:8px;min-width:0}',
    '.mb .mb-dash-exitip{min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}',
    '.mb .mb-dash-exitfailed{white-space:normal;overflow-wrap:anywhere;font-family:inherit}',
    '.mb .mb-dash-exitresult{min-width:0;flex:1}',
    style.MOBILE + '{',
    '.mb .mb-dash-field.mb-dash-exit{flex-direction:row;align-items:center;gap:8px}',
    '.mb .mb-dash-exit .mb-dash-exitrow{flex-grow:1}',
    '.mb .mb-dash-exitip{flex-grow:1}',
    '.mb .mb-dash-exit .mb-link{padding:6px 0}',
    '}',
  ].join(''),
);

return baseclass.extend({
  render: function () {
    var value = E('span', { class: 'mb-mono mb-dash-exitip', 'aria-live': 'polite' }, ['—']);
    var detail = E('span', { class: 'mb-small mb-muted', hidden: '' });

    function paint(result) {
      var info = model.info(result);

      value.textContent = info.text;
      value.title = info.detail;
      value.classList.toggle('mb-dash-exitfailed', info.failed);
      detail.textContent = info.failed ? info.detail : '';
      detail.hidden = !info.failed;
    }

    var check = E(
      'button',
      {
        type: 'button',
        class: 'mb-link',
        title: _('Looks up the external IP using api.ip.sb through the split rules'),
      },
      [_('Check')],
    );

    check.addEventListener('click', function () {
      guard.run(check, function () {
        value.textContent = _('checking…');
        value.classList.remove('mb-dash-exitfailed');
        value.title = '';
        detail.hidden = true;

        return api
          .checkExit('')
          .then(paint)
          .catch(function () {
            paint({ error: 'rpc_failed' });
          });
      });
    });

    return E('div', { class: 'mb-dash-field mb-dash-exit' }, [
      E('span', { class: 'mb-muted mb-small' }, [_('Exit IP')]),
      E('div', { class: 'mb-dash-exitresult' }, [E('div', { class: 'mb-dash-exitrow' }, [value, check]), detail]),
    ]);
  },
});
