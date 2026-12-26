'use strict';
/* global window, document */
// Run against components.html with Playwright (or playwright-core + MB_CHROMIUM).
const assert = require('node:assert/strict');
const { chromium } = require(process.env.MB_PLAYWRIGHT_MODULE || 'playwright');
const base = process.env.MB_UI_URL || 'http://127.0.0.1:18765/test/ui/components.html';

async function verifyCorporateEditor(page, routing) {
  await routing.getByRole('button', { name: 'Add', exact: true }).click();
  const editor = page.getByRole('dialog', { name: 'Corporate tunnel' });
  const mode = editor.getByRole('combobox', { name: 'Routing mode' });
  const udp = editor.getByRole('checkbox', { name: 'Tunnel requires UDP' });
  const address = editor.getByRole('textbox', { name: 'Gateway address' });
  const name = editor.getByRole('textbox', { name: 'Name', exact: true });
  const port = editor.getByRole('textbox', { name: 'Port (optional)' });
  const done = editor.getByRole('button', { name: 'Done' });
  const save = routing.getByRole('button', { name: 'Save & Apply', exact: true });
  const readFixture = () =>
    page.evaluate(() => {
      const { validations, applies, applied } = window.fixtureRouting;

      return { validations, applies, applied };
    });

  assert.equal(await mode.inputValue(), '');
  assert.equal(await udp.isVisible(), false);
  await done.click();
  assert.equal(await mode.getAttribute('aria-invalid'), 'true');
  assert.equal(await mode.evaluate((el) => el === document.activeElement), true);
  assert.equal((await readFixture()).validations.length, 0);

  await mode.selectOption('1');
  assert.equal(await udp.isChecked(), true);
  await mode.selectOption('0');
  assert.equal(await udp.isVisible(), false);
  await name.fill('  Office gateway  ');
  await port.fill('03389');
  for (const [input, message, fieldError] of [
    ['https://vpn.example.test', 'Enter a public IPv4 address or a full DNS hostname.', true],
    ['missing.example.test', 'The router’s DNS resolver could not find this hostname.', true],
    ['lost.example.test', 'Could not validate routing. Try again.', false],
    ['bad-response.example.test', 'Could not validate routing. Try again.', false],
  ]) {
    await address.fill(input);
    await done.click();
    const error = editor.getByText(message, { exact: true });

    await error.waitFor({ timeout: 5000 });
    assert.equal(await error.getAttribute('id'), fieldError ? await address.getAttribute('aria-describedby') : null);
    if (fieldError) {
      assert.equal(await address.getAttribute('aria-invalid'), 'true');
      assert.equal(await address.evaluate((el) => el === document.activeElement), true);
    }
    assert.equal(await address.inputValue(), input);
    assert.equal(await name.inputValue(), '  Office gateway  ');
    assert.equal(await port.inputValue(), '03389');
    assert.equal(await mode.inputValue(), '0');
    assert.equal(await save.isDisabled(), true);
  }

  await page.evaluate(() => {
    window.fixtureRouting.holdValidation = true;
  });
  await address.fill('  RDP.Example.Test.  ');
  await done.click();
  await page.waitForFunction(() => !!window.fixtureRouting.releaseValidation);
  assert.equal(await done.isDisabled(), true);
  await done.dispatchEvent('click');
  await page.keyboard.press('Escape');
  assert.equal(await editor.isVisible(), true);
  let calls = await readFixture();

  assert.equal(calls.validations.length, 5);
  assert.equal(calls.applies.length, 0);
  assert.equal(calls.applied.corporate_rules.length, 1);
  const { id, candidate } = calls.validations.at(-1);

  assert.equal(candidate.corporate_rules.at(-1).id, id);
  assert.equal(candidate.corporate_rules.at(-1).address, '  RDP.Example.Test.  ');
  await page.evaluate(() => window.fixtureRouting.releaseValidation());
  await editor.waitFor({ state: 'detached' });
  const row = routing.locator('.mb-corporate-row').filter({ hasText: 'Office gateway' });

  await row.getByText('rdp.example.test:3389', { exact: true }).waitFor();
  await row.getByText('Direct, bypass VPN', { exact: true }).waitFor();
  await row.getByText('Not applied', { exact: true }).waitFor();
  assert.equal((await readFixture()).applies.length, 0);

  await page.evaluate(() => {
    window.fixtureRouting.applyDnsFailure = true;
  });
  await save.click();
  await routing.getByText('Not applied: Office gateway: The router’s DNS lookup timed out.', { exact: true }).waitFor();
  assert.equal((await readFixture()).applied.corporate_rules.length, 1);
  assert.equal(await save.isEnabled(), true);
  assert.equal(await row.isVisible(), true);

  await page.evaluate(() => {
    window.fixtureRouting.applyDnsFailure = false;
  });
  await save.click();
  await row.getByText('DNS: resolved', { exact: true }).waitFor();
  await row.getByText('Overlaps another rule on a gateway IP and port.', { exact: true }).waitFor();
  assert.equal(await save.isDisabled(), true);
  calls = await readFixture();
  assert.equal(calls.applies.length, 2);
  assert.deepEqual(calls.applies[1].candidate, calls.applies[0].candidate);
  assert.deepEqual(calls.applied.corporate_rules.at(-1), {
    id,
    name: 'Office gateway',
    address: 'rdp.example.test',
    port: '3389',
    enabled: 0,
    requires_udp: 1,
  });
}

async function run() {
  const browser = await chromium.launch({ executablePath: process.env.MB_CHROMIUM });

  try {
    const page = await browser.newPage();

    for (const width of [1280, 390]) {
      await page.setViewportSize({ width, height: 1000 });
      await page.goto(base + '?disabled-corporate');
      await page.waitForSelector('html[data-ready="true"]');
      const routing = page.getByRole('region', { name: 'Routing', exact: true });

      assert.equal(await routing.getByRole('checkbox').isChecked(), false);
      for (const mode of ['global', 'gfwlist', 'bypass-local']) {
        await page.locator('#mb-dash-mode').selectOption(mode);
        assert.equal(await page.locator('#mb-dash-region').isEnabled(), true);
        await routing.getByRole('button', { name: 'Custom rules', exact: true }).click();
        if (width < 600) await page.getByRole('tab', { name: /Direct/ }).click();
        assert.equal(await page.getByRole('textbox', { name: 'Direct', exact: true }).isEditable(), true);
        if (width < 600) await page.getByRole('tab', { name: /Via VPN/ }).click();
        assert.equal(await page.getByRole('textbox', { name: 'Via VPN', exact: true }).isEditable(), true);
        await page.getByRole('button', { name: 'Cancel', exact: true }).click();
      }
      await routing.getByRole('button', { name: 'Edit', exact: true }).click();
      const editor = page.getByRole('dialog');

      assert.equal(await editor.getByRole('combobox', { name: 'Routing mode' }).inputValue(), '0');
      assert.equal(await editor.getByRole('checkbox', { name: 'Tunnel requires UDP' }).isVisible(), false);
      await page.keyboard.press('Escape');
      await page.locator('#mb-dash-mode').selectOption('gfwlist');
      assert.equal(await routing.getByRole('button', { name: 'Save & Apply', exact: true }).isEnabled(), true);
      assert.equal(await routing.getByRole('button', { name: 'Discard changes', exact: true }).isEnabled(), true);
      await routing.getByRole('button', { name: 'Discard changes', exact: true }).click();
      await verifyCorporateEditor(page, routing);
      console.log('PASS writer access and corporate validation / Save & Apply boundary, width=' + width);
    }
    await page.goto(base + '?readonly');
    await page.waitForSelector('html[data-ready="true"]');
    const routing = page.getByRole('region', { name: 'Routing', exact: true });

    for (const control of await routing.locator('select, button, input').all()) {
      assert.equal(await control.isDisabled(), true);
    }
    console.log('PASS reader controls remain disabled');
  } finally {
    await browser.close();
  }
}

run().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
