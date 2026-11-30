// Visual regression tests: screenshots of the main pages at phone, tablet, laptop and desktop widths (light), plus
// the screens tagged @dark in dark mode at phone and desktop widths, compared with the committed baselines
// in tests/visual/screenshots/. Run through tests/visual/run.sh (or CI) so that
// the browser, fonts and Redmine are the same every time.
import path from 'node:path';
import { defineConfig } from '@playwright/test';

export const AUTH_FILE = path.join(import.meta.dirname, '../../test-results/.auth/admin.json');

export default defineConfig({
  testDir: '.',
  outputDir: '../../test-results',
  snapshotPathTemplate: '{testDir}/screenshots/{projectName}/{arg}{ext}',
  fullyParallel: false,
  workers: 1,
  retries: 0,
  forbidOnly: !!process.env.CI,
  reporter: [
    ['list'],
    ['html', { outputFolder: '../../playwright-report', open: 'never' }],
    ['json', { outputFile: '../../test-results/results.json' }],
  ],
  use: {
    baseURL: process.env.BASE_URL || 'http://127.0.0.1:3000',
    locale: 'ja-JP',
    timezoneId: 'Asia/Tokyo',
    deviceScaleFactor: 1,
    colorScheme: 'light',
    reducedMotion: 'reduce',
    trace: 'off',
  },
  expect: {
    toHaveScreenshot: {
      // Small anti-aliasing noise is ignored; a moved block or changed colour is not.
      maxDiffPixelRatio: 0.002,
      threshold: 0.2,
      animations: 'disabled',
      caret: 'hide',
      scale: 'css',
    },
  },
  projects: [
    { name: 'setup', testMatch: /login\.setup\.mjs/ },
    {
      name: 'phone',
      testMatch: /screens\.spec\.mjs/,
      dependencies: ['setup'],
      use: { viewport: { width: 375, height: 812 }, storageState: AUTH_FILE },
    },
    {
      name: 'desktop',
      testMatch: /screens\.spec\.mjs/,
      dependencies: ['setup'],
      use: { viewport: { width: 1280, height: 800 }, storageState: AUTH_FILE },
    },
    // The two middle tiers of docs/DESIGN.md §3.9, between phone (< 600px) and wide (>= 1280px, desktop above).
    {
      // tablet tier (600-899px): 56px icon rail, right #sidebar in the drawer, one-column dashboard.
      name: 'tablet',
      testMatch: /screens\.spec\.mjs/,
      dependencies: ['setup'],
      use: { viewport: { width: 768, height: 1024 }, storageState: AUTH_FILE },
    },
    {
      // desktop tier (900-1279px): full left nav, right #sidebar beside the content, compact top bar.
      name: 'laptop',
      testMatch: /screens\.spec\.mjs/,
      dependencies: ['setup'],
      use: { viewport: { width: 1024, height: 768 }, storageState: AUTH_FILE },
    },
    // Dark mode through the OS setting (the admin keeps the default 自動), only for the screens tagged @dark.
    {
      name: 'phone-dark',
      testMatch: /screens\.spec\.mjs/,
      grep: /@dark/,
      dependencies: ['setup'],
      use: { viewport: { width: 375, height: 812 }, colorScheme: 'dark', storageState: AUTH_FILE },
    },
    {
      name: 'desktop-dark',
      testMatch: /screens\.spec\.mjs/,
      grep: /@dark/,
      dependencies: ['setup'],
      use: { viewport: { width: 1280, height: 800 }, colorScheme: 'dark', storageState: AUTH_FILE },
    },
  ],
});
