// 00-core: shared helpers for all Greenboard modules.
// Public API (add only, never change signatures):
//   GB.el(tag, cls, text) -> new element, GB.each(list, fn) -> forEach over a NodeList, GB.once(node, attr) -> bool
//   GB.ready(fn), GB.onAjax(fn), GB.spriteHref(), GB.svgIcon(sprite, id, cls), GB.statusIdOf(el), GB.initial(name)
//   GB.avatarIndex(name), GB.avatar(name, size) -> <span class="gb-avatar ...">, GB.avatarHTML(name, size) -> string
//   GB.avatarFor(user|name, size) -> same avatar rule from a { name } object, GB.stripFieldLabel(text)
//   GB.projectAvatar(name, size) -> <span class="gb-proj-avatar ...">
//   GB.trackerIdOf(el), GB.statusPill(text, id), GB.trackerBadge(text, id), GB.icon(id, cls)
//   GB.currentUser() -> {id, login, name, known}, GB.onCurrentUser(fn), GB.issueKey(projectIdentifier, id),
//   GB.loadIssueKeys(ids), GB.readIssueKeys(root)
//   (known === true when the display name came from the cache; otherwise name is the login until fetched)
//   GB.isRedmine7() -> true on Redmine 7+ (new top menu markup)
//   GB.observe(target, options, fn) -> { target, disconnect(), quiet(work) }: the one shared MutationObserver
//   GB.mq.{phone,tablet,mobile,desktop,belowWide,wide} -> media query strings, GB.media(name) -> MediaQueryList|null
//   (the four layout tiers of DESIGN.md §3.9: phone < 600 / tablet 600–899 / desktop 900–1279 / wide >= 1280;
//   keep in sync with the @media queries in src/css)
(function () {
  var GB = window.GB = window.GB || {};
  var readyFns = [], ajaxFns = [], isReady = false;

  // Sub-URI prefix detection (e.g. "/its", "/redmine", or "" when mounted at "/").
  var THEME_ASSET_RE = /^(.*?)\/(?:assets\/)?themes\/greenboard\//;
  function extractPrefixFromUrl(raw) {
    if (!raw) return null;
    var pathname = '';
    try {
      pathname = new URL(raw, (typeof location !== 'undefined' && location.origin) || 'http://localhost').pathname;
    } catch (e) {
      pathname = String(raw).split(/[?#]/)[0];
    }
    var m = pathname.match(THEME_ASSET_RE);
    return m ? m[1].replace(/\/+$/, '') : null;
  }
  function detectRootPrefix() {
    if (typeof GB._overrideRootPrefix === 'string') return GB._overrideRootPrefix.replace(/\/+$/, '');
    if (typeof document === 'undefined') return '';
    var cs = document.currentScript;
    var p = cs && extractPrefixFromUrl(cs.getAttribute('src') || cs.src);
    if (p != null) return p;
    var nodes = document.querySelectorAll
      ? document.querySelectorAll('script[src*="/themes/greenboard/"], link[rel="stylesheet"][href*="/themes/greenboard/"]')
      : [];
    for (var i = 0; i < nodes.length; i++) {
      p = extractPrefixFromUrl(nodes[i].getAttribute('src') || nodes[i].getAttribute('href'));
      if (p != null) return p;
    }
    return '';
  }
  var rootPrefix = detectRootPrefix();
  GB.rootPrefix = function () { return rootPrefix; };
  GB.storageScope = function () {
    return rootPrefix ? rootPrefix.replace(/^\/+/, '').replace(/\//g, '_') + '.' : '';
  };
  GB.url = function (path) {
    if (!path || typeof path !== 'string' || path.charAt(0) !== '/' || path.slice(0, 2) === '//') return path;
    if (!rootPrefix) return path;
    if (path === '/') return rootPrefix + '/';
    if (path === rootPrefix || path.indexOf(rootPrefix + '/') === 0) return path;
    return rootPrefix + path;
  };
  GB.appPath = function (input) {
    if (!input || typeof input !== 'string') return '';
    var pathname = input;
    if (/^(?:https?:)?\/\//i.test(input)) {
      try {
        var origin = (typeof location !== 'undefined' && location.origin) || 'http://localhost';
        var u = new URL(input, origin);
        if (u.origin !== origin) return '';
        pathname = u.pathname;
      } catch (e) {
        return '';
      }
    } else {
      pathname = input.split(/[?#]/)[0];
    }
    if (pathname.charAt(0) !== '/') return pathname;
    if (!rootPrefix) return pathname;
    if (pathname === rootPrefix || pathname === rootPrefix + '/') return '/';
    if (pathname.indexOf(rootPrefix + '/') === 0) return pathname.slice(rootPrefix.length);
    return '';
  };

  // Cascade layers (DESIGN.md §7). Redmine links jQuery UI's stylesheet with its own <link> before the theme;
  // unlayered, it would beat every theme layer. This script runs in <head> before the first paint, so it swaps
  // that <link> for an @import into the "redmine" layer (same file, same position). Without JavaScript no
  // jQuery UI widget exists, so the link left in place then styles nothing.
  // Right-to-left languages get core rtl.css (linked before this script) and context_menu_rtl.css (linked
  // later in the page's header tags, so swapped again once the document is parsed) the same way.
  (function layerCoreStylesheets() {
    var CORE_RE = /\/(?:jquery-ui-\d[^\/]*|(?:context_menu_)?rtl(?:-[0-9a-f]{6,})?\.css(?:[?#]|$))/;
    function layer() {
      var links = document.querySelectorAll('link[rel="stylesheet"]');
      for (var i = 0; i < links.length; i++) {
        var link = links[i], href = link.getAttribute('href') || '';
        if (!link.parentNode || !CORE_RE.test(href)) continue;
        var style = document.createElement('style');
        style.setAttribute('data-gb-layered', href);
        // the @layer statement keeps gb-core-important ahead of redmine (layer order = first mention)
        style.textContent = '@layer gb-core-important, redmine;\n@import url("' + link.href.replace(/"/g, '%22') + '") layer(redmine);';
        link.parentNode.replaceChild(style, link);
      }
    }
    layer();
    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', layer);
  })();

  GB.ready = function (fn) { if (isReady) fn(); else readyFns.push(fn); };
  GB.onAjax = function (fn) { ajaxFns.push(fn); };

  // layout tiers (DESIGN.md §3.9). max-width is the next boundary minus 0.02px, so there is no 1px gap or overlap
  // at a boundary (the range syntax `width < 900px` would say the same but needs Safari 16.4+)
  GB.mq = {
    phone: 'screen and (max-width: 599.98px)',
    tablet: 'screen and (min-width: 600px) and (max-width: 899.98px)',
    mobile: 'screen and (max-width: 899.98px)',       // phone + tablet: the left nav is a drawer / icon rail
    desktop: 'screen and (min-width: 900px)',
    belowWide: 'screen and (max-width: 1279.98px)',
    wide: 'screen and (min-width: 1280px)'
  };
  GB.media = function (name) { return window.matchMedia ? window.matchMedia(GB.mq[name]) : null; };

  // DOM building blocks shared by every module.
  GB.el = function (tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text != null) e.textContent = text;
    return e;
  };
  GB.each = function (list, fn) { Array.prototype.forEach.call(list, fn); };
  // Idempotency guard: true the first time for a node (and marks it with attr="1"), false afterwards or without a node.
  GB.once = function (node, attr) {
    if (!node || node.hasAttribute(attr)) return false;
    node.setAttribute(attr, '1');
    return true;
  };

  GB.spriteHref = function () {
    var use = document.querySelector('#icon-copy-source use') || document.querySelector('svg.icon-svg use');
    var href = use && (use.getAttribute('href') || use.getAttribute('xlink:href'));
    return href ? href.split('#')[0] : null;
  };

  GB.svgIcon = function (sprite, id, cls) {
    var ns = 'http://www.w3.org/2000/svg';
    var svg = document.createElementNS(ns, 'svg');
    svg.setAttribute('class', cls);
    svg.setAttribute('aria-hidden', 'true');
    var use = document.createElementNS(ns, 'use');
    use.setAttribute('href', sprite + '#icon--' + id);
    svg.appendChild(use);
    return svg;
  };

  // Sprite icon with the sprite resolved automatically (null when the sprite is unknown).
  GB.icon = function (id, cls) {
    var sprite = GB.spriteHref();
    return sprite ? GB.svgIcon(sprite, id, cls || 'icon-svg') : null;
  };

  // Theme-drawn house icon (the sprite has no home shape): an inline SVG that sits like a sprite icon.
  GB.homeIcon = function (cls) {
    var ns = 'http://www.w3.org/2000/svg';
    var svg = document.createElementNS(ns, 'svg');
    svg.setAttribute('class', (cls || 'icon-svg') + ' gb-icon-home');
    svg.setAttribute('aria-hidden', 'true');
    svg.setAttribute('viewBox', '0 0 24 24');
    svg.setAttribute('fill', 'none');
    svg.setAttribute('stroke', 'currentColor');
    svg.setAttribute('stroke-width', '2');
    svg.setAttribute('stroke-linecap', 'round');
    svg.setAttribute('stroke-linejoin', 'round');
    var path = document.createElementNS(ns, 'path');
    path.setAttribute('d', 'M3.5 11.2 12 4l8.5 7.2M6 9.6V20h4.4v-5.6h3.2V20H18V9.6');
    svg.appendChild(path);
    return svg;
  };

  GB.statusIdOf = function (el) {
    var m = el && el.className && String(el.className).match(/(?:^|\s)status-(\d+)(?:\s|$)/);
    return m ? m[1] : null;
  };

  GB.trackerIdOf = function (el) {
    var m = el && el.className && String(el.className).match(/(?:^|\s)tracker-(\d+)(?:\s|$)/);
    return m ? m[1] : null;
  };

  GB.initial = function (name) { return (Array.from(String(name || '').trim())[0] || '?').toUpperCase(); };

  // Deterministic avatar colour: sum of UTF-16 code units of the full display name, mod 8.
  GB.avatarIndex = function (name) {
    var s = String(name || '').trim();
    if (!s) return -1;
    var sum = 0;
    for (var i = 0; i < s.length; i++) sum += s.charCodeAt(i);
    return sum % 8;
  };

  function normSize(size) {
    var n = parseInt(size, 10);
    return [20, 28, 36, 64].indexOf(n) >= 0 ? n : 28;
  }

  // Round initial avatar (§2.9). aria-hidden: the visible name is the accessible label.
  GB.avatar = function (name, size) {
    var span = document.createElement('span');
    var idx = GB.avatarIndex(name);
    span.className = 'gb-avatar gb-avatar--' + normSize(size);
    span.setAttribute('data-av', String(idx));
    span.setAttribute('aria-hidden', 'true');
    span.textContent = idx < 0 ? '?' : GB.initial(name);
    return span;
  };

  GB.avatarHTML = function (name, size) { return GB.avatar(name, size).outerHTML; };

  // 「担当者: 花子 鈴木」 -> 「花子 鈴木」 (core prefixes some avatar labels with the field name)
  GB.stripFieldLabel = function (text) {
    return String(text || '').replace(/^[^:：]{1,12}[:：]\s*/, '').trim();
  };

  // One avatar rule everywhere: initial = first character of the display name, colour = hash of the
  // display name (same as GB.avatar and the decorated core avatars). user: { name } or a name string.
  GB.avatarFor = function (user, size) {
    var name = typeof user === 'string' ? user : (user && (user.name || user.login)) || '';
    return GB.avatar(GB.stripFieldLabel(name), size);
  };

  // Rounded-square project avatar with the same deterministic palette.
  GB.projectAvatar = function (name, size) {
    var span = document.createElement('span');
    var n = parseInt(size, 10);
    span.className = 'gb-proj-avatar' + (n === 36 || n === 48 ? ' gb-proj-avatar--' + n : '');
    span.setAttribute('data-av', String(Math.max(0, GB.avatarIndex(name))));
    span.setAttribute('aria-hidden', 'true');
    span.textContent = GB.initial(name);
    return span;
  };

  GB.statusPill = function (text, id) {
    var span = document.createElement('span');
    span.className = 'gb-status' + (id ? ' gb-status-' + id : '');
    span.textContent = text;
    return span;
  };

  // ---- issue keys with per-project numbers (refs #75) ----
  // The redmine_greenboard plugin numbers issues per project (DEMO-1, DEMO-2 …) and sends the keys of
  // the issues a page links to with the page: <script type="application/json" class="gb-issue-keys">
  // in HTML, GB.addIssueKeys({...}) at the end of JavaScript responses. GB.loadIssueKeys asks for the rest.
  //   GB.issueKey(projectIdentifier, 21) -> "DEMO-5" when known, else "#21" (Redmine's own id). The
  //   identifier argument is no longer needed: the number comes from the plugin, not from the id.
  var issueKeys = {};
  GB.addIssueKeys = function (map) {
    if (!map || typeof map !== 'object') return;
    Object.keys(map).forEach(function (id) { if (typeof map[id] === 'string') issueKeys[id] = map[id]; });
  };
  // reads (once) the key payloads inside root: the page itself, an AJAX fragment, a fetched document
  GB.readIssueKeys = function (root) {
    if (!root || !root.querySelectorAll) return;
    root.querySelectorAll('script.gb-issue-keys').forEach(function (s) {
      if (s.dataset && s.dataset.gbRead) return;
      if (s.dataset) s.dataset.gbRead = '1';
      try { GB.addIssueKeys(JSON.parse(s.textContent || '{}')); } catch (e) { /* ignore a broken payload */ }
    });
  };
  GB.knownIssueKey = function (id) { return issueKeys[id] || null; };
  GB.issueKey = function (projectIdentifier, id) {
    return issueKeys[id] || '#' + id;
  };
  // ids -> Promise of {id: key} for every id the server knows (and the user may see); never rejects
  var keyRequests = {};
  GB.loadIssueKeys = function (ids) {
    var missing = [];
    (ids || []).forEach(function (id) {
      id = String(id);
      if (/^\d+$/.test(id) && !issueKeys[id] && !keyRequests[id] && missing.indexOf(id) < 0) missing.push(id);
    });
    var waits = [];
    (ids || []).forEach(function (id) { if (keyRequests[id]) waits.push(keyRequests[id]); });
    for (var i = 0; i < missing.length; i += 200) {
      var batch = missing.slice(i, i + 200);
      var req = fetch(GB.url('/greenboard/issue_keys?ids=' + batch.join(',')),
        { credentials: 'same-origin', headers: { Accept: 'application/json' } })
        .then(function (r) { return r.ok ? r.json() : {}; })
        .then(function (map) { GB.addIssueKeys(map); })
        .catch(function () { /* no plugin or offline: keep "#id" */ });
      batch.forEach(function (id) { keyRequests[id] = req; });
      waits.push(req);
    }
    return Promise.all(waits).then(function () {
      var out = {};
      (ids || []).forEach(function (id) { if (issueKeys[id]) out[id] = issueKeys[id]; });
      return out;
    });
  };

  GB.trackerBadge = function (text, id) {
    var span = document.createElement('span');
    span.className = 'gb-tracker' + (id ? ' gb-tracker-' + id : '');
    span.textContent = text;
    return span;
  };

  // ---- Redmine 7 compatibility ----
  // Redmine 7 replaced 「ログイン中: login」 (#loggedas) and the plain #account list with a user dropdown in
  // nav.top-menu. The theme builds its own user menu, so it reads the same facts from the new markup:
  // a hidden #loggedas (link to /users/:id with the login) is added, and every module keeps working unchanged.
  GB.isRedmine7 = function () {
    return !!document.querySelector('#top-menu .general-menu, #top-menu .profile-menu');
  };
  function shimLoggedAs() {
    if (document.getElementById('loggedas')) return;
    var top = document.getElementById('top-menu');
    var acc = top && top.querySelector('#account.dropdown');
    if (!acc) return;
    var loginEl = acc.querySelector('.user-info .user-login');
    var login = loginEl ? loginEl.textContent.trim().replace(/^@/, '') : '';
    // the drawer avatar link carries the numeric id (/users/1); the dropdown only has /users/current
    var src = document.querySelector('.flyout-menu__avatar a.user');
    var a = document.createElement('a');
    a.className = 'user';
    a.href = (src && src.getAttribute('href')) || GB.url('/users/current');
    a.textContent = login || (src ? src.textContent.trim() : '');
    var div = document.createElement('div');
    div.id = 'loggedas';
    div.hidden = true;
    div.appendChild(a);
    top.appendChild(div);
  }

  // ---- one shared MutationObserver for every module ----
  // GB.observe(target, options, fn) -> handle { target, disconnect(), quiet(work) }
  //   target: an element, or an array of elements watched with the same options by one handler.
  //   options: the usual MutationObserver options (childList, subtree, attributes, attributeFilter, characterData);
  //   attributeOldValue / characterDataOldValue are not supported (records carry no oldValue).
  //   A registration whose watched nodes have all left the page is dropped at the next flush.
  //   fn(records) runs at most once per animation frame, only with the records that match its own target and
  //   options, and never with the mutations it made itself (so a decorator that rewrites what it watches cannot loop).
  //   handle.quiet(work) runs work() now and hides the mutations it makes from fn (e.g. a GB.onAjax re-decorate).
  // Every module shares this one observer instead of creating its own: one callback per change, batched per frame.
  var moRegs = [], moShared = null, moQueue = [], moScheduled = false, moCurrent = null;

  function moMatch(reg, rec) {
    if (rec.type === 'attributes') {
      if (!reg.attributes || (reg.filter && reg.filter.indexOf(rec.attributeName) < 0)) return false;
    } else if (rec.type === 'childList') {
      if (!reg.childList) return false;
    } else if (!reg.characterData) {
      return false;
    }
    for (var i = 0; i < reg.targets.length; i++) {
      var t = reg.targets[i];
      if (rec.target === t || (reg.subtree && t.contains(rec.target))) return true;
    }
    return false;
  }

  // Pending records are tagged with the handler whose code is running (moCurrent), or null for page changes.
  function moTake(src) {
    if (!moShared) return;
    if (src === undefined) src = moCurrent;
    var recs = moShared.takeRecords();
    recs.forEach(function (rec) { moQueue.push({ rec: rec, src: src }); });
    if (recs.length) moSchedule(); // taken records no longer reach the observer callback
  }

  function moFlush() {
    if (!moScheduled) return; // the rAF and the timer fallback both call this; only the first one runs
    moScheduled = false;
    moTake();
    var items = moQueue;
    moQueue = [];
    moRegs.slice().forEach(function (reg) {
      if (!reg.live) return;
      // every watched node was removed from the page (core replaced it): drop the registration so the
      // shared observer does not keep the detached nodes and their handlers alive forever
      if (reg.targets.every(function (t) { return !t.isConnected; })) { reg.handle.disconnect(); return; }
      var recs = [];
      for (var i = 0; i < items.length; i++) {
        if (items[i].src !== reg && moMatch(reg, items[i].rec)) recs.push(items[i].rec);
      }
      if (!recs.length) return;
      moCurrent = reg;
      try { reg.fn(recs); } catch (e) { console.error('[greenboard]', e); }
      moTake(); // what this handler changed goes to the others in the next frame, not back to itself
      moCurrent = null;
    });
  }

  function moSchedule() {
    if (moScheduled) return;
    moScheduled = true;
    // rAF runs before the next paint (no flash of undecorated DOM); it is paused in background tabs, so a
    // timer always backs it up (a tab hidden after the rAF was queued would otherwise stall every handler)
    if (window.requestAnimationFrame && !document.hidden) {
      window.requestAnimationFrame(moFlush);
      window.setTimeout(moFlush, 100);
    } else {
      window.setTimeout(moFlush, 16);
    }
  }

  // A node can be observed once per observer, so the options of every registration on it are merged.
  function moObserveNode(node) {
    var o = { childList: false, subtree: false, characterData: false }, attrs = false, filter = [];
    moRegs.forEach(function (reg) {
      if (reg.targets.indexOf(node) < 0) return;
      if (reg.childList) o.childList = true;
      if (reg.subtree) o.subtree = true;
      if (reg.characterData) o.characterData = true;
      if (reg.attributes) {
        if (!reg.filter) attrs = true;
        else if (attrs !== true) { attrs = 'filter'; reg.filter.forEach(function (a) { if (filter.indexOf(a) < 0) filter.push(a); }); }
      }
    });
    if (attrs === true) o.attributes = true;
    else if (attrs === 'filter') o.attributeFilter = filter;
    if (o.childList || o.characterData || attrs) moShared.observe(node, o);
  }

  GB.observe = function (target, options, fn) {
    var opts = options || {};
    var targets = (Array.isArray(target) ? target : [target]).filter(Boolean);
    var reg = {
      targets: targets, fn: fn, live: true,
      childList: !!opts.childList, subtree: !!opts.subtree, characterData: !!opts.characterData,
      attributes: !!(opts.attributes || opts.attributeFilter),
      filter: opts.attributeFilter ? opts.attributeFilter.slice() : null
    };
    var handle = reg.handle = {
      target: target,
      disconnect: function () {
        if (!reg.live) return;
        reg.live = false;
        moRegs.splice(moRegs.indexOf(reg), 1);
        if (!moShared) return;
        // MutationObserver cannot unobserve one node: keep pending records, then re-observe what is left
        moTake();
        moShared.disconnect();
        var nodes = [];
        moRegs.forEach(function (r) { r.targets.forEach(function (t) { if (nodes.indexOf(t) < 0) nodes.push(t); }); });
        nodes.forEach(moObserveNode);
      },
      quiet: function (work) {
        if (!reg.live) { work(); return; }
        var prev = moCurrent;
        moTake();
        moCurrent = reg;
        try { work(); } finally { moTake(); moCurrent = prev; }
      }
    };
    if (!targets.length || !fn || !window.MutationObserver) { reg.live = false; return handle; }
    if (!moShared) {
      moShared = new MutationObserver(function (recs) {
        recs.forEach(function (rec) { moQueue.push({ rec: rec, src: null }); });
        moSchedule();
      });
    }
    moRegs.push(reg);
    targets.forEach(moObserveNode);
    return handle;
  };

  // ---- current user (display name is cached; login is always available) ----
  var meFns = [];
  var ME_KEY = 'greenboard.me2.' + GB.storageScope();
  function readMe() {
    var a = document.querySelector('#loggedas a.user, #loggedas a');
    if (!a) return null;
    var m = (a.getAttribute('href') || '').match(/\/users\/(\d+)/);
    var me = { id: m ? m[1] : null, login: a.textContent.trim(), name: a.textContent.trim(), url: a.getAttribute('href'), known: false };
    try {
      var cached = me.id && localStorage.getItem(ME_KEY + me.id);
      if (cached) { me.name = cached; me.known = true; }
    } catch (e) { /* storage unavailable */ }
    // Redmine 7: the user dropdown already shows the display name
    var shown = document.querySelector('#top-menu #account .user-info .user-name');
    var name = shown && shown.textContent.trim();
    if (name) {
      me.name = name;
      me.known = true;
      try { if (me.id) localStorage.setItem(ME_KEY + me.id, name); } catch (e) { /* ignore */ }
    }
    return me;
  }
  GB.currentUser = function () { return readMe(); };
  GB.onCurrentUser = function (fn) { meFns.push(fn); };

  function refreshMe() {
    var me = readMe();
    if (!me || !me.id || !window.fetch) return;
    if (document.querySelector('#top-menu #account .user-info .user-name')) return; // Redmine 7: name is in the page
    var stamp;
    try { stamp = Number(sessionStorage.getItem(ME_KEY + 'checked.' + me.id) || 0); } catch (e) { stamp = 0; }
    if (stamp && Date.now() - stamp < 30 * 60 * 1000) return;
    fetch(GB.url('/users/' + me.id), { credentials: 'same-origin', headers: { Accept: 'text/html' } })
      .then(function (r) { return r.ok ? r.text() : ''; })
      .then(function (html) {
        if (!html) return;
        var doc = new DOMParser().parseFromString(html, 'text/html');
        var h2 = doc.querySelector('#content > h2');
        if (!h2) return;
        h2.querySelectorAll('.avatar, img, svg').forEach(function (n) { n.remove(); });
        var name = h2.textContent.replace(/\s+/g, ' ').trim();
        if (!name) return;
        try {
          localStorage.setItem(ME_KEY + me.id, name);
          sessionStorage.setItem(ME_KEY + 'checked.' + me.id, String(Date.now()));
        } catch (e) { /* ignore */ }
        if (name !== me.name || !me.known) {
          me.name = name;
          me.known = true;
          meFns.forEach(function (fn) { try { fn(me); } catch (err) { console.error('[greenboard]', err); } });
        }
      })
      .catch(function () { /* offline or blocked: keep the login */ });
  }

  function runReady() {
    if (isReady) return;
    isReady = true;
    try { shimLoggedAs(); } catch (e) { console.error('[greenboard]', e); }
    GB.readIssueKeys(document);
    readyFns.forEach(function (fn) { try { fn(); } catch (e) { console.error('[greenboard]', e); } });
    if (window.jQuery) {
      jQuery(document).ajaxComplete(function () {
        GB.readIssueKeys(document);
        ajaxFns.forEach(function (fn) { try { fn(document); } catch (e) { console.error('[greenboard]', e); } });
      });
    }
    // rails-ujs remote forms/links (data-remote) do not go through jQuery.ajax
    document.addEventListener('ajax:complete', function () {
      setTimeout(function () {
        GB.readIssueKeys(document);
        ajaxFns.forEach(function (fn) { try { fn(document); } catch (e) { console.error('[greenboard]', e); } });
      }, 0);
    });
    ajaxFns.forEach(function (fn) { try { fn(document); } catch (e) { console.error('[greenboard]', e); } });
    refreshMe();
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', runReady);
  else runReady();
})();
