'use strict';
'require baseclass';

function opts(list) {
  return list.map(function (v) {
    return { value: v, label: v };
  });
}

// Keep these URL rules in sync with src/generator/doh-backup.uc; do not resolve the host.
function validMainDoh(value) {
  if (/[\\#]/.test(value) || /%(?![a-f0-9]{2})/i.test(value)) return false;
  for (var i = 0; i < value.length; i++) {
    var code = value.charCodeAt(i);

    if (code <= 32 || code === 127) return false;
  }

  var parts = /^https:\/\/([a-z0-9.-]+|\[[0-9a-f:.]+\])(?::([0-9]{1,5}))?(?:[/?].*)?$/i.exec(value);

  if (!parts || (parts[2] != null && (+parts[2] < 1 || +parts[2] > 65535))) return false;

  var host = parts[1].toLowerCase().replace(/\.$/, '');
  var parsed;

  try {
    parsed = new URL(value);
  } catch (_) {
    return false;
  }
  if (host[0] === '[') {
    return !/^\[(?:2001:4860:4860::(?:8888|8844)|::ffff:808:(?:808|404))\]$/.test(parsed.hostname);
  }
  if (host === 'dns.google' || parsed.hostname === '8.8.8.8' || parsed.hostname === '8.8.4.4') return false;
  if (host.length > 253 || parsed.hostname.replace(/\.$/, '') !== host) return false;

  return host.split('.').every(function (label) {
    return label.length <= 63 && /^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$/.test(label);
  });
}

function backupUrlError() {
  return _('Backup DoH requires a regular HTTPS DoH URL other than Google Public DNS.');
}

return baseclass.extend({
  backupUrlError: backupUrlError,
  sections: [
    {
      sid: 'global',
      title: _('General'),
      hint: _('Routing mode and region live on the Dashboard'),
      rows: [
        {
          opt: 'kill_switch',
          kind: 'flag',
          def: '1',
          label: _('Kill-switch'),
          hint: _('Drop LAN traffic instead of leaking it direct when the tunnel does not carry it'),
          brief: _('Drop LAN traffic instead of leaking it direct'),
        },
        {
          opt: 'ipv6_block',
          kind: 'flag',
          def: '1',
          label: _('Block IPv6'),
          hint: _('Clients get no IPv6, so nothing leaks around the IPv4 tunnel'),
          brief: _('Nothing leaks around the IPv4 tunnel'),
        },
        {
          opt: 'tproxy_port',
          kind: 'text',
          def: '12345',
          label: _('TPROXY port'),
          hint: _('Change only on conflicts'),
          mono: true,
          width: '80px',
          layout: 'short',
          check: 'port',
        },
        {
          opt: 'log_level',
          kind: 'select',
          def: 'warning',
          label: _('Log level'),
          width: '120px',
          layout: 'pick',
          options: opts(['none', 'error', 'warning', 'info', 'debug']),
        },
      ],
    },
    {
      sid: 'dns',
      title: _('DNS'),
      hint: _('Split: local domains direct, foreign over DoH in the tunnel'),
      brief: _('Split: local domains direct, foreign over DoH'),
      rows: [
        {
          opt: 'mode',
          kind: 'select',
          def: 'split',
          label: _('DNS mode'),
          width: '190px',
          layout: 'pick',
          options: [
            { value: 'split', label: _('Split (recommended)') },
            { value: 'doh', label: _('All over DoH') },
          ],
        },
        {
          opt: 'direct_dns',
          kind: 'text',
          def: '77.88.8.8',
          label: _('Direct DNS'),
          hint: _('Resolver for local-region domains'),
          mono: true,
          layout: 'wide',
        },
        {
          opt: 'direct_dns_backup',
          kind: 'text',
          def: '',
          label: _('Direct DNS backup'),
          hint: _(
            'Optional IPv4 resolver (UDP port 53) for direct DNS queries if the primary returns no IP address. Unlike Backup DoH, it does not use the VPN. Leave blank to keep the existing DNS behavior.',
          ),
          mono: true,
          layout: 'wide',
        },
        {
          opt: 'doh_url',
          kind: 'text',
          def: 'https://1.1.1.1/dns-query',
          label: _('DoH URL'),
          hint: _('Everything routed through the VPN resolves here'),
          brief: _('Everything via the VPN resolves here'),
          mono: true,
          layout: 'wide',
          validate: function (get) {
            if (get('doh_backup') !== '1') return null;

            return validMainDoh(get('doh_url') || this.def) ? null : backupUrlError();
          },
        },
        {
          opt: 'doh_backup',
          kind: 'flag',
          def: '0',
          label: _('Backup DoH'),
          hint: _('Try Google Public DNS through the VPN when the main DoH returns no IP address'),
        },
      ],
    },
    {
      sid: 'anti_dpi',
      title: _('Anti-DPI'),
      hint: _('How the tunnel disguises itself'),
      rows: [
        {
          opt: 'default_fingerprint',
          kind: 'select',
          def: 'chrome',
          label: _('TLS fingerprint'),
          hint: _('Mimic a real browser (uTLS)'),
          width: '120px',
          layout: 'pick',
          options: opts(['chrome', 'firefox', 'safari', 'edge', 'random']),
        },
        {
          opt: 'xhttp_padding',
          kind: 'flag',
          def: '0',
          label: _('XHTTP padding'),
          hint: _('Random padding hides traffic size patterns'),
        },
      ],
    },
  ],
});
