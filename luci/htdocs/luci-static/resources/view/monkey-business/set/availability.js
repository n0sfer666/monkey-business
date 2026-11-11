'use strict';
'require baseclass';
'require view.monkey-business.kit.field as field';
'require view.monkey-business.kit.style as style';
'require view.monkey-business.api as api';
'require view.monkey-business.kit.notify as notice';

style.add(
  'set-availability',
  [
    '.mb .mb-availability{display:flex;flex-direction:column;gap:16px;padding:16px;margin-top:14px;min-width:0}',
    '.mb .mb-availability-head{display:flex;flex-direction:column;gap:6px}',
    '.mb .mb-availability-head p{margin:0}',
    '.mb .mb-availability-targets{display:flex;flex-direction:column;gap:14px}',
    '.mb .mb-availability-target{display:grid;grid-template-columns:minmax(0,1fr) 140px;gap:12px;align-items:end}',
    '.mb .mb-availability-label{display:flex;flex-direction:column;gap:6px;min-width:0}',
    '.mb .mb-availability-actions{display:flex;justify-content:flex-end}',
    style.MOBILE + '{',
    '.mb .mb-availability-target{grid-template-columns:minmax(0,1fr)}',
    '.mb .mb-availability-actions .mb-btn{width:100%;white-space:normal}',
    '}',
  ].join(''),
);

return baseclass.extend({
  render: function (initial) {
    if (!initial || initial.error) return E('p', {}, [_('Availability settings unavailable')]);
    var revision = initial.revision;
    var fields = initial.targets.map(function (target, index) {
      var url = field.text({
        id: 'mb-availability-url-' + index,
        value: target.url,
        onInput: function () {},
      });

      url.type = 'url';
      url.maxLength = 1024;

      return {
        url: url,
        code: field.select({
          id: 'mb-availability-code-' + index,
          value: String(target.expected_status),
          options: [200, 204].map(function (code) {
            return { value: String(code), label: String(code) };
          }),
          onChange: function () {},
        }),
      };
    });
    var apply = E(
      'button',
      {
        type: 'button',
        class: 'mb-btn mb-btn-primary',
        click: function () {
          apply.disabled = true;
          var targets = fields.map(function (field) {
            return { url: field.url.value, expected_status: Number(field.code.value) };
          });

          api
            .availabilitySettingsApply(revision, targets)
            .then(function (result) {
              if (result.error) {
                notice.show(result.error, 'warning');

                return;
              }
              revision = result.revision;
              notice.show(_('Availability targets saved.'), 'info');
            })
            .catch(notice.fail(_('Save failed: ')))
            .finally(function () {
              apply.disabled = false;
            });
        },
      },
      [_('Apply availability targets')],
    );

    return E('section', { class: 'mb-panel mb-availability' }, [
      E('div', { class: 'mb-availability-head' }, [
        E('h2', {}, [_('HTTPS availability targets')]),
        E('p', { class: 'mb-muted' }, [
          _(
            'Two distinct hosts. TLS verification is required; redirects are rejected. Applies only to availability checks.',
          ),
        ]),
      ]),
      E(
        'div',
        { class: 'mb-availability-targets' },
        fields.map(function (target, index) {
          return E('div', { class: 'mb-availability-target' }, [
            E('label', { class: 'mb-availability-label', for: target.url.id }, [
              E('span', {}, [_('HTTPS target') + ' ' + (index + 1)]),
              target.url,
            ]),
            E('label', { class: 'mb-availability-label', for: target.code.id }, [
              E('span', {}, [_('Expected status')]),
              target.code,
            ]),
          ]);
        }),
      ),
      E('div', { class: 'mb-availability-actions' }, [apply]),
    ]);
  },
});
