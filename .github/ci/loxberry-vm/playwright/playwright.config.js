const { defineConfig } = require('@playwright/test');
const path = require('node:path');

// The runner forwards this port exclusively on its loopback interface.
const results = path.resolve(process.env.PLAYWRIGHT_RESULTS_DIR || 'playwright-results');
const baseURL = process.env.LOXBERRY_TEST_URL || 'http://127.0.0.1:8080';
if (new URL(baseURL).origin !== 'http://127.0.0.1:8080') {
  throw new Error('Browser tests may only target the disposable CI VM.');
}

module.exports = defineConfig({
  testDir: './tests',
  timeout: 90000,
  expect: { timeout: 10000 },
  // Settings changes affect the one test guest, so never run them in parallel.
  workers: 1,
  fullyParallel: false,
  retries: 0,
  forbidOnly: !!process.env.CI,
  outputDir: path.join(results, 'test-artifacts'),
  reporter: [
    ['line'],
    ['html', { outputFolder: path.join(results, 'html-report'), open: 'never' }],
    ['junit', { outputFile: path.join(results, 'junit.xml') }],
  ],
  use: {
    baseURL,
    browserName: 'chromium',
    headless: true,
    // These are the documented initial credentials of a fresh LoxBerry VM.
    // Never use credentials from a real installation here.
    httpCredentials: { username: 'loxberry', password: 'loxberry', origin: baseURL },
    screenshot: 'only-on-failure',
    trace: 'retain-on-failure',
    locale: 'en-US',
    reducedMotion: 'reduce',
    navigationTimeout: 20000,
    actionTimeout: 15000,
  },
  projects: [
    { name: 'desktop-chromium', use: { viewport: { width: 1440, height: 900 }, deviceScaleFactor: 1 } },
    { name: 'mobile-chromium', use: { viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true, deviceScaleFactor: 1 } },
  ],
});
