'use strict';
'require baseclass';
'require view.monkey-business.model.suberror as suberror';
'require view.monkey-business.kit.icons as icons';
'require view.monkey-business.srv.ownviews as views';

function card(main, title, text, click) {
  var cls = 'mb-own-card' + (main ? ' mb-main' : '');

  return E('button', { type: 'button', class: cls, 'data-autofocus': main ? '' : null, click: click }, [
    E('b', {}, [title]),
    E('span', {}, [text]),
  ]);
}

return baseclass.extend({
  render: function (o) {
    var box = E('input', { type: 'checkbox', class: 'mb-check', checked: o.ack ? '' : null });
    var pick = E('div', { class: 'mb-own-pick' + (o.ack ? '' : ' mb-own-off') }, [
      card(
        true,
        _('Capture from the device'),
        _(
          'The router shows a QR code. Add it to Happ as a subscription and the router records the headers Happ sends.',
        ),
        o.onCapture,
      ),
      card(
        false,
        _('Enter manually'),
        _('Fill in the headers yourself. x-hwid, the device ID from Happ, is required.'),
        o.onManual,
      ),
    ]);

    box.disabled = !!o.ack;
    pick.querySelectorAll('button').forEach(function (b) {
      b.disabled = !o.ack;
    });
    box.addEventListener('change', function () {
      if (box.checked) o.onAck(box);
    });

    return [
      o.broken ? views.note(suberror.text('owner_profile_missing'), 'mb-warn', icons.WARN, 'alert') : '',
      E('label', { class: 'mb-own-ack' + (o.ack ? ' mb-done' : '') }, [
        box,
        _('I understand the risk of the subscription being blocked'),
      ]),
      pick,
    ];
  },
});
