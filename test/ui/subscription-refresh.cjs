'use strict';
/* global window, document, Node, E */
// Synthetic data with the production Dashboard, selector and server list.
// NODE_PATH=$(npm root -g) node test/ui/subscription-refresh.cjs
const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');

async function fixture() {
  window._ = (s) => s;
  String.prototype.format = function (...args) {
    return this.replace(/%[ds]/g, () => args.shift());
  };
  window.E = (tag, attrs, children) => {
    const node = document.createElement(tag);

    Object.entries(attrs || {}).forEach(([key, value]) => {
      if (typeof value === 'function') node.addEventListener(key, value);
      else if (value != null) node.setAttribute(key, value);
    });
    [children || []].flat(2).forEach((child) => node.append(child instanceof Node ? child : String(child)));

    return node;
  };
  window.L = { hasViewPermission: () => true, url: () => '#' };
  const servers = ['a', 'b'].map((sub) => ({
    id: sub + '/node',
    sub,
    tag: sub === 'a' ? 'xConnect node' : 'VPNON node',
    server_ref: { source: 'subscription', sub, tag: 'node' },
    protocol: 'vless',
  }));
  const status = (sub) => ({
    enabled: true,
    running: true,
    active_sub: sub,
    server: servers.find((s) => s.sub === sub).tag,
    server_id: sub + '/node',
    server_ref: servers.find((s) => s.sub === sub).server_ref,
    subscriptions: [
      { id: 'a', name: 'xConnect', alive: true },
      { id: 'b', name: 'VPNON', alive: true },
    ],
  });
  let current = status('a');

  window.setActive = (sub) => {
    current = status(sub);
    servers.find((s) => s.sub === sub).latency_ms = 42;
  };
  window.serverReads = 0;
  const api = {
    status: async () => current,
    serversList: async () => {
      window.serverReads++;

      return { servers: structuredClone(servers) };
    },
    routingGet: async () => ({}),
    geoStatus: async () => ({}),
    subscriptionSelect: (sub) =>
      new Promise((resolve, reject) => {
        window.setActive(sub);
        window.finishSwitch = (lost) => (lost ? reject(new Error('response lost')) : resolve({ ok: true }));
      }),
  };
  const cache = {
    baseclass: { extend: (p) => p },
    view: { extend: (p) => p },
    uci: {},
    poll: { add: (fn) => (window.pollStatus = fn) },
    dom: { content: (node, children) => node.replaceChildren(...[children].flat()) },
    ui: { addNotification: (_, node) => document.body.append(node) },
    'view.monkey-business.api': api,
    'view.monkey-business.store': {},
    'view.monkey-business.kit.tabs': { render: () => E('nav') },
    'view.monkey-business.kit.viewbar': {},
    'view.monkey-business.dash.routing': { render: () => ({ node: E('div'), update() {} }) },
    'view.monkey-business.dash.components': { render: () => ({ node: E('div'), geo() {}, hysteria() {} }) },
    'view.monkey-business.dash.geosheet': {},
  };

  async function load(name) {
    if (cache[name]) return cache[name];
    const source = await (await fetch('/' + name.replaceAll('.', '/') + '.js')).text();
    const matches = [...source.matchAll(/^\s*'require\s+([\w.-]+)(?:\s+as\s+(\w+))?';/gm)];
    const args = await Promise.all(matches.map((m) => load(m[1])));

    cache[name] = new Function(...matches.map((m) => m[2] || m[1]), source)(...args);

    return cache[name];
  }
  const dashboard = await load('view.monkey-business.dashboard');

  const content = E('main');
  const result = E('pre', { id: 'result' });
  const reset = () => {
    current = status('a');
    content.replaceChildren(dashboard.render([current, { servers: structuredClone(servers) }, null, {}, {}, {}]));
  };
  const check = (condition, message) => {
    if (!condition) throw new Error(message);
    result.textContent += 'PASS ' + message + '\n';
  };
  const settle = async () => {
    for (let i = 0; i < 30; i++) await Promise.resolve();
  };
  const tests = E(
    'button',
    {
      click: async () => {
        result.textContent = '';
        delete result.dataset.passed;
        try {
          reset();
          const select = document.querySelector('#mb-dash-sub');

          select.focus();
          window.setActive('b');
          await window.pollStatus();
          check(select.value === 'b', 'focused selector follows applied status');
          check(
            content.querySelector('[role="list"]').textContent.includes('VPNON node'),
            'list follows new subscription',
          );
          check(window.serverReads > 0, 'changed runtime refreshes server data');
          const reserve = content.querySelector('[role="radio"][data-value="a"]');

          reserve.click();
          await window.pollStatus();
          check(
            content.querySelector('[role="list"]').textContent.includes('xConnect node'),
            'ordinary poll keeps browsing group',
          );
          for (const lost of [false, true]) {
            reset();
            const selector = document.querySelector('#mb-dash-sub');

            selector.focus();
            selector.value = 'b';
            selector.dispatchEvent(new Event('change'));
            if (lost) await window.pollStatus();
            window.finishSwitch(lost);
            await settle();
            check(
              selector.value === 'b' && !selector.disabled,
              'selector reconciles after ' + (lost ? 'lost' : 'successful') + ' response',
            );
            check(
              content.querySelector('[role="list"]').textContent.includes('VPNON node'),
              'list reconciles after ' + (lost ? 'lost' : 'successful') + ' response',
            );
            check(
              content.querySelector('.mb-dash-line').textContent.includes('VPNON node'),
              'status shows applied server',
            );
          }
          result.dataset.passed = 'true';
        } catch (error) {
          result.textContent += 'FAIL ' + error.message;
          result.dataset.passed = 'false';
        }
      },
    },
    ['Run regression'],
  );

  document.body.append(tests, result, content);
  reset();
  document.documentElement.dataset.ready = 'true';
}

async function run() {
  const root = path.resolve(__dirname, '../../luci/htdocs/luci-static/resources');
  const server = http.createServer((req, res) => {
    if (req.url === '/') {
      res.setHeader('Content-Type', 'text/html');
      res.end('<!doctype html><body><script>(' + fixture.toString() + ')()</script>');

      return;
    }
    if (!/^\/view\/monkey-business\/[\w/-]+\.js$/.test(req.url)) {
      res.writeHead(404).end();

      return;
    }
    res.setHeader('Content-Type', 'application/javascript');
    res.end(fs.readFileSync(path.join(root, req.url)));
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const url = 'http://127.0.0.1:' + server.address().port;

  if (process.argv.includes('--serve')) {
    console.log(url);
    setTimeout(() => server.close(), 120000);

    return;
  }
  let browser;

  try {
    const { chromium, webkit } = require(process.env.MB_PLAYWRIGHT_MODULE || 'playwright');

    for (const engine of [chromium, webkit]) {
      browser = await engine.launch();
      const page = await browser.newPage();

      page.setDefaultTimeout(5000);

      page.on('pageerror', (error) => console.error(error));
      for (const width of [1280, 390]) {
        await page.setViewportSize({ width, height: 900 });
        await page.goto(url);
        await page.waitForSelector('html[data-ready="true"]');
        await page.getByRole('button', { name: 'Run regression', exact: true }).click();
        await page.waitForSelector('#result[data-passed]');
        assert.equal(
          await page.locator('#result').getAttribute('data-passed'),
          'true',
          await page.locator('#result').innerText(),
        );
        console.log('PASS focused status, group refresh, switch and lost response: ' + engine.name() + ' ' + width);
      }
      await browser.close();
      browser = null;
    }
  } finally {
    if (browser) await browser.close();
    await new Promise((resolve) => server.close(resolve));
  }
}

run().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
