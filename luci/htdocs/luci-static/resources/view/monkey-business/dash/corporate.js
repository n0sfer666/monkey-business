'use strict';
'require baseclass';
'require view.monkey-business.model.requestid as requestid';
'require dom';
'require view.monkey-business.kit.style as style';
'require view.monkey-business.api as api';
'require view.monkey-business.kit.sheet as sheet';
'require view.monkey-business.kit.notify as notice';
'require view.monkey-business.kit.icons as icons';

style.add(
  'corporate',
  [
    '.mb .mb-corporate-list{display:flex;flex-direction:column;gap:10px}',
    '.mb .mb-corporate-row{display:grid;min-width:0;gap:8px;padding:10px 0;border-bottom:1px solid var(--mb-line);overflow-wrap:anywhere}',
    '.mb .mb-corporate-status{display:flex;gap:6px;align-items:center;color:var(--mb-text-2)}',
    '.mb .mb-corporate-status>[aria-hidden]{flex:none}',
    '.mb .mb-corporate-controls{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px 16px}',
    '.mb .mb-corporate-toggle,.mb .mb-corporate-actions{display:flex;align-items:center;gap:8px;min-width:0}',
    '.mb .mb-corporate-toggle>input{margin:0;flex:none}',
    '.mb .mb-corporate-actions{max-width:100%}',
    '.mb .mb-corporate-add{margin-top:10px}',
    '.mb .mb-corporate-status[data-route="proxy"]{color:var(--mb-accent-text);background:var(--mb-accent-tint)}',
    '.mb .mb-corporate-status[data-warning="true"]{color:var(--mb-warn-text);background:var(--mb-warn-tint)}',
    '.mb .mb-corporate-editor{display:flex;flex-direction:column;gap:14px}',
    '.mb .mb-corporate-editor label{display:flex;flex-direction:column;gap:6px}',
    '.mb .mb-corporate-editor [hidden]{display:none}',
  ].join(''),
);

function routeText(enabled) {
  return enabled ? _('Via VPN') : _('Direct, bypass VPN');
}

function validationMessage(item) {
  switch (item.code) {
    case 'invalid_name':
      return _('Enter a name of 1–64 characters without control characters.');
    case 'invalid_address':
      return _('Enter a public IPv4 address or a full DNS hostname.');
    case 'public_ipv4_required':
      return _('This IPv4 address is not a valid public gateway.');
    case 'invalid_port':
      return _('Enter a port from 1 to 65535 or leave it empty.');
    case 'duplicate_pair':
      return _('A rule already uses this gateway and port.');
    case 'invalid_count':
      return _('At most 32 corporate tunnels are allowed.');
    case 'dns_no_public_ipv4':
      return _('This hostname has no public IPv4 addresses.');
    case 'dns_tool_missing':
      return _('The router is missing bind-dig. Install it or enter a public IPv4 address.');
    case 'dns_unavailable':
      return _('The router’s DNS resolver is unavailable.');
    case 'dns_nxdomain':
      return _('The router’s DNS resolver could not find this hostname.');
    case 'dns_timeout':
      return _('The router’s DNS lookup timed out.');
    default:
      if (item.field === 'enabled') return _('Choose a routing mode.');
      if (item.field === 'requires_udp') return _('Check the UDP setting.');
      if (item.code.startsWith('dns_')) return _('The router could not resolve this hostname.');

      return _('Check the routing settings and try again.');
  }
}

function scopedMessage(item, rules) {
  if (item.code === 'dns_tool_missing') return validationMessage(item);

  var rule = rules.find(function (entry) {
    return entry.id === item.id;
  });

  return (rule ? rule.name + ': ' : '') + validationMessage(item);
}

function editorField(id, label, input, helpText) {
  var error = E('span', { id: id + '-error', class: 'mb-bad', role: 'alert' });
  var caption = E('span', { id: id + '-label' }, [label]);
  var help = helpText ? E('span', { id: id + '-help', class: 'mb-muted' }, [helpText]) : null;

  input.setAttribute('aria-labelledby', caption.id);
  input.setAttribute('aria-describedby', help ? help.id + ' ' + error.id : error.id);

  return { input: input, error: error, node: E('label', { class: 'mb-field' }, [caption, input, help || '', error]) };
}

function validCandidate(value, id) {
  return (
    value &&
    ['mode', 'region', 'direct', 'proxy'].every(function (key) {
      return typeof value[key] === 'string';
    }) &&
    Array.isArray(value.corporate_rules) &&
    value.corporate_rules.some(function (rule) {
      return rule && rule.id === id;
    }) &&
    value.corporate_rules.every(function (rule) {
      return (
        rule &&
        typeof rule.id === 'string' &&
        typeof rule.name === 'string' &&
        typeof rule.address === 'string' &&
        typeof rule.port === 'string' &&
        (rule.enabled === 0 || rule.enabled === 1) &&
        (rule.requires_udp === 0 || rule.requires_udp === 1)
      );
    })
  );
}

function edit(o, rule) {
  var original = rule || { id: 'corp_' + requestid.create(), name: '', address: '', port: '', requires_udp: 1 };
  var name = E('input', { class: 'mb-input', value: original.name, maxlength: 128 });
  var address = E('input', {
    class: 'mb-input',
    value: original.address,
    inputmode: 'url',
    autocapitalize: 'none',
    autocomplete: 'off',
    spellcheck: 'false',
  });
  var port = E('input', { class: 'mb-input', value: original.port, inputmode: 'numeric' });
  var enabled = E('select', { class: 'mb-input', required: '', 'aria-required': 'true' }, [
    E('option', { value: '', disabled: '' }, [_('Choose a routing mode')]),
    E('option', { value: '0' }, [routeText(false)]),
    E('option', { value: '1' }, [routeText(true)]),
  ]);
  var udp = E('input', { type: 'checkbox', checked: original.requires_udp ? '' : null });
  var fields = {
    name: editorField('mb-corp-name', _('Name'), name),
    address: editorField(
      'mb-corp-address',
      _('Gateway address'),
      address,
      _('DNS hostnames require bind-dig on the router, both for Direct and Via VPN.'),
    ),
    port: editorField('mb-corp-port', _('Port (optional)'), port),
    enabled: editorField('mb-corp-mode', _('Routing mode'), enabled),
    requires_udp: editorField('mb-corp-udp', _('Tunnel requires UDP'), udp),
  };
  var errors = E('div', { role: 'alert', class: 'mb-bad' });
  var save = E('button', { type: 'button', class: 'mb-btn mb-btn-primary' }, [_('Done')]);
  var cancel = E('button', { type: 'button', class: 'mb-btn' }, [_('Cancel')]);
  var pending = false;
  var s;

  function showErrors(items, candidate) {
    var summary = [];
    var byField = Object.create(null);

    items.forEach(function (item) {
      var key = item.field;

      if (
        Object.prototype.hasOwnProperty.call(fields, key) &&
        !fields[key].node.hidden &&
        (!item.id || item.id === original.id)
      ) {
        (byField[key] || (byField[key] = [])).push(validationMessage(item));
      } else {
        summary.push(scopedMessage(item, candidate.corporate_rules));
      }
    });

    var first;

    Object.keys(fields).forEach(function (key) {
      var field = fields[key];

      field.error.textContent = (byField[key] || []).join(' ');
      if (byField[key]) {
        field.input.setAttribute('aria-invalid', 'true');
        if (!first) first = field.input;
      } else {
        field.input.removeAttribute('aria-invalid');
      }
    });
    errors.textContent = summary.join(' · ');

    return first;
  }

  function showUdp() {
    fields.requires_udp.node.hidden = enabled.value !== '1';
  }

  function busy(value) {
    pending = value;
    save.disabled = cancel.disabled = value;
    Object.keys(fields).forEach(function (key) {
      fields[key].input.disabled = value;
    });
  }

  enabled.value = rule ? String(Number(!!rule.enabled)) : '';
  enabled.addEventListener('change', showUdp);
  showUdp();

  save.addEventListener('click', async function () {
    if (pending) return;

    var candidate = o.candidate();

    showErrors([], candidate);
    if (enabled.value !== '0' && enabled.value !== '1') {
      showErrors([{ field: 'enabled', code: 'invalid_flag' }], candidate).focus();

      return;
    }

    var next = {
      id: original.id,
      name: name.value,
      address: address.value,
      port: port.value,
      enabled: Number(enabled.value),
      requires_udp: udp.checked ? 1 : 0,
    };
    var index = candidate.corporate_rules.findIndex(function (item) {
      return item.id === next.id;
    });
    var first;

    if (index < 0) candidate.corporate_rules.push(next);
    else candidate.corporate_rules[index] = next;
    busy(true);
    try {
      var result = await api.routingValidate(candidate, original.id);

      if (
        !result ||
        typeof result.valid !== 'boolean' ||
        !Array.isArray(result.items) ||
        !result.items.every(function (item) {
          return item && typeof item.field === 'string' && typeof item.code === 'string';
        }) ||
        (result.valid && result.items.length)
      ) {
        throw new Error('Invalid routing validation response');
      }
      if (!result.valid) {
        first = showErrors(result.items, candidate);
        if (!result.items.length) errors.textContent = _('Check the routing settings and try again.');

        return;
      }
      if (!validCandidate(result.candidate, original.id)) {
        throw new Error('Invalid normalized routing candidate');
      }
      await o.change(result.candidate);
      s.close();
    } catch (_error) {
      errors.textContent = _('Could not validate routing. Try again.');
    } finally {
      busy(false);
      if (first) first.focus();
    }
  });
  cancel.addEventListener('click', function () {
    s.close();
  });
  s = sheet.open({
    title: _('Corporate tunnel'),
    locked: function () {
      return pending;
    },
    body: E('div', { class: 'mb-corporate-editor' }, [
      fields.name.node,
      fields.address.node,
      fields.port.node,
      fields.enabled.node,
      fields.requires_udp.node,
      errors,
    ]),
    actions: [cancel, save],
  });
}

function policyText(policy, enabled) {
  if (!enabled) return _('Direct: VPN is off');
  if (!policy) return _('Not applied');
  if (policy.route === 'proxy') return _('Via VPN');
  var reasons = {
    rule_off: _('Direct'),
    https_down: _('Direct: VPN unavailable'),
    udp_down: _('Direct: UDP targets did not respond'),
    return_cooldown: _('Direct: waiting to return'),
    stale_monitor: _('Direct: monitor stale'),
    awaiting_health: _('Direct: waiting for VPN'),
  };

  return reasons[policy.reason] || _('Direct');
}

function dnsText(status) {
  if (!status) return '';
  switch (status.state) {
    case 'pending':
      return _('DNS: waiting for lookup');
    case 'ready':
      return _('DNS: resolved');
    case 'stale':
      return _('DNS: lookup failed; using last known addresses');
    case 'unresolved':
      return _('DNS: unresolved');
    default:
      return '';
  }
}

return baseclass.extend({
  scopedMessage: scopedMessage,
  render: function (o) {
    var list = E('div', { class: 'mb-corporate-list' });
    var removed = [];

    function update(snapshot, dirty) {
      var candidate = o.candidate();

      if (!dirty) removed = [];
      var rows = candidate.corporate_rules.map(function (rule) {
        var policy = (snapshot.effective_policy || {})[rule.id];
        var appliedRule = (snapshot.candidate.corporate_rules || []).find(function (item) {
          return item.id === rule.id;
        });
        var changed = JSON.stringify(appliedRule) !== JSON.stringify(rule);
        var status = !changed && (snapshot.corporate_status || {})[rule.id];
        var dns = !/^[0-9.]+$/.test(rule.address) && dnsText(status);
        var toggle = E('input', {
          type: 'checkbox',
          checked: rule.enabled ? '' : null,
          disabled: o.readonly ? '' : null,
        });

        toggle.addEventListener('change', function () {
          rule.enabled = toggle.checked ? 1 : 0;
          o.change(candidate);
        });

        var verified = !snapshot.runtime_error && !changed && policy;
        var proxied = verified && snapshot.enabled && policy.route === 'proxy';
        var warning = verified && snapshot.enabled && rule.enabled && policy.route === 'direct';
        var statusText = policyText(policy, snapshot.enabled);
        var icon = null;

        if (snapshot.runtime_error) statusText = _('Routing state could not be verified');
        else if (changed) statusText = _('Not applied');
        if (proxied || warning) {
          icon = E('span', { 'aria-hidden': 'true' });
          icon.innerHTML = proxied ? icons.ARROW : icons.WARN;
        }

        return E('div', { class: 'mb-corporate-row' }, [
          E('strong', {}, [rule.name]),
          E('span', {}, [rule.address + (rule.port ? ':' + rule.port : '')]),
          E(
            'span',
            {
              class: 'mb-corporate-status',
              'data-route': proxied ? 'proxy' : null,
              'data-warning': String(!!warning),
            },
            [icon || '', E('span', {}, [statusText])],
          ),
          dns ? E('span', { class: status.state === 'ready' ? 'mb-muted' : 'mb-bad' }, [dns]) : '',
          status && status.conflict
            ? E('span', { class: 'mb-bad' }, [_('Overlaps another rule on a gateway IP and port.')])
            : '',
          E('div', { class: 'mb-corporate-controls' }, [
            E('label', { class: 'mb-corporate-toggle' }, [toggle, E('span', {}, [_('Via VPN')])]),
            E('div', { class: 'mb-corporate-actions' }, [
              E(
                'button',
                {
                  type: 'button',
                  class: 'mb-btn',
                  disabled: o.readonly ? '' : null,
                  click: function () {
                    edit(o, rule);
                  },
                },
                [_('Edit')],
              ),
              E(
                'button',
                {
                  type: 'button',
                  class: 'mb-btn',
                  disabled: o.readonly ? '' : null,
                  click: function () {
                    removed.push(rule);
                    candidate.corporate_rules = candidate.corporate_rules.filter(function (item) {
                      return item.id !== rule.id;
                    });
                    o.change(candidate);
                    notice.show(_('Removed from draft. Discard changes to undo.'), 'info');
                  },
                },
                [_('Remove')],
              ),
            ]),
          ]),
        ]);
      });

      removed.forEach(function (rule) {
        rows.push(
          E('div', {}, [
            E('span', {}, [rule.name + ' · ' + _('Removed from draft')]),
            E(
              'button',
              {
                type: 'button',
                class: 'mb-btn',
                click: function () {
                  removed = removed.filter(function (item) {
                    return item.id !== rule.id;
                  });
                  candidate.corporate_rules.push(rule);
                  o.change(candidate);
                },
              },
              [_('Undo')],
            ),
          ]),
        );
      });
      if (!rows.length) rows.push(E('p', { class: 'mb-muted' }, [_('No corporate rules configured')]));
      dom.content(list, rows);
    }

    return {
      node: E('section', {}, [
        E('h3', {}, [_('Corporate tunnels')]),
        list,
        E(
          'button',
          {
            type: 'button',
            class: 'mb-btn mb-corporate-add',
            disabled: o.readonly ? '' : null,
            click: function () {
              edit(o);
            },
          },
          [_('Add')],
        ),
      ]),
      update: update,
    };
  },
});
