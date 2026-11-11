'use strict';
// Run against components.html with Playwright (or playwright-core + MB_CHROMIUM).
const assert = require('node:assert/strict');
const { chromium } = require(process.env.MB_PLAYWRIGHT_MODULE || 'playwright');
const base = process.env.MB_UI_URL || 'http://127.0.0.1:18765/test/ui/components.html';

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

      for (const checkbox of await editor.getByRole('checkbox').all()) {
        assert.equal(await checkbox.isChecked(), false);
        assert.equal(await checkbox.isEnabled(), true);
      }
      await page.keyboard.press('Escape');
      await page.locator('#mb-dash-mode').selectOption('gfwlist');
      assert.equal(await routing.getByRole('button', { name: 'Save & Apply', exact: true }).isEnabled(), true);
      assert.equal(await routing.getByRole('button', { name: 'Discard changes', exact: true }).isEnabled(), true);
      await routing.getByRole('button', { name: 'Discard changes', exact: true }).click();
      console.log('PASS writer access in every mode and unchecked corporate flags, width=' + width);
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
