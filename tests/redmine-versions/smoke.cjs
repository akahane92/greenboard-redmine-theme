#!/usr/bin/env node
// Smoke test for Greenboard on one running Redmine: opens the main pages at 1280px and 375px and fails on
// HTTP errors, JavaScript errors, missing theme files or a page that did not render.
//
//   node tests/redmine-versions/smoke.cjs --base http://localhost:3000 --label 6.1 --out test-results/6.1
//
// Options (or environment variables):
//   --base   GB_BASE_URL        Redmine URL (default http://localhost:3000)
//   --label  GB_LABEL           name used in the report (default: the Redmine version shown on /admin/info)
//   --out    GB_OUT             directory for screenshots and report.json (default test-results/<label>)
//   --user / --password  GB_ADMIN_USER / GB_ADMIN_PASSWORD (default admin / greenboard-test, as set by seed.rb)
'use strict';

const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright');

function arg(name, env, def) {
  const i = process.argv.indexOf('--' + name);
  if (i > -1 && process.argv[i + 1]) return process.argv[i + 1];
  return process.env[env] || def;
}

const BASE = arg('base', 'GB_BASE_URL', 'http://localhost:3000').replace(/\/$/, '');
const USER = arg('user', 'GB_ADMIN_USER', 'admin');
const PASSWORD = arg('password', 'GB_ADMIN_PASSWORD', 'greenboard-test');
let LABEL = arg('label', 'GB_LABEL', '');
let OUT = arg('out', 'GB_OUT', '');

// path: page to open ({issue} = first issue of the demo project)
// expect: selector Redmine itself renders on that page, so a blank or error page fails
// plugin: skip when that plugin is not installed
const PAGES = [
  { name: 'login', path: '/login', expect: '#login-form', anonymous: true },
  { name: 'my-page', path: '/my/page', expect: '#my-page, .block-receiver, #content' },
  { name: 'projects', path: '/projects', expect: '#projects-index, table.projects, .projects' },
  { name: 'project-home', path: '/projects/demo', expect: '.overview, .projects-overview, #content .splitcontent' },
  { name: 'issues', path: '/projects/demo/issues', expect: 'table.list.issues' },
  { name: 'issue', path: '{issue}', expect: '#content .issue.details' },
  { name: 'issue-new', path: '/projects/demo/issues/new', expect: 'form#issue-form' },
  { name: 'board', path: '/projects/demo/issues_panel', expect: '#content table.issues_panel, #content .issues-panel, #content .issue-card', plugin: 'redmine_issues_panel' },
  { name: 'gantt', path: '/projects/demo/issues/gantt', expect: '#content .gantt_hdr, #content table.gantt-table' },
  { name: 'calendar', path: '/projects/demo/issues/calendar', expect: '#content .cal' },
  { name: 'roadmap', path: '/projects/demo/roadmap', expect: '#content .version-article, #content article.version, #roadmap' },
  { name: 'activity', path: '/projects/demo/activity', expect: '#activity' },
  { name: 'wiki', path: '/projects/demo/wiki', expect: '#content .wiki.wiki-page' },
  { name: 'wiki-edit', path: '/projects/demo/wiki/Wiki/edit', expect: '#content textarea#content_text' },
  { name: 'news', path: '/projects/demo/news', expect: '#content .news-article, #content article.news-article, #content h3' },
  { name: 'forums', path: '/projects/demo/boards', expect: '#content table.boards, #content table.list' },
  { name: 'files', path: '/projects/demo/files', expect: '#content table.filecontainer, #content table.list' },
  { name: 'time-entries', path: '/projects/demo/time_entries', expect: '#content table.list.time-entries, #content form#query_form' },
  { name: 'settings', path: '/projects/demo/settings', expect: '#content .tabs' },
  { name: 'search', path: '/search?q=%E8%AA%B2%E9%A1%8C', expect: '#search-form, #content form' },
  { name: 'my-account', path: '/my/account', expect: '#my_account_form, form.edit_user, #content form' },
  { name: 'admin', path: '/admin', expect: '#admin-menu, #content .admin' },
  { name: 'admin-info', path: '/admin/info', expect: '#content table.list' },
  { name: 'migrations', path: '/greenboard/migrations', expect: '#content form', plugin: 'redmine_greenboard' }
];

const VIEWPORTS = [
  { name: '1280', width: 1280, height: 900 },
  { name: '375', width: 375, height: 812, isMobile: true, hasTouch: true }
];

// Console messages that come from the browser rather than the page (none yet; add with a reason)
const IGNORED_CONSOLE = [];

async function login(page) {
  await page.goto(BASE + '/login');
  await page.fill('#username', USER);
  await page.fill('#password', PASSWORD);
  await Promise.all([page.waitForNavigation(), page.click('#login-submit')]);
  if (await page.$('#login-form')) throw new Error('login failed for ' + USER + ' (did seed.rb run?)');
}

async function readInfo(page) {
  await page.goto(BASE + '/admin/info');
  const info = await page.evaluate(() => {
    const out = {};
    const text = document.querySelector('#content') ? document.querySelector('#content').innerText : '';
    const m = text.match(/Redmine version\s+([^\n]+)/);
    out.redmine = m ? m[1].trim() : (document.querySelector('#content p') || {}).innerText || '';
    out.plugins = Array.from(document.querySelectorAll('table.plugins tr, table.list tr'))
      .map((tr) => tr.id || '')
      .filter((id) => id.startsWith('plugin-'))
      .map((id) => id.slice(7));
    return out;
  });
  // /admin/info lists plugins with their own ids; fall back to the plugins page for older layouts
  if (!info.plugins.length) {
    await page.goto(BASE + '/admin/plugins');
    info.plugins = await page.evaluate(() =>
      Array.from(document.querySelectorAll('tr[id^="plugin-"]')).map((tr) => tr.id.slice(7)));
  }
  return info;
}

async function firstIssuePath(page) {
  await page.goto(BASE + '/projects/demo/issues?sort=id');
  const href = await page.evaluate(() => {
    const a = document.querySelector('table.list.issues td.id a, table.list.issues a[href*="/issues/"]');
    return a ? a.getAttribute('href') : null;
  });
  if (!href) throw new Error('no issue found in the demo project (did seed.rb run?)');
  // href already carries Redmine's sub-path (if any): keep it as a full URL instead of appending it to BASE
  return new URL(href, page.url()).href;
}

async function checkPage(context, def, vp, issuePath, outDir) {
  const page = await context.newPage();
  const errors = [];
  const origin = new URL(BASE).origin;
  page.on('pageerror', (e) => errors.push('JS error: ' + (e.stack || e.message).split('\n').slice(0, 3).join(' | ')));
  page.on('console', (msg) => {
    if (msg.type() !== 'error') return;
    const text = msg.text();
    if (IGNORED_CONSOLE.some((re) => re.test(text))) return;
    errors.push('console.error: ' + text);
  });
  page.on('response', (res) => {
    const url = res.url();
    if (url.startsWith(origin) && res.status() >= 400 && res.request().resourceType() !== 'document') {
      errors.push('HTTP ' + res.status() + ': ' + url.slice(origin.length));
    }
  });
  page.on('requestfailed', (req) => {
    // net::ERR_ABORTED: cancelled by a navigation or by closing the page, not a failure of the page
    if (/ERR_ABORTED/.test((req.failure() || {}).errorText || '')) return;
    if (req.url().startsWith(origin)) errors.push('request failed: ' + req.url().slice(origin.length));
  });

  const url = def.path === '{issue}' ? issuePath : BASE + def.path;
  let status = 0;
  try {
    const res = await page.goto(url, { waitUntil: 'load' });
    status = res ? res.status() : 0;
    if (status >= 400) errors.push('HTTP ' + status + ' for the page itself');
    // let the theme's ready handlers and observers run
    await page.waitForTimeout(400);
    const check = await page.evaluate((expect) => ({
      css: !!document.querySelector('link[rel="stylesheet"][href*="/themes/greenboard/"]'),
      js: typeof window.GB === 'object' && typeof window.GB.ready === 'function',
      expect: !!document.querySelector(expect),
      overflow: document.documentElement.scrollWidth - window.innerWidth
    }), def.expect);
    if (!check.css) errors.push('theme stylesheet not loaded (is the theme selected?)');
    if (!check.js) errors.push('theme.js did not run (window.GB missing)');
    if (!check.expect) errors.push('page did not render: none of "' + def.expect + '" found');
    // Whole-page screenshot: grow the viewport to the page height first and let the theme's resize handlers
    // settle (Playwright's fullPage option resizes mid-capture, which leaves the side menu half-animated).
    const shot = path.join(outDir, def.name + '-' + vp.name + '.png');
    const height = await page.evaluate(() => document.documentElement.scrollHeight);
    if (height > vp.height) {
      await page.setViewportSize({ width: vp.width, height: Math.min(height, 8000) });
      await page.waitForTimeout(500);
    }
    await page.screenshot({ path: shot });
    return { page: def.name, viewport: vp.name, url: def.path, status, errors: errors.slice(), overflow: check.overflow, screenshot: path.basename(shot) };
  } catch (e) {
    errors.push('failed to open: ' + e.message.split('\n')[0]);
    return { page: def.name, viewport: vp.name, url: def.path, status, errors: errors.slice() };
  } finally {
    await page.close();
  }
}

(async () => {
  const browser = await chromium.launch();
  const results = [];
  let info;
  try {
    // version, installed plugins and the first issue, read once as admin
    const probeContext = await browser.newContext();
    const probe = await probeContext.newPage();
    await login(probe);
    info = await readInfo(probe);
    const issuePath = await firstIssuePath(probe);
    await probeContext.close();
    LABEL = LABEL || info.redmine.split(/\s/)[0] || 'redmine';
    OUT = OUT || path.join('test-results', LABEL);
    fs.mkdirSync(OUT, { recursive: true });

    for (const vp of VIEWPORTS) {
      const context = await browser.newContext({
        viewport: { width: vp.width, height: vp.height },
        isMobile: !!vp.isMobile,
        hasTouch: !!vp.hasTouch,
        locale: 'ja-JP'
      });
      for (const def of PAGES.filter((p) => p.anonymous)) results.push(await checkPage(context, def, vp, '', OUT));

      const lp = await context.newPage();
      await login(lp);
      await lp.close();
      for (const def of PAGES.filter((p) => !p.anonymous)) {
        if (def.plugin && !info.plugins.includes(def.plugin)) {
          results.push({ page: def.name, viewport: vp.name, url: def.path, skipped: def.plugin + ' not installed', errors: [] });
          continue;
        }
        results.push(await checkPage(context, def, vp, issuePath, OUT));
      }
      await context.close();
    }
  } finally {
    await browser.close();
  }

  const failed = results.filter((r) => r.errors.length);
  const report = { label: LABEL, redmine: info.redmine, plugins: info.plugins, base: BASE, failed: failed.length, results };
  fs.writeFileSync(path.join(OUT, 'report.json'), JSON.stringify(report, null, 2));

  console.log('Redmine ' + (info.redmine || '?') + ' [' + LABEL + ']  plugins: ' + (info.plugins.join(', ') || '-'));
  for (const r of results) {
    const mark = r.skipped ? 'SKIP' : r.errors.length ? 'FAIL' : ' ok ';
    const extra = r.skipped ? '  (' + r.skipped + ')' : r.overflow > 0 ? '  (horizontal overflow ' + r.overflow + 'px)' : '';
    console.log('  ' + mark + '  ' + r.viewport.padEnd(4) + '  ' + r.page + extra);
    for (const e of r.errors) console.log('          - ' + e);
  }
  console.log(failed.length ? failed.length + ' page(s) failed' : 'all pages passed');
  process.exit(failed.length ? 1 : 0);
})().catch((e) => {
  console.error(e);
  process.exit(2);
});
