'use strict';
/* global window, document, Node */
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');

async function fixture() {
  window._ = (s) => s;
  window.E = (tag, attrs, children) => {
    const element = document.createElement(tag);

    Object.entries(attrs || {}).forEach(([key, value]) => {
      if (typeof value === 'function') element.addEventListener(key, value);
      else if (value != null) element.setAttribute(key, value);
    });
    [children || []].flat(2).forEach((child) => element.append(child instanceof Node ? child : String(child)));

    return element;
  };
  let response = {};
  const cache = {
    baseclass: { extend: (p) => p },
    'view.monkey-business.api': {
      checkExit: async () => {
        if (response.rpc) throw new Error('synthetic-private-rpc-detail');

        return response;
      },
    },
  };

  async function load(name) {
    if (cache[name]) return cache[name];
    const source = await (await fetch('/' + name.replaceAll('.', '/') + '.js')).text();
    const matches = [...source.matchAll(/^\s*'require\s+([\w.-]+)(?:\s+as\s+(\w+))?';/gm)];
    const args = await Promise.all(matches.map((m) => load(m[1])));

    cache[name] = new Function(...matches.map((m) => m[2] || m[1]), source)(...args);

    return cache[name];
  }
  const exit = await load('view.monkey-business.dash.exitip');
  const component = exit.render();
  const result = window.E('pre', { id: 'result' });
  const run = window.E(
    'button',
    {
      click: async () => {
        result.textContent = '';
        delete result.dataset.passed;
        try {
          for (const sample of [
            { error: 'exit_probe_failed', reason: 'request_timeout', curl_code: 28 },
            { error: 'exit_probe_failed', reason: 'tls_failed', curl_code: 60 },
            { error: 'exit_probe_failed', reason: 'http_error', http_status: 429 },
            { error: 'exit_probe_failed', reason: 'http_error', http_status: 503 },
            { error: 'exit_probe_failed', reason: 'invalid_json' },
            { error: 'future_unknown_error' },
            { rpc: true },
            { ip: '203.0.113.1', country: 'Synthetic', code: 'ZZ' },
          ]) {
            response = sample;
            const check = component.querySelector('button');

            check.click();
            for (let i = 0; i < 30; i++) await Promise.resolve();
            const value = component.querySelector('.mb-dash-exitip');

            if (check.hasAttribute('aria-busy')) throw new Error('Check stayed busy');
            if (sample.ip) {
              if (value.textContent !== '203.0.113.1 · ZZ' || value.classList.contains('mb-dash-exitfailed'))
                throw new Error('Successful response did not replace the error');
            } else {
              if (!value.classList.contains('mb-dash-exitfailed') || !/[ .]/.test(value.textContent))
                throw new Error('Failure is not human-readable');
              if (!component.textContent.includes('does not by itself mean that the VPN is down'))
                throw new Error('Lookup error was not separated from VPN health');
            }
            if (component.textContent.includes('synthetic-private')) throw new Error('Raw RPC exception leaked');
            result.textContent +=
              'PASS ' + (sample.reason || sample.error || (sample.rpc ? 'RPC failure' : 'success after error')) + '\n';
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

  document.body.className = 'mb';
  document.body.style.maxWidth = '600px';
  document.body.append(run, result, component);
}

const root = path.resolve(__dirname, '../../luci/htdocs/luci-static/resources');
const server = http.createServer((req, res) => {
  if (req.url === '/') {
    res.setHeader('Content-Type', 'text/html; charset=utf-8');
    res.end(
      '<!doctype html><meta name="viewport" content="width=device-width,initial-scale=1"><body><script>(' +
        fixture.toString() +
        ')()</script>',
    );

    return;
  }
  if (!/^\/view\/monkey-business\/[\w/-]+\.js$/.test(req.url)) {
    res.writeHead(404).end();

    return;
  }
  res.setHeader('Content-Type', 'application/javascript; charset=utf-8');
  res.end(fs.readFileSync(path.join(root, req.url)));
});

server.listen(0, '127.0.0.1', () => console.log('http://127.0.0.1:' + server.address().port));
// The fixture never opens a production session; bound its own server lifetime.
setTimeout(() => server.close(), 120000);
