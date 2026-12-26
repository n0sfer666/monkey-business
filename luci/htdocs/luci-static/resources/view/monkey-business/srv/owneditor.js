'use strict';
'require baseclass';
'require view.monkey-business.kit.icons as icons';
'require view.monkey-business.model.ownerheaders as rules';
'require view.monkey-business.model.suberror as suberror';
'require view.monkey-business.srv.ownerow as ownerow';
'require view.monkey-business.srv.ownviews as views';

function items(headers) {
  var out = (headers || []).map(function (p) {
    return { name: p[0], value: p[1], hwid: p[0] === rules.HWID };
  });

  if (
    !out.some(function (it) {
      return it.hwid;
    })
  )
    out.unshift({ name: rules.HWID, value: '', hwid: true });

  return out;
}

return baseclass.extend({
  create: function (o) {
    var list = items(o.headers);
    var start = JSON.stringify(rules.pairs(list));
    var all = false;
    var box = E('div', { class: 'mb-own-edit' });
    var count = E('span', { class: 'mb-muted mb-small' });
    var add = E('button', { type: 'button', class: 'mb-link' }, [views.svg(icons.PLUS), _('Add header')]);
    var errs = [];

    function shown(i) {
      return all || list[i].touched ? errs[i] : null;
    }

    function refresh() {
      errs = rules.check(list);
      list.forEach(function (it, i) {
        it.view.err(shown(i));
      });
      count.textContent = _('%d of %d').format(list.length, rules.MAX);
      add.disabled = list.length >= rules.MAX;
      if (o.onState)
        o.onState(
          list.some(function (_it, i) {
            return !!shown(i);
          }),
        );
    }

    function mount(it) {
      it.view = ownerow.render(it, {
        onInput: refresh,
        onBlur: function () {
          it.touched = true;
          refresh();
        },
        onRemove: function () {
          var i = list.indexOf(it);

          box.removeChild(it.view.node);
          list.splice(i, 1);
          refresh();
          (list[i] || list[i - 1]).view.focus();
        },
      });
      box.insertBefore(it.view.node, box.lastChild);
    }

    box.appendChild(E('div', { class: 'mb-own-add' }, [add, count]));
    list.forEach(mount);
    add.addEventListener('click', function () {
      var it = { name: '', value: '', hwid: false };

      list.push(it);
      mount(it);
      refresh();
      it.view.name.focus();
    });
    refresh();

    return {
      nodes: [
        o.dropped && o.dropped.length
          ? views.note(_('Not accepted from Happ: %s').format(o.dropped.join(', ')), 'mb-warn', icons.WARN)
          : '',
        box,
      ],
      saved: function () {
        o.fresh = false;
        start = JSON.stringify(rules.pairs(list));
      },
      dirty: function () {
        return !!o.fresh || JSON.stringify(rules.pairs(list)) !== start;
      },
      pairs: function () {
        return rules.pairs(list);
      },
      check: function () {
        var i;

        all = true;
        refresh();
        i = errs.findIndex(Boolean);
        if (i >= 0) list[i].view.focus(errs[i]);

        return i < 0;
      },
      reject: function (res) {
        var it = list[res.index];
        var e = { field: res.field === 'name' ? 'name' : 'value', text: suberror.text('owner_invalid_header') };

        if (!it) return false;
        it.view.err(e);
        it.view.focus(e);

        return true;
      },
    };
  },
});
