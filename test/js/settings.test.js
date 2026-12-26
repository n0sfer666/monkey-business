'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { load } = require('./luci');

const schema = load('view.monkey-business.model.settings');
const datatype = load('view.monkey-business.model.datatype');
const rows = schema.sections.flatMap((s) => s.rows.map((r) => ({ sid: s.sid, ...r })));

test('sections match the UCI sections in order', () => {
  assert.deepStrictEqual(
    schema.sections.map((s) => s.sid),
    ['global', 'dns', 'anti_dpi'],
  );
});

test('options are unique within a section', () => {
  const keys = rows.map((r) => `${r.sid}.${r.opt}`);

  assert.strictEqual(new Set(keys).size, keys.length);
});

test('flags default to explicit 0 or 1', () => {
  for (const r of rows.filter((r) => r.kind === 'flag')) assert.ok(['0', '1'].includes(r.def), r.opt);
});

test('safety flags default to on', () => {
  const def = (opt) => rows.find((r) => r.opt === opt).def;

  assert.strictEqual(def('kill_switch'), '1');
  assert.strictEqual(def('ipv6_block'), '1');
});

test('select defaults are among the options', () => {
  for (const r of rows.filter((r) => r.kind === 'select'))
    assert.ok(
      r.options.some((o) => o.value === r.def),
      r.opt,
    );
});

test('checks exist and accept the default', () => {
  for (const r of rows.filter((r) => r.check)) {
    assert.strictEqual(typeof datatype[r.check], 'function', r.check);
    assert.strictEqual(datatype[r.check](r.def), null, r.opt);
  }
});

test('every row has a known kind and a label', () => {
  for (const r of rows) {
    assert.ok(['flag', 'select', 'text'].includes(r.kind), r.opt);
    assert.ok(r.label, r.opt);
  }
});

test('Backup DoH is opt-in and validates the main URL only while enabled', () => {
  const backup = rows.find((r) => r.sid === 'dns' && r.opt === 'doh_backup');
  const main = rows.find((r) => r.sid === 'dns' && r.opt === 'doh_url');
  const validate = (url, flag) => main.validate((opt) => ({ doh_backup: flag, doh_url: url })[opt]);

  assert.strictEqual(backup.kind, 'flag');
  assert.strictEqual(backup.def, '0');
  assert.strictEqual(validate(null, '1'), null, 'missing main uses the existing default');

  for (const url of [
    'localhost',
    'http://resolver.example/dns-query',
    'https+local://resolver.example/dns-query',
    'https:///dns-query',
    'https://resolver..example/dns-query',
    'https://resolver.example:65536/dns-query',
    'https://user@resolver.example/dns-query',
    'https://resolver.example/%ZZ',
    'https://DNS.Google.:443/dns-query',
    'https://8.8.8.8./dns-query',
    'https://8.8.4.4/dns-query',
    'https://0x8080808/dns-query',
    'https://[::ffff:8.8.8.8]/dns-query',
    'https://[2001:4860:4860:0:0:0:0:8844]/dns-query',
  ]) {
    assert.strictEqual(validate(url, '1'), schema.backupUrlError(), url);
    assert.strictEqual(validate(url, '0'), null, url);
    assert.strictEqual(validate(url, null), null, url);
  }
  for (const url of [
    'https://resolver.example:8443/dns-query?opaque=%20',
    'https://1.1.1.1/dns-query',
    'https://[2001:db8::1]/dns-query',
  ])
    assert.strictEqual(validate(url, '1'), null, url);
});

const settingsSource = readFileSync(
  join(__dirname, '../../luci/htdocs/luci-static/resources/view/monkey-business/settings.js'),
  'utf8',
);

const sectionsSource = readFileSync(
  join(__dirname, '../../luci/htdocs/luci-static/resources/view/monkey-business/set/sections.js'),
  'utf8',
);

function settingsFlow(preflight, dns = { doh_backup: '1', doh_url: 'https://resolver.example/dns-query' }) {
  const events = [];
  let saved = { ...dns };
  const sections = { dns, global: {} };
  const deps = {
    _: (s) => s,
    view: { extend: (proto) => proto },
    api: {
      dnsValidate: async (...args) => {
        events.push(['preflight', ...args]);

        return preflight();
      },
      configApply: async () => {
        events.push(['runtime']);

        return { ok: true };
      },
    },
    store: {
      get: (section, option) => sections[section][option],
      set: (section, option, value) => {
        sections[section][option] = value;
      },
      save: async () => {
        saved = { ...dns };
        events.push(['stage']);
      },
      apply: async () => {
        saved = { ...dns };
        events.push(['commit']);
      },
    },
    style: { MOBILE: '', add() {} },
    notice: { show: (text, level) => events.push([level, text]) },
    schema,
  };
  const page = new Function(...Object.keys(deps), settingsSource)(...Object.values(deps));

  page.draw = () => {};

  return { page, events, dns, store: deps.store, saved: () => saved };
}

test('Settings will not stage or commit DNS settings without affirmative preflight', async () => {
  const unknown = 'Could not validate DNS settings. Try again.';

  for (const [preflight, message] of [
    [() => ({ error: 'doh_backup_xray_unsupported' }), 'Backup DoH requires Xray 26.10.31 or newer.'],
    [() => ({ error: 'invalid_doh_backup_url' }), schema.backupUrlError()],
    [() => ({}), unknown],
    [() => ({ ok: true, error: 'unexpected' }), unknown],
    [() => Promise.reject(new Error('unavailable')), unknown],
  ]) {
    for (const action of ['doSave', 'doApply']) {
      const { page, events, dns } = settingsFlow(preflight);

      await page[action]();
      assert.deepStrictEqual(events, [
        ['preflight', dns.doh_backup, dns.doh_url, '', '', '12345'],
        ['warning', message],
      ]);
    }
  }
});

test('Settings revalidates staged opt-in before committing', async () => {
  let result = { ok: true };
  const { page, events, dns } = settingsFlow(() => result);

  await page.doSave();
  result = { error: 'doh_backup_xray_unsupported' };
  await page.doApply();
  assert.deepStrictEqual(events, [
    ['preflight', dns.doh_backup, dns.doh_url, '', '', '12345'],
    ['stage'],
    ['preflight', dns.doh_backup, dns.doh_url, '', '', '12345'],
    ['warning', 'Backup DoH requires Xray 26.10.31 or newer.'],
  ]);
});

test('Settings preflights both staging and committing the effective values, including a missing flag', async () => {
  const { page, events } = settingsFlow(() => ({ ok: true }), { doh_url: 'localhost' });

  await page.doSave();
  await page.doApply();
  assert.deepStrictEqual(events, [
    ['preflight', '', 'localhost', '', '', '12345'],
    ['stage'],
    ['preflight', '', 'localhost', '', '', '12345'],
    ['commit'],
    ['runtime'],
    ['info', 'Configuration applied.'],
  ]);
});

test('Settings never stages or commits a DNS draft changed during the preflight', async () => {
  for (const action of ['doSave', 'doApply']) {
    for (const [opt, value] of [
      ['doh_url', 'https://dns.google/dns-query'],
      ['direct_dns', '192.168.10.53'],
      ['direct_dns_backup', '192.168.10.54'],
    ]) {
      let resolve;
      const pending = new Promise((done) => {
        resolve = done;
      });
      const { page, events, dns } = settingsFlow(() => pending);
      const actionResult = page[action]();

      dns[opt] = value;
      resolve({ ok: true });
      await actionResult;
      assert.deepStrictEqual(events, [
        ['preflight', '1', 'https://resolver.example/dns-query', '', '', '12345'],
        ['warning', 'Could not validate DNS settings. Try again.'],
      ]);
    }
  }
});

test('Direct DNS backup starts blank and saves or clears the value entered in the settings control', async () => {
  const flow = settingsFlow(() => ({ ok: true }), {
    doh_backup: '0',
    doh_url: 'https://resolver.example:8443/dns-query',
    direct_dns: '192.168.10.53',
  });
  const controls = {};
  const deps = {
    baseclass: { extend: (proto) => proto },
    E() {},
    store: {
      ...flow.store,
      get: (section, option) => (section === 'dns' ? flow.store.get(section, option) : undefined),
    },
    style: { MOBILE: '', add() {} },
    schema,
    datatype,
    field: {
      text: (opts) => opts,
      select() {},
      check() {},
      hint: (hint) => hint,
      error() {},
      row: (opts) => {
        controls[opts.id] = opts.control;

        return opts;
      },
    },
  };
  const sections = new Function(...Object.keys(deps), sectionsSource)(...Object.values(deps));

  sections.render({}, () => {}, false);
  const control = controls['mb-dns-direct_dns_backup'];

  assert.strictEqual(control.value, '');
  assert.strictEqual(control.placeholder, '');
  control.onInput(' 192.168.10.54 ');
  await flow.page.doSave();
  assert.strictEqual(flow.saved().direct_dns_backup, '192.168.10.54');
  control.onInput('');
  await flow.page.doApply();
  assert.strictEqual(flow.saved().direct_dns_backup, '');
  assert.deepStrictEqual(flow.events, [
    ['preflight', '0', 'https://resolver.example:8443/dns-query', '192.168.10.53', '192.168.10.54', '12345'],
    ['stage'],
    ['preflight', '0', 'https://resolver.example:8443/dns-query', '192.168.10.53', '', '12345'],
    ['commit'],
    ['runtime'],
    ['info', 'Configuration applied.'],
  ]);
});

test('Direct DNS backup errors reject both Save and Apply before mutating saved settings', async () => {
  for (const [error, message] of [
    [
      'invalid_direct_dns_backup',
      'Direct DNS and its backup must be different IPv4 resolver addresses, neither belonging to this router.',
    ],
    ['direct_dns_backup_xray_unsupported', 'Direct DNS backup requires Xray 26.10.31 or newer.'],
    ['invalid_direct_dns_backup_doh_url', 'Direct DNS backup requires a valid HTTPS DoH URL.'],
    ['direct_dns_port_conflict', 'A port required by Direct DNS backup is already in use.'],
  ]) {
    for (const action of ['doSave', 'doApply']) {
      const flow = settingsFlow(() => ({ error }), { doh_backup: '0', direct_dns: '192.168.10.53' });

      flow.store.set('dns', 'direct_dns_backup', '192.168.10.54');
      flow.store.set('global', 'tproxy_port', '5301');

      await flow.page[action]();
      assert.deepStrictEqual(flow.saved(), { doh_backup: '0', direct_dns: '192.168.10.53' });
      assert.deepStrictEqual(flow.events, [
        ['preflight', '0', '', '192.168.10.53', '192.168.10.54', '5301'],
        ['warning', message],
      ]);
    }
  }
});
