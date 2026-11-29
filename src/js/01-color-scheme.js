// 01-color-scheme: ダークモード (issue #4).
//   The colour tokens switch in css/00-tokens.css:
//     html[data-theme="dark"]      -> dark            html[data-theme="light"] -> light
//     no data-theme                -> follow the OS (prefers-color-scheme)
//   This file runs in <head> (theme.js is not deferred), so the attribute is set before the first paint.
//   Choice: 自動 / ライト / ダーク on /my/account.
//     - with the redmine_greenboard plugin the choice is saved in the account (pref[gb_theme]); the plugin's
//       head script applies it after this file and copies it to localStorage
//     - without the plugin this file adds the same select and keeps the choice in localStorage (per browser)
// Public API: GB.colorScheme.get() -> 'auto' | 'light' | 'dark', GB.colorScheme.set(value)
(function () {
  var GB = window.GB = window.GB || {};
  var KEY = 'gb-theme';
  var root = document.documentElement;

  function normalize(v) { return v === 'light' || v === 'dark' ? v : 'auto'; }
  // JS that copies token values (the issue report charts) listens for 'gb:colorscheme' to repaint
  function changed() {
    var ev;
    try { ev = new CustomEvent('gb:colorscheme'); } catch (e) { ev = document.createEvent('Event'); ev.initEvent('gb:colorscheme', false, false); }
    document.dispatchEvent(ev);
  }
  function apply(v) {
    v = normalize(v);
    var before = root.getAttribute('data-theme');
    if (v === 'auto') root.removeAttribute('data-theme');
    else root.setAttribute('data-theme', v);
    if (root.getAttribute('data-theme') !== before) changed();
  }
  function stored() {
    try { return normalize(window.localStorage.getItem(KEY)); } catch (e) { return 'auto'; }
  }
  function store(v) {
    try { window.localStorage.setItem(KEY, normalize(v)); } catch (e) { /* private mode: this page only */ }
  }

  GB.colorScheme = {
    get: function () { return normalize(root.getAttribute('data-theme')); },
    set: function (v) { v = normalize(v); store(v); apply(v); },
    preview: function (v) { apply(v); } // this page only; nothing is stored
  };

  apply(stored());

  // 自動: the OS switching light / dark changes the tokens without an attribute change
  var osDark = window.matchMedia ? window.matchMedia('(prefers-color-scheme: dark)') : null;
  if (osDark) {
    if (osDark.addEventListener) osDark.addEventListener('change', changed);
    else if (osDark.addListener) osDark.addListener(changed);
  }
  // print always uses the light tokens: force them while printing so copied values (charts) are light too
  var beforePrint = null;
  window.addEventListener('beforeprint', function () {
    beforePrint = root.getAttribute('data-theme');
    root.setAttribute('data-theme', 'light');
    changed();
  });
  window.addEventListener('afterprint', function () {
    if (beforePrint === null) root.removeAttribute('data-theme');
    else root.setAttribute('data-theme', beforePrint);
    beforePrint = null;
    changed();
  });

  var LABELS = { auto: '自動（OS の設定に合わせる）', light: 'ライト', dark: 'ダーク' };

  GB.ready(function () {
    var body = document.body;
    if (!body.classList.contains('controller-my') || !body.classList.contains('action-account')) return;
    var select = document.getElementById('pref_gb_theme');
    if (!select) {
      // no plugin: add the select to the 設定 box (the one holding the other pref[...] fields)
      var anchor = document.getElementById('pref_comments_sorting') || document.getElementById('pref_textarea_font');
      var box = anchor && anchor.closest('fieldset');
      if (!box) return;
      var p = document.createElement('p');
      var label = document.createElement('label');
      label.setAttribute('for', 'pref_gb_theme');
      label.textContent = '配色';
      select = document.createElement('select');
      select.id = 'pref_gb_theme'; // no name: never sent to Redmine, kept in this browser only
      ['auto', 'light', 'dark'].forEach(function (v) {
        var o = document.createElement('option');
        o.value = v; o.textContent = LABELS[v];
        select.appendChild(o);
      });
      var hint = document.createElement('em');
      hint.className = 'info';
      hint.textContent = 'このブラウザにだけ保存され、選ぶとすぐに切り替わります。';
      p.appendChild(label); p.appendChild(select); p.appendChild(hint);
      box.appendChild(p);
      select.value = GB.colorScheme.get();
    }
    // preview at once. With the plugin (the select has a name) the account keeps it only after 保存, and the
    // plugin's head script then copies it to localStorage; without the plugin this browser keeps it now.
    var saved = !!select.name;
    select.addEventListener('change', function () {
      if (saved) GB.colorScheme.preview(select.value);
      else GB.colorScheme.set(select.value);
    });
  });
})();
