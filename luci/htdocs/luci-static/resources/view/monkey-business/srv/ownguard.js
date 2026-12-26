'use strict';
'require baseclass';
'require view.monkey-business.kit.confirm as confirm';

return baseclass.extend({
  create: function (o) {
    var asking = null;

    function leave() {
      var ed = o.editor();

      if (!ed || !ed.dirty()) return Promise.resolve(true);
      if (!asking)
        asking = confirm
          .ask({
            title: _('Discard the changes?'),
            body: _('The headers you entered will not be saved.'),
            actions: [
              { label: _('Keep editing'), kind: 'cancel', value: false },
              { label: _('Discard'), kind: 'danger', value: true },
            ],
          })
          .then(function (yes) {
            asking = null;

            return !!yes;
          });

      return asking;
    }

    return {
      leave: leave,
      hold: function (close) {
        var ed = o.editor();

        if (!ed || !ed.dirty()) return false;
        leave().then(function (ok) {
          if (ok) close();
        });

        return true;
      },
    };
  },
});
