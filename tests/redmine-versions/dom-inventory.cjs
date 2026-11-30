#!/usr/bin/env node
// Lists the Redmine ids and classes the theme's sources (src/css, src/js) refer to, and checks which of them
// a given Redmine source tree no longer contains. Run it against each Redmine version to see what changed.
//
//   node tests/redmine-versions/dom-inventory.cjs                      # list every id/class with its use count
//   node tests/redmine-versions/dom-inventory.cjs --redmine <dir> ...   # names not found in those Redmine trees
//
// <dir> is a Redmine checkout (app/, lib/, public/, plugins/). run.sh copies one out of each container and
// writes the result to test-results/<target>/dom-missing.txt. A name counts as "found" when it appears as a word anywhere in the tree,
// so a hit is not proof the markup is identical, but a miss means Redmine (or the plugin) no longer has it.
'use strict';

const fs = require('fs');
const path = require('path');

const ROOT = path.resolve(__dirname, '../..');
const SRC_DIRS = ['src/css', 'src/js'].map((d) => path.join(ROOT, d));

// Names the theme creates itself, or that are not Redmine markup
const OWN = /^(gb[a-z]*-|is-|has-)/;
const NOT_MARKUP = new Set(['js', 'css', 'svg', 'png', 'webp', 'min', 'map', 'com', 'org', 'jp', 'html', 'http', 'https', 'www']);

function walk(dir, exts, out = []) {
  if (!fs.existsSync(dir)) return out;
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    if (e.name === 'node_modules' || e.name === '.git' || e.name === 'tmp' || e.name === 'files') continue;
    const p = path.join(dir, e.name);
    if (e.isDirectory()) walk(p, exts, out);
    else if (!exts || exts.includes(path.extname(e.name))) out.push(p);
  }
  return out;
}

function stripComments(text, file) {
  text = text.replace(/\/\*[\s\S]*?\*\//g, ' ');
  if (file.endsWith('.js')) text = text.replace(/(^|[^:'"\\])\/\/.*$/gm, '$1');
  return text;
}

// Selectors in CSS, and selector strings inside JS (querySelector, closest, matches, jQuery ...)
// ids/classes the theme's JS creates itself (classList.add, className =, class="...", id = ...)
function created(files) {
  const own = new Set();
  const pats = [
    /classList\.(?:add|toggle|replace)\(([^)]*)\)/g,
    /className\s*[+]?=\s*([^;\n]*)/g,
    /class=\\?["']([^"'\\]*)/g,
    /\.id\s*=\s*(['"][^'"]*['"])/g,
    /\bid=\\?["']([^"'\\]*)/g
  ];
  for (const file of files.filter((f) => f.endsWith('.js'))) {
    const text = fs.readFileSync(file, 'utf8');
    for (const re of pats) {
      let m;
      while ((m = re.exec(text))) for (const w of m[1].match(/[A-Za-z_][\w-]*/g) || []) own.add(w);
    }
  }
  return own;
}

function collect() {
  const files = SRC_DIRS.flatMap((d) => walk(d, ['.css', '.js']));
  const own = created(files);
  const names = new Map(); // "#id" / ".class" -> { count, files:Set }
  const add = (name, file) => {
    const bare = name.slice(1);
    if (OWN.test(bare) || own.has(bare) || NOT_MARKUP.has(bare) || /^[0-9a-f]{3,8}$/i.test(bare) || /^\d/.test(bare)) return;
    const n = names.get(name) || { count: 0, files: new Set() };
    n.count++;
    n.files.add(path.basename(file));
    names.set(name, n);
  };
  for (const file of files) {
    const text = stripComments(fs.readFileSync(file, 'utf8'), file);
    let chunks;
    if (file.endsWith('.css')) {
      // selector parts only: drop declaration blocks
      chunks = [text.replace(/\{[^{}]*\}/g, '{}')];
    } else {
      chunks = [];
      const str = /(['"`])((?:\\.|(?!\1)[^\\\n])*)\1/g;
      let m;
      while ((m = str.exec(text))) {
        // skip jQuery event namespaces ('dragstart.gbBoard') and storage keys ('greenboard.navCollapsed')
        if (/^[a-z]+\.[A-Za-z]\w*$/.test(m[2]) || /^greenboard\./.test(m[2])) continue;
        if (/[#.][A-Za-z]/.test(m[2])) chunks.push(m[2]);
      }
    }
    for (const chunk of chunks) {
      const sel = /(^|[\s>+~,([:*]|[a-z0-9\])])([#.])(-?[A-Za-z_][\w-]*)/g;
      let m;
      while ((m = sel.exec(chunk))) add(m[2] + m[3], file);
    }
  }
  return names;
}

function redmineWords(dir) {
  const words = new Set();
  const files = ['app', 'lib', 'public/javascripts', 'public/stylesheets', 'plugins', 'config/locales']
    .flatMap((d) => walk(path.join(dir, d), ['.rb', '.erb', '.js', '.css', '.yml', '.html']));
  if (!files.length) throw new Error(dir + ' does not look like a Redmine tree (no app/ or lib/)');
  for (const f of files) {
    for (const w of fs.readFileSync(f, 'utf8').match(/[A-Za-z_][\w-]*/g) || []) words.add(w);
  }
  return words;
}

const names = collect();
const trees = [];
for (let i = 2; i < process.argv.length; i++) {
  if (process.argv[i] === '--redmine' && process.argv[i + 1]) trees.push(process.argv[++i]);
}

const sorted = [...names.entries()].sort((a, b) => b[1].count - a[1].count || a[0].localeCompare(b[0]));
if (!trees.length) {
  console.log(sorted.length + ' Redmine ids/classes referenced by src/ (count, name, files)');
  for (const [name, n] of sorted) console.log(String(n.count).padStart(5) + '  ' + name.padEnd(36) + [...n.files].join(' '));
  process.exit(0);
}

trees.forEach((dir, t) => {
  const words = redmineWords(dir);
  // a class like "controller-issues" or "action-show" is built from the controller/action name at runtime
  // ids Rails builds from model names (form_for: new_page, edit_time_entry; field ids: wiki_page_parent_id)
  // and Redmine builds from a prefix + name (tab-content-info, gantt_subjects_column, task_done)
  const parts = (bare) => {
    const out = [bare.replace(/^[a-z]+-/, ''), bare.replace(/^(new|edit)_/, ''), bare.replace(/^tab-content-/, '')];
    const us = bare.split('_');
    for (let i = 1; i < us.length; i++) out.push(us.slice(0, i).join('_') + '_', us.slice(i).join('_'));
    return out;
  };
  const missing = sorted.filter(([name]) => {
    const bare = name.slice(1);
    if (words.has(bare)) return false;
    if (/^(controller|action|status|tracker|priority|project|version|icon|theme)-/.test(bare)) {
      return !words.has(bare.replace(/^[a-z]+-/, ''));
    }
    // built from pieces: every piece must be in the tree
    if (/^(tab-content-|new_|edit_)/.test(bare)) return !parts(bare).slice(1).some((p) => p !== bare && words.has(p));
    const us = bare.split('_');
    if (us.length > 1) {
      for (let i = 1; i < us.length; i++) {
        const head = us.slice(0, i).join('_'), tail = us.slice(i).join('_');
        if ((words.has(head) || words.has(head + '_')) && words.has(tail)) return false;
      }
    }
    return true;
  });
  if (t) console.log('');
  console.log(dir + ': ' + missing.length + ' of ' + sorted.length + ' names not found');
  for (const [name, n] of missing) console.log(String(n.count).padStart(5) + '  ' + name.padEnd(36) + [...n.files].join(' '));
});
