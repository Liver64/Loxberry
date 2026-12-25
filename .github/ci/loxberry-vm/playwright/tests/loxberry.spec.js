const { test, expect } = require('@playwright/test');

async function screenshot(page, testInfo, name) {
  const file = testInfo.outputPath(`${name}.png`);
  await page.screenshot({ path: file, fullPage: true, animations: 'disabled' });
  await testInfo.attach(name, { path: file, contentType: 'image/png' });
}

async function dismissFirstBoot(page, testInfo, name) {
  const dialog = page.locator('#popupFirstBoot');
  if (await dialog.count()) {
    await expect(dialog).toBeVisible();
    if (name) await screenshot(page, testInfo, name);
    // The setup assistant is an HTML dialog. Test it non-destructively; do
    // not replace the fresh VM's passwords or submit the setup form.
    await page.keyboard.press('Escape');
    await expect(dialog).not.toBeVisible();
  }
}

async function switchTheme(page, theme) {
  const response = page.waitForResponse((response) => {
    const request = response.request();
    return new URL(response.url()).pathname === '/admin/system/ajax/ajax-config-handler.cgi'
      && request.method() === 'POST'
      && (request.postData() || '').includes('action=changetheme');
  });
  await page.locator('#themeselector').selectOption(theme);
  expect((await response).ok(), 'Theme change CGI must succeed').toBeTruthy();
  // Wait for the real re-render after the CGI callback, not just the input value.
  await expect(page.locator('body')).toHaveClass(new RegExp(`(?:^|\\s)theme-${theme}(?:\\s|$)`));
  await expect(page.locator('#themeselector')).toHaveValue(theme);
}

test('admin access requires valid credentials', async ({ playwright, baseURL, httpCredentials }) => {
  // Playwright Test merges configured context options into new API contexts.
  // An explicit undefined is essential: omitting httpCredentials inherits the
  // fresh VM's valid login and turns the anonymous request into an authenticated one.
  const cases = [
    { label: 'No credentials', credentials: undefined, status: 401 },
    { label: 'Invalid credentials', credentials: { username: 'loxberry', password: 'ci-invalid-password', origin: baseURL }, status: 401 },
    { label: 'Valid test credentials', credentials: httpCredentials, status: 200 },
  ];
  for (const { label, credentials, status } of cases) {
    await test.step(label, async () => {
      const client = await playwright.request.newContext({
        baseURL,
        httpCredentials: credentials,
        extraHTTPHeaders: {},
        storageState: { cookies: [], origins: [] },
      });
      try {
        const response = await client.get('/admin/system/index.cgi', { maxRedirects: 0 });
        expect(response.status(), label).toBe(status);
        if (status === 401) expect(response.headers()['www-authenticate']).toMatch(/Basic/i);
        else expect(await response.text()).toMatch(/LoxBerry/i);
      } finally {
        await client.dispose();
      }
    });
  }
});

test('real web UI: first boot, navigation, settings and theme persistence', async ({ page, baseURL }, testInfo) => {
  const browserErrors = [];
  const consoleMessages = [];
  const origin = new URL(baseURL).origin;
  page.on('pageerror', (error) => browserErrors.push(`JS: ${error.message}`));
  page.on('response', (response) => {
    if (new URL(response.url()).origin === origin && response.status() >= 500) {
      browserErrors.push(`HTTP ${response.status()}: ${response.url()}`);
    }
  });
  page.on('console', (message) => {
    if (['error', 'warning'].includes(message.type())) consoleMessages.push(`${message.type()}: ${message.text()}`);
  });
  try {
    await test.step('Open the real LoxBerry and inspect first boot', async () => {
      await page.goto('/', { waitUntil: 'domcontentloaded' });
      await expect(page).toHaveURL(/\/admin\/system\/index\.cgi(?:\?.*)?$/);
      await expect(page).toHaveTitle(/LoxBerry/i);
      await expect(page.locator('.lb-header-title')).toBeVisible();
      await dismissFirstBoot(page, testInfo, '01-first-boot');
      await expect(page.locator('.widget-actions a[href="/admin/system/plugininstall.cgi"]')).toBeVisible();
      await screenshot(page, testInfo, '02-plugins-overview');
    });

    await test.step('Navigate using the desktop or mobile controls', async () => {
      if (testInfo.project.name === 'mobile-chromium') {
        const settings = page.locator('#lb-tab-bar button[onclick="toggleTabPopup(\'settings\')"]');
        await expect(settings).toBeVisible();
        await settings.click();
        const popup = page.locator('#lb-tab-popup-settings');
        await expect(popup).toHaveClass(/\bopen\b/);
        await screenshot(page, testInfo, '03-mobile-settings-menu');
        await popup.locator('a[href="/admin/system/myloxberry.cgi"]').click();
      } else {
        await page.locator('.lb-header-left a[href="/admin/system/index.cgi?form=system"]').click();
        await expect(page).toHaveURL(/\/admin\/system\/index\.cgi\?form=system$/);
        await dismissFirstBoot(page, testInfo);
        await expect(page.locator('#systemwidgets')).toBeVisible();
        await screenshot(page, testInfo, '03-system-overview');
        await page.locator('#systemwidgets a[href="/admin/system/myloxberry.cgi"]').first().click();
      }
      await expect(page).toHaveURL(/\/admin\/system\/myloxberry\.cgi(?:\?.*)?$/);
      await expect(page).toHaveTitle(/LoxBerry/i);
      await expect(page.locator('#main_form')).toBeVisible();
      for (const selector of ['#languageselector', '#countryselector', '#lbfriendlyname', '#themeselector']) {
        await expect(page.locator(selector)).toBeVisible();
      }
      await screenshot(page, testInfo, '04-my-loxberry-settings');
    });

    await test.step('Switch Core theme, verify reload and restore test theme', async () => {
      const selector = page.locator('#themeselector');
      // A prior failed test could leave a theme selected in this shared VM.
      if (await selector.inputValue() === 'clean-admin') await switchTheme(page, 'soft-rounded');
      await switchTheme(page, 'clean-admin');
      await screenshot(page, testInfo, '05-clean-admin-theme');
      await page.reload();
      await expect(page.locator('body')).toHaveClass(/\btheme-clean-admin\b/);
      await expect(page.locator('#themeselector')).toHaveValue('clean-admin');
      await switchTheme(page, 'soft-rounded');
      await screenshot(page, testInfo, '06-soft-rounded-theme');
    });

    expect(browserErrors, 'Uncaught JavaScript exceptions and same-origin HTTP 5xx').toEqual([]);
  } finally {
    await testInfo.attach('browser-diagnostics', {
      body: JSON.stringify({ browserErrors, consoleMessages }, null, 2),
      contentType: 'application/json',
    });
  }
});
