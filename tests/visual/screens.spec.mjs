import { test, expect } from '@playwright/test';

// The browser clock matches the server's fake clock (FAKE_NOW in compose.yaml).
const FAKE_NOW = new Date('2026-06-15T10:00:00+09:00');

// Main pages from docs/screenshots and docs/ACCEPTANCE.md. Each is captured at 375px (phone), 768px (tablet),
// 1024px (laptop) and 1280px (desktop); the ones marked dark are also captured in dark mode at 375px and 1280px
// (projects phone-dark / desktop-dark in playwright.config.mjs).
const SCREENS = [
  { name: 'dashboard', path: '/my/page' },
  { name: 'project-home', path: '/projects/demo' },
  { name: 'issues', path: '/projects/demo/issues', dark: true },
  { name: 'issue', path: '/issues/1', dark: true },
  { name: 'new-issue', path: '/projects/demo/issues/new' },
  { name: 'board', path: '/projects/demo/issues_panel', dark: true },
  { name: 'wiki', path: '/projects/demo/wiki' },
  { name: 'activity', path: '/projects/demo/activity' },
];

test.beforeEach(async ({ page }) => {
  await page.clock.install({ time: FAKE_NOW });
});

for (const screen of SCREENS) {
  test(screen.name, { tag: screen.dark ? ['@dark'] : [] }, async ({ page }) => {
    const errors = [];
    page.on('pageerror', (err) => errors.push(err.message));

    const response = await page.goto(screen.path);
    expect(response.status(), `${screen.path} should load`).toBe(200);
    await page.waitForLoadState('networkidle');
    await page.evaluate('document.fonts.ready');
    // The theme decorates the page from JS (some steps on a short timer); let those settle.
    await page.clock.runFor(4000);
    await page.waitForLoadState('networkidle');

    await expect(page).toHaveScreenshot(`${screen.name}.png`, { fullPage: true });
    expect(errors, 'no JavaScript errors on the page').toEqual([]);
  });
}
