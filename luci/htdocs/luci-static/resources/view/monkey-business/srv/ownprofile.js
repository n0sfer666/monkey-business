'use strict';
'require baseclass';
'require view.monkey-business.api as api';
'require view.monkey-business.kit.confirm as confirm';
'require view.monkey-business.model.ownermeta as meta';
'require view.monkey-business.srv.ownhdrs as hdrs';
'require view.monkey-business.srv.ownviews as views';
'require view.monkey-business.srv.owncapview as cv';

function ask(btn) {
  return confirm.ask({
    title: _('Delete the owner device profile?'),
    body: _(
      'The router will send its own ID again. To use the owner device later, capture or enter the headers again.',
    ),
    actions: [
      { label: _('Cancel'), kind: 'cancel', value: false },
      { label: _('Delete profile'), kind: 'danger', value: true },
    ],
    back: function () {
      return btn;
    },
  });
}

return baseclass.extend({
  render: function (owner, o) {
    var del = E(
      'button',
      {
        type: 'button',
        class: 'mb-btn mb-btn-danger mb-own-footl',
        'aria-haspopup': 'dialog',
        click: function () {
          ask(del).then(function (yes) {
            if (yes) return api.subscriptionOwnerDelete(o.sid).then(o.onDeleted, o.onFail);
          });
        },
      },
      [_('Delete profile')],
    );

    return {
      body: [views.meta(meta.profile(owner)), hdrs.render(owner.headers)],
      foot: [del, cv.button(_('Recapture'), '', o.onRecapture), cv.button(_('Edit'), '', o.onEdit)],
    };
  },
});
