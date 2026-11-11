'use strict';
// Actual production components; only LuCI transport and fixture data are replaced.
// LuCI E() sets attributes, including boolean false. Never assign DOM properties here.
window._ = function (value) {
  return value;
};
window.E = function (tag, attrs, children) {
  var element = document.createElement(tag);

  Object.entries(attrs || {}).forEach(function (entry) {
    if (typeof entry[1] === 'function') element.addEventListener(entry[0], entry[1]);
    else if (entry[1] != null) element.setAttribute(entry[0], entry[1]);
  });
  (children || []).flat().forEach(function (child) {
    element.append(child instanceof Node ? child : document.createTextNode(child == null ? '' : String(child)));
  });

  return element;
};
String.prototype.format = function () {
  var args = Array.from(arguments);

  return this.replace(/%[ds]/g, function () {
    return args.shift();
  });
};
document.body.style.background = 'var(--mb-bg)';
['Light', 'Dark'].forEach(function (theme) {
  document.querySelector('#fixture').append(
    window.E(
      'button',
      {
        click: function () {
          document.documentElement.dataset.darkmode = String(theme === 'Dark');
        },
      },
      [theme],
    ),
  );
});
var candidate = {
  mode: 'global',
  region: 'other',
  direct: '',
  proxy: '',
  corporate_rules: [
    {
      id: 'corp_fixture',
      name: '<script>synthetic literal</script>',
      address: '8.8.8.8',
      port: '443',
      enabled: 1,
      requires_udp: 1,
    },
  ],
};

if (new URLSearchParams(location.search).has('disabled-corporate')) {
  candidate.corporate_rules[0].enabled = 0;
  candidate.corporate_rules[0].requires_udp = 0;
}
var snapshot = {
  revision: 'synthetic-revision',
  enabled: true,
  candidate: candidate,
  effective_policy: { corp_fixture: { route: 'direct', reason: 'udp_down' } },
};
var api = {
  routingCheck: async function () {
    return { items: [] };
  },
  routingValidate: async function (value) {
    return {
      valid: value.corporate_rules.every(function (r) {
        return r.name && r.address;
      }),
      items: [{ field: 'address', code: 'public_ipv4_required' }],
    };
  },
  routingApply: async function () {
    return { error: 'synthetic_commit_failure' };
  },
  routingGet: async function () {
    return snapshot;
  },
};
var cache = {
  view: {
    extend: function (value) {
      return value;
    },
  },
  'view.monkey-business.store': {
    get: function () {
      return null;
    },
    dirty: function () {
      return false;
    },
    reset: async function () {},
    save: async function () {},
    apply: async function () {},
  },
  baseclass: {
    extend: function (value) {
      return value;
    },
  },
  dom: {
    content: function (node, children) {
      node.replaceChildren(...children);
    },
  },
  ui: {
    createHandlerFn: function (context, handler) {
      return handler.bind(context);
    },
    addNotification: function (_, node) {
      document.body.append(node);
    },
  },
  'view.monkey-business.api': api,
};

async function load(name) {
  if (cache[name]) return cache[name];
  var source = await (await fetch('/luci/htdocs/luci-static/resources/' + name.replaceAll('.', '/') + '.js')).text();
  var matches = Array.from(source.matchAll(/^\s*'require\s+([\w.-]+)(?:\s+as\s+(\w+))?';/gm));
  var args = await Promise.all(
    matches.map(function (m) {
      return load(m[1]);
    }),
  );

  cache[name] = new Function(
    ...matches.map(function (m) {
      return m[2] || m[1];
    }),
    source,
  )(...args);

  return cache[name];
}
window.L = {
  url: function () {
    return '#synthetic-navigation';
  },
  hasViewPermission: function () {
    return true;
  },
};
(async function () {
  if (new URLSearchParams(location.search).has('settings')) {
    var settings = await load('view.monkey-business.settings');

    window.fixtureSettings = settings;
    document.querySelector('#fixture').append(
      settings.render([
        null,
        {
          revision: 'synthetic-settings-revision',
          targets: [
            { url: 'https://www.gstatic.com/generate_204', expected_status: 204 },
            { url: 'https://cp.cloudflare.com/generate_204', expected_status: 204 },
          ],
        },
      ]),
    );
    document.documentElement.dataset.ready = 'true';

    return;
  }
  var routing = await load('view.monkey-business.dash.routing');
  var panel = routing.render({ snapshot: snapshot, readonly: new URLSearchParams(location.search).has('readonly') });

  document.querySelector('#fixture').append(panel.node);
  var ping = await load('view.monkey-business.srv.pingbar');

  ['available', 'degraded', 'probe_failed', 'checking', 'unknown', 'config_error', 'cancelled'].forEach(
    function (kind) {
      document
        .querySelector('#fixture')
        .append(
          window.E('p', {}, [
            ping.render({ kind: kind, ms: 187, successes: 1, attempts: 2, udp: { state: 'down' }, age: 67 }),
          ]),
        );
    },
  );
  var availability = await load('view.monkey-business.set.availability');

  api.availabilitySettingsApply = async function (revision, targets) {
    window.fixtureSavedTargets = { revision: revision, targets: targets };

    return { revision: 'next-synthetic-revision' };
  };
  document.querySelector('#fixture').append(
    availability.render({
      revision: 'synthetic-target-revision',
      targets: [
        { url: 'https://www.gstatic.com/generate_204', expected_status: 204 },
        { url: 'https://cp.cloudflare.com/generate_204', expected_status: 204 },
      ],
    }),
  );
  window.fixturePanel = panel;
  document.documentElement.dataset.ready = 'true';
})().catch(function (error) {
  document.body.append(error.stack);
});
