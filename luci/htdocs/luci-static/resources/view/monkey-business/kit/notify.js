'use strict';
'require baseclass';
'require ui';

function show(text, level) {
  ui.addNotification(null, E('p', {}, [text]), level);
}

return baseclass.extend({
  show: show,

  report: function (item) {
    if (!item.detail) return show(item.text, item.level);
    ui.addNotification(null, E('div', {}, [E('p', {}, [item.text]), E('p', {}, [item.detail])]), item.level);
  },

  fail: function (prefix) {
    return function (e) {
      show(prefix + ((e && e.message) || e), 'error');
    };
  },
});
