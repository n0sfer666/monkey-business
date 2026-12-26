'use strict';
'require view';
'require dom';
'require ui';
'require view.monkey-business.api as api';
'require view.monkey-business.store as store';
'require view.monkey-business.kit.style as style';
'require view.monkey-business.kit.tabs as tabs';
'require view.monkey-business.kit.viewbar as viewbar';
'require view.monkey-business.kit.notify as notice';
'require view.monkey-business.model.settings as schema';
'require view.monkey-business.set.sections as sections';
'require view.monkey-business.set.availability as availabilitySettings';

style.add('set-view', style.MOBILE + '{.mb.mb-set .mb-vbar-acts .mb-btn-primary{padding-left:0;padding-right:0}}');

function dnsWarning(res) {
  switch (res && res.error) {
    case 'invalid_doh_backup_url':
      return schema.backupUrlError();
    case 'doh_backup_xray_unsupported':
      return _('Backup DoH requires Xray 26.10.31 or newer.');
    case 'invalid_direct_dns_backup':
      return _(
        'Direct DNS and its backup must be different IPv4 resolver addresses, neither belonging to this router.',
      );
    case 'direct_dns_backup_xray_unsupported':
      return _('Direct DNS backup requires Xray 26.10.31 or newer.');
    case 'invalid_direct_dns_backup_doh_url':
      return _('Direct DNS backup requires a valid HTTPS DoH URL.');
    case 'direct_dns_port_conflict':
      return _('A port required by Direct DNS backup is already in use.');
  }

  return null;
}

function dnsDraft() {
  return [
    ...['doh_backup', 'doh_url', 'direct_dns', 'direct_dns_backup'].map(function (opt) {
      return store.get('dns', opt) ?? '';
    }),
    String(store.get('global', 'tproxy_port') || 12345),
  ];
}

async function validateDns() {
  var draft = dnsDraft();
  var res = await api.dnsValidate.apply(api, draft).catch(function () {
    return null;
  });
  var warning = dnsWarning(res);

  if (warning) {
    notice.show(warning, 'warning');

    return false;
  }
  // Inputs remain editable during the RPC. Never stage a different DNS draft.
  if (
    !res ||
    res.ok !== true ||
    res.error ||
    dnsDraft().some(function (value, i) {
      return value !== draft[i];
    })
  ) {
    notice.show(_('Could not validate DNS settings. Try again.'), 'warning');

    return false;
  }

  return true;
}

function report(res) {
  var warning = dnsWarning(res);

  if (warning) return notice.show(warning, 'warning');
  if (res && res.error) return notice.show(_('Apply failed: ') + res.error, 'warning');
  if (res && res.skipped === 'disabled')
    return notice.show(_('Saved. The VPN is off — settings will apply when you turn it on.'), 'info');
  notice.show(_('Configuration applied.'), 'info');
}

return view.extend({
  handleSave: null,
  handleSaveApply: null,
  handleReset: null,

  load: function () {
    return L.hasViewPermission() ? Promise.all([store.load(), api.availabilitySettingsGet()]) : Promise.resolve(null);
  },

  render: function (data) {
    if (!L.hasViewPermission())
      return E('div', { class: 'mb mb-view' }, [
        tabs.render('settings'),
        E('p', {}, [_('Configuration editors require write access. Status is available on the Dashboard.')]),
      ]);
    this.availabilitySettings = data && data[1];
    this.root = E('div', { class: 'mb mb-view mb-set' });
    this.draw();

    return this.root;
  },

  draw: function () {
    var self = this;
    var errors = {};
    var readonly = !L.hasViewPermission();
    var locked = readonly;

    function act(name) {
      return ui.createHandlerFn(self, function () {
        locked = true;
        sync();

        return self[name]();
      });
    }

    var reset = E('button', { class: 'mb-btn', click: act('doReset') }, [_('Reset')]);
    var save = E('button', { class: 'mb-btn', click: act('doSave') }, [_('Save')]);
    var apply = E('button', { class: 'mb-btn mb-btn-primary', click: act('doApply') }, [_('Save & Apply')]);

    function sync() {
      var bad = locked || Object.keys(errors).length > 0;
      var dirty = store.dirty();

      reset.disabled = locked || !dirty;
      save.disabled = bad || !dirty;
      apply.disabled = bad;
    }

    dom.content(this.root, [
      tabs.render('settings'),
      viewbar.render(_('Settings'), _('Defaults are safe'), [reset, save, apply]),
      sections.render(errors, sync, readonly),
      this.availabilityPanel || (this.availabilityPanel = availabilitySettings.render(this.availabilitySettings)),
    ]);
    sync();
  },

  doReset: function () {
    return store
      .reset()
      .then(this.draw.bind(this))
      .catch(function () {
        window.location.reload();
      });
  },

  doSave: async function () {
    try {
      // Save stages UCI changes, which LuCI can later commit from any page.
      if (await validateDns()) await store.save();
    } catch (e) {
      notice.show(_('Save failed: ') + e, 'error');
    }
    this.draw();
  },

  doApply: async function () {
    try {
      if (await validateDns()) {
        await store.apply();
        report(await api.configApply());
      }
    } catch (e) {
      notice.show(_('Apply failed: ') + e, 'error');
    }
    this.draw();
  },
});
