import { test as setup, expect } from '@playwright/test';
import { AUTH_FILE } from './playwright.config.mjs';

// Same password as tests/visual/seed.rb (a throwaway test value, not a secret).
const ADMIN_PASSWORD = 'visual-test-admin';

setup('log in as admin', async ({ page }) => {
  await page.goto('/login');
  await page.fill('#username', 'admin');
  await page.fill('#password', ADMIN_PASSWORD);
  await Promise.all([page.waitForURL((url) => !url.pathname.startsWith('/login')), page.click('#login-submit')]);
  await expect(page.locator('#loggedas')).toBeAttached();
  await page.context().storageState({ path: AUTH_FILE });
});
