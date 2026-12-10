// 60-board — kanban board (redmine_issues_panel)
// Card layout: [tracker pill] [#key] ......... […]
//              subject (max 3 lines)
//              [avatar] [priority] ............ [due date]
// Everything here is progressive enhancement: the plugin's markup, drag & drop,
// context menu and new-card modal keep working without it.
(function () {
  var GB = window.GB;
  var dueCache = {};       // issue id -> due date string ('' = none)
  var dueRequested = {};   // issue id -> true once a lookup was sent
  var decorated = {};      // issue id -> true once a card for it was decorated (detects AJAX re-renders)
  // fields the card shows in its own layout; other columns chosen in オプション stay visible as meta rows
  var SHOWN_FIELDS = ['priority', 'assigned_to', 'updated_on', 'due_date', 'tracker', 'status'];

  function isBoard() { return document.body.classList.contains('controller-issues_panel'); }

  // The right #sidebar only holds query links on the board but costs it ~260px, so the board starts wide.
  // Core reads this key on DOM ready (collapsibleSidebar); this runs earlier, while the theme script loads.
  // Only an unset key is changed: a user who reopens the sidebar keeps that choice.
  (function () {
    if (!/\/issues_panel\/?$/.test(location.pathname)) return;
    try {
      var key = 'redmine-sidebar-state-action-index-controller-issues_panel';
      if (window.localStorage && localStorage.getItem(key) === null) localStorage.setItem(key, 'hidden');
    } catch (e) { /* storage blocked: core falls back to its own default */ }
  })();

  function groupBy() {
    var sel = document.getElementById('group_by');
    if (sel) return sel.value;
    var m = location.search.match(/[?&]group_by=([^&]*)/);
    return m ? decodeURIComponent(m[1]) : '';
  }

  // Round initial avatar (DESIGN.md §2.9). Same markup as the shared component.
  function avatar(name, label) {
    var av = document.createElement('span');
    av.className = 'gb-avatar gb-avatar--20';
    av.setAttribute('data-av', String(GB.avatarIndex(name)));
    av.textContent = GB.initial(name);
    if (label) {
      av.setAttribute('role', 'img');
      av.setAttribute('aria-label', label);
      av.title = name;
    } else {
      av.setAttribute('aria-hidden', 'true');
    }
    return av;
  }

  // priority = the same arrow + text as the issue list and detail (40-issue-list.css .gb-prio):
  // one sprite arrow rotated per level, coloured arrow, text in the normal text colour, bold when high
  function prioChip(el, level) {
    if (GB.il && typeof GB.il.decoratePriority === 'function') {
      GB.il.decoratePriority(el, level);
      return;
    }
    var text = el.textContent;
    var span = document.createElement('span');
    span.className = 'gb-prio gb-prio--' + level;
    var arrow = document.createElement('span');
    arrow.className = 'gb-prio__arrow';
    arrow.setAttribute('aria-hidden', 'true');
    var ic = GB.icon('arrow-narrow-right', 'gb-prio__icon');
    if (ic) arrow.appendChild(ic);
    else arrow.textContent = level === 'high' ? '↑' : (level === 'low' ? '↓' : '→');
    span.appendChild(arrow);
    span.appendChild(document.createTextNode(text));
    el.textContent = '';
    el.appendChild(span);
  }

  function fieldValue(content, field) {
    var el = content.querySelector(':scope > .' + field + ' .value');
    return el ? el.textContent.trim() : '';
  }

  // ---- issue key: the card's own project (global board shows a project row), else the board's project ----
  function projectOf(content) {
    var a = content.querySelector(':scope > .project .value a[href*="/projects/"]');
    var m = a && a.getAttribute('href').match(/\/projects\/([^\/?#]+)/);
    if (m) return decodeURIComponent(m[1]);
    var b = document.body.className.match(/(?:^|\s)project-([^\s]+)/);
    return b ? b[1] : null;
  }

  function issueKey(content, id) {
    return GB.issueKey(projectOf(content), id);
  }

  // ---- due dates: shown on every card, even when 期限日 is not a selected column ----
  function parseDate(s) {
    var m = String(s).match(/^(\d{4})[\/\-.](\d{1,2})[\/\-.](\d{1,2})$/);
    return m ? new Date(+m[1], +m[2] - 1, +m[3]) : null;
  }

  function renderDue(card) {
    var foot = card.querySelector('.gb-card-foot');
    if (!foot || foot.querySelector('.gb-card-due')) return;
    var id = card.getAttribute('data-issue-id');
    var text = dueCache[id];
    if (!text) return;
    var inner = card.querySelector('.hascontextmenu');
    var due = document.createElement('span');
    due.className = 'gb-card-due';
    // the 期限日 column may carry a relative suffix such as "(4日 遅れ)"; the card shows the date only
    var dateText = text.replace(/\s*[(（].*$/, '');
    var d = parseDate(dateText);
    var shown = dateText;
    if (d) {
      var now = new Date();
      if (d.getFullYear() === now.getFullYear()) shown = (d.getMonth() + 1) + '/' + d.getDate();
      var today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
      if (d.getTime() === today.getTime()) due.classList.add('is-today');
    }
    var overdue = inner && inner.classList.contains('overdue');
    if (overdue) due.classList.add('is-overdue');
    due.title = GB.t('board.due', { date: text }) + (overdue && text === dateText ? GB.t('board.overdue') : '');
    var ic = GB.icon('time', 'icon-svg gb-card-due__icon');
    if (ic) due.appendChild(ic);
    var label = document.createElement('span');
    label.textContent = shown;
    due.appendChild(label);
    foot.appendChild(due);
  }

  function loadDueDates(cards) {
    var missing = [];
    var cardById = {};
    cards.forEach(function (card) {
      var id = card.getAttribute('data-issue-id');
      if (!id) return;
      cardById[id] = card;
      if (id in dueCache) { renderDue(card); return; }
      if (!dueRequested[id]) { dueRequested[id] = true; missing.push(id); }
    });
    if (!missing.length || !window.fetch) return;
    var chunks = [];
    for (var i = 0; i < missing.length; i += 150) chunks.push(missing.slice(i, i + 150));
    chunks.forEach(function (ids) {
      // CSV export does not touch the session query, so the user's saved filters stay intact
      var url = '/issues.csv?set_filter=1&f[]=issue_id&op[issue_id]=%3D&v[issue_id][]=' + ids.join(',') +
        '&f[]=status_id&op[status_id]=*&c[]=due_date&encoding=UTF-8';
      fetch(url, { credentials: 'same-origin', headers: { 'X-Requested-With': 'XMLHttpRequest' } })
        .then(function (r) { return r.ok ? r.text() : ''; })
        .then(function (csv) {
          ids.forEach(function (id) { if (!(id in dueCache)) dueCache[id] = ''; });
          csv.split(/\r?\n/).slice(1).forEach(function (line) {
            var m = line.match(/^"?(\d+)"?,"?([^"]*)"?$/);
            if (m) dueCache[m[1]] = m[2].trim();
          });
          ids.forEach(function (id) {
            var c = cardById[id] || document.getElementById('issue-card-' + id);
            if (c) renderDue(c);
          });
        })
        .catch(function () { /* due dates are optional decoration */ });
    });
  }

  // ---- cards ----
  function decorateCard(card, currentGroupBy) {
    if (card.dataset.gbCard) return;
    var content = card.querySelector('.card-content');
    var header = content && content.querySelector(':scope > .header');
    if (!header) return;
    card.dataset.gbCard = '1';
    var inner = card.querySelector('.hascontextmenu');
    var id = card.getAttribute('data-issue-id');

    // line 1: tracker pill + key (DEMO-21, same form as the issue list and detail)
    var link = header.querySelector('a[href*="/issues/"]:not(.js-contextmenu)');
    if (link) {
      var text = link.textContent.trim();
      var tracker = text.replace(/\s*#\d+\s*$/, '');
      var tm = link.className.match(/(?:^|\s)tracker-(\d+)/);
      var pill = document.createElement('span');
      pill.className = 'gb-tracker gb-tracker-' + (tm ? tm[1] : 'x');
      pill.textContent = tracker;
      var key = issueKey(content, id);
      // a narrow column trims the project part of the key, never the number or the tracker pill (refs #35)
      var dash = key.lastIndexOf('-');
      link.textContent = '';
      if (dash > 0) {
        var prefix = document.createElement('span');
        prefix.className = 'gb-issue-key__prefix';
        prefix.textContent = key.slice(0, dash);
        link.appendChild(prefix);
      }
      var num = document.createElement('span');
      num.className = 'gb-issue-key__num';
      num.textContent = key.slice(dash > 0 ? dash : 0);
      link.appendChild(num);
      link.style.setProperty('--gb-key-min', num.textContent.length);
      link.title = key; // the project part may end in "…" in a narrow column
      link.setAttribute('aria-label', tracker + ' ' + key);
      link.classList.add('gb-issue-key');
      header.insertBefore(pill, link);
    }
    var menu = header.querySelector('.js-contextmenu');
    if (menu) {
      // aria-label only: a title tooltip would stay open over the context menu this button opens
      menu.setAttribute('aria-label', menu.getAttribute('title') || GB.t('common.actions'));
      menu.removeAttribute('title');
    }

    // global board: the project becomes one muted line right under the subject
    var project = content.querySelector(':scope > .project');
    var subjectRow = content.querySelector(':scope > .subject');
    if (project) {
      project.classList.add('gb-card-project');
      var pv = project.querySelector('.value');
      if (pv) project.title = GB.t('board.project', { name: pv.textContent.trim() });
      if (subjectRow) subjectRow.insertAdjacentElement('afterend', project);
    }

    // fields represented by the card layout are hidden; any other chosen column stays as a meta row
    SHOWN_FIELDS.forEach(function (f) {
      var row = content.querySelector(':scope > .' + f);
      if (row) row.classList.add('gb-card-hidden');
    });
    var due = fieldValue(content, 'due_date');
    if (content.querySelector(':scope > .due_date')) dueCache[id] = due === '-' ? '' : due;
    else if (card.hasAttribute('data-due-date')) dueCache[id] = card.getAttribute('data-due-date') || '';

    // line 3: assignee avatar + priority + due date
    var foot = document.createElement('div');
    foot.className = 'gb-card-foot';
    var userLink = content.querySelector(':scope > .assigned_to .value a.user, :scope > .assigned_to .value a');
    var name = userLink ? userLink.textContent.trim() : fieldValue(content, 'assigned_to');
    // grouped by 担当者: the swimlane title already shows who it is; unassigned = no avatar at all (§6.8)
    var activeGroup = currentGroupBy !== undefined ? currentGroupBy : groupBy();
    if (content.querySelector(':scope > .assigned_to') && activeGroup !== 'assigned_to' && name && name !== '-') {
      foot.appendChild(avatar(name, GB.t('board.assignee', { name: name })));
    }
    var cls = inner ? inner.className : '';
    var prio = fieldValue(content, 'priority');
    var level = /\bpriority-(high\d*|highest)\b/.test(cls) ? 'high' : /\bpriority-(low\d*|lowest)\b/.test(cls) ? 'low' : 'normal';
    if (prio && prio !== '-') {
      var p = document.createElement('span');
      p.className = 'gb-card-prio';
      p.title = GB.t('board.priority', { name: prio });
      p.textContent = prio;
      prioChip(p, level);
      foot.appendChild(p);
    }
    content.appendChild(foot);
  }

  // ---- column headers: status colour class + tidy add button ----
  function decorateHeaders(table) {
    var ths = table.querySelectorAll('thead tr:first-child th, tr:first-child > th');
    var ids = [];
    table.querySelectorAll('td[data-status-id]').forEach(function (td) {
      var sid = td.getAttribute('data-status-id');
      if (ids.indexOf(sid) === -1) ids.push(sid);
    });
    var offset = ths.length - ids.length;
    ids.forEach(function (sid, i) {
      var th = ths[i + offset];
      if (!th || th.dataset.gbCol) return;
      th.dataset.gbCol = '1';
      th.classList.add('gb-col-head', 'gb-col-st-' + sid);
      th.removeAttribute('style'); // older builds wrote the colour inline
      var add = th.querySelector('a.add-issue-card');
      if (add) {
        add.setAttribute('aria-label', GB.t('board.newIssue'));
        add.title = GB.t('board.newIssue');
      }
    });
    table.classList.add('gb-board');
    table.classList.toggle('gb-board--many', ids.length >= 5);
    if (table.querySelector('tr.group')) table.classList.add('gb-board--grouped');
  }

  function headName(th) {
    return Array.prototype.filter.call(th.childNodes, function (n) { return n.nodeType === 3; })
      .map(function (n) { return n.nodeValue; }).join('').trim();
  }

  // ---- cell headings (status name + cards in this cell) ----
  // Shown only on phones in grouped mode, where every lane lists its statuses one under another (the column
  // header row is not shown there). Counts are refreshed on every pass, since drag & drop moves cards.
  function decorateCells(table) {
    var names = {};
    var ths = table.querySelectorAll('thead th.gb-col-head');
    Array.prototype.forEach.call(ths, function (th) {
      var st = th.className.match(/(?:^|\s)gb-col-st-(\d+)/);
      if (st) names[st[1]] = headName(th);
    });
    table.querySelectorAll('td.issue-card-receiver[data-status-id]').forEach(function (td) {
      var sid = td.getAttribute('data-status-id');
      td.classList.add('gb-col-st-' + sid);
      var n = td.querySelectorAll('.issue-cards > .issue-card:not(.add-issue-card)').length;
      var head = td.querySelector(':scope > .gb-cell-head');
      if (!head) {
        head = document.createElement('div');
        head.className = 'gb-cell-head';
        var name = document.createElement('span');
        name.className = 'gb-cell-head__name';
        var count = document.createElement('span');
        count.className = 'gb-cell-head__count';
        head.appendChild(name);
        head.appendChild(count);
        td.insertBefore(head, td.firstChild);
      }
      var label = names[sid] || '';
      if (head.firstChild.textContent !== label) head.firstChild.textContent = label;
      if (head.lastChild.textContent !== String(n)) head.lastChild.textContent = String(n);
    });
  }

  // ---- swimlanes (group_by): avatar in front of user names ----
  function decorateGroups(table) {
    table.querySelectorAll('tr.group > td').forEach(function (td) {
      if (td.dataset.gbGroup) return;
      td.dataset.gbGroup = '1';
      var name = td.querySelector('.name');
      var user = name && name.querySelector('a.user');
      if (user) {
        name.insertBefore(avatar(user.textContent.trim()), name.firstChild);
      } else if (name && groupBy() === 'assigned_to') {
        // unassigned lane: core prints "(空)"; use the cards' wording
        Array.prototype.forEach.call(name.childNodes, function (n) {
          if (n.nodeType === 3 && /[(（]\s*(空|blank)\s*[)）]/i.test(n.nodeValue)) {
            var t = document.createElement('span');
            t.className = 'gb-lane-empty';
            t.textContent = GB.t('issues.noAssignee');
            name.replaceChild(t, n);
          }
        });
        // no placeholder circle in front: the issue list's group heading has none either
      }
      var exp = td.querySelector('.expander');
      if (exp && !exp.hasAttribute('role')) {
        exp.setAttribute('role', 'button');
        exp.setAttribute('tabindex', '0');
        exp.setAttribute('aria-label', GB.t('board.collapse'));
        exp.addEventListener('keydown', function (e) {
          if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); exp.click(); }
        });
      }
    });
  }

  // ---- new-card modal: wider dialog (DESIGN.md §2.16, 720px) ----
  // Keyboard order must match the visual order, so the subject row is moved to the top of the
  // attribute grid and the private flag to the end in the DOM (re-applied after the plugin re-renders
  // the form when プロジェクト / トラッカー changes).
  function orderModalFields(content) {
    var subject = content.querySelector('#issue_subject');
    var subjectP = subject && subject.closest('p');
    var grid = subjectP && subjectP.parentElement;
    if (!grid) return;
    if (grid.firstElementChild !== subjectP) grid.insertBefore(subjectP, grid.firstElementChild);
    var priv = grid.querySelector(':scope > #issue_is_private_wrap');
    if (priv && grid.lastElementChild !== priv) grid.appendChild(priv);
    // footer: キャンセル is shown left of 作成, so it comes first in the DOM too
    var buttons = content.querySelector('form > p.buttons');
    var submit = buttons && buttons.querySelector(':scope > input[type=submit]');
    var cancel = buttons && buttons.querySelector(':scope > a');
    if (submit && cancel && (submit.compareDocumentPosition(cancel) & Node.DOCUMENT_POSITION_FOLLOWING)) {
      buttons.insertBefore(cancel, submit);
    }
    if (!subject.dataset.gbSubject) {
      subject.dataset.gbSubject = '1';
      var label = content.querySelector('label[for="issue_subject"]');
      var word = label ? label.textContent.replace(/[*＊\s]/g, '') : '';
      subject.setAttribute('placeholder', GB.t('board.enterField', { field: word || GB.t('board.subject') }));
      // the plugin posts to the full issue form on errors; catch the common empty-subject case here
      subject.setAttribute('required', 'required');
    }
  }

  // Same field decorations as the full issue form (55-issue-form.js), which leaves this dialog alone:
  // the status row carries data-status for its colour dot and the tracker row data-tracker for its
  // colour bar (the blank option 「未設定」 is C-form: js/15-c-form.js).
  function markSelectRow(select) {
    var row = select.closest('p');
    if (!row) return;
    row.setAttribute(select.id === 'issue_status_id' ? 'data-status' : 'data-tracker', select.value || '');
  }

  function decorateModalFields(content) {
    ['issue_status_id', 'issue_tracker_id'].forEach(function (id) {
      var select = content.querySelector('select#' + id);
      if (select) markSelectRow(select);
    });
  }

  // Tab from the last control wraps to the first one. jQuery UI's dialog does this too; this is a fallback
  // that only acts when focus did not move (e.g. its first :tabbable could not take focus).
  function tabbables(root) {
    return Array.prototype.filter.call(
      root.querySelectorAll('a[href], button:not([disabled]), input:not([type=hidden]):not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])'),
      function (el) { return el.tabIndex >= 0 && el.getClientRects().length > 0 && getComputedStyle(el).visibility !== 'hidden'; }
    );
  }

  function keepFocus(dlg, e) {
    if (e.key !== 'Tab') return;
    var list = tabbables(dlg);
    if (!list.length) return;
    var target = e.target;
    var edge = e.shiftKey ? list[0] : list[list.length - 1];
    if (target !== edge) return;
    var to = e.shiftKey ? list[list.length - 1] : (dlg.querySelector('#issue_subject') || list[0]);
    setTimeout(function () {
      if (document.activeElement === target || !dlg.contains(document.activeElement)) to.focus();
    }, 20);
  }

  function sizeModal() {
    var content = document.getElementById('new-issue-card-modal');
    if (!content || !window.jQuery) return;
    var $c = jQuery(content);
    if (!$c.hasClass('ui-dialog-content')) return;
    orderModalFields(content);
    decorateModalFields(content);
    if (content.dataset.gbModal) return;
    content.dataset.gbModal = '1';
    // the content element survives the plugin's form re-renders, so one delegated listener is enough
    content.addEventListener('change', function (e) {
      var t = e.target;
      if (!t || t.tagName !== 'SELECT') return;
      if (t.id === 'issue_status_id' || t.id === 'issue_tracker_id') markSelectRow(t);
    });
    var dlg = content.closest('.ui-dialog');
    if (dlg) {
      dlg.classList.add('gb-card-modal');
      dlg.addEventListener('keydown', function (e) { keepFocus(dlg, e); });
    }
    try {
      $c.dialog('option', 'width', Math.min(720, window.innerWidth - 32));
      $c.dialog('option', 'position', { my: 'center', at: 'center', of: window });
    } catch (e) { /* dialog not ready; CSS still applies */ }
    var subject = content.querySelector('#issue_subject');
    if (subject) setTimeout(function () { subject.focus(); }, 0);
  }

  // ---- horizontal overflow cue: fade on the side that can still scroll ----
  function watchScroll(table) {
    var scroller = table.closest('.autoscroll');
    var form = scroller && scroller.parentElement;
    if (!scroller || !form || scroller.dataset.gbScroll) return;
    scroller.dataset.gbScroll = '1';
    form.classList.add('gb-board-frame');
    var update = function () {
      var max = scroller.scrollWidth - scroller.clientWidth;
      form.classList.toggle('gb-board-frame--more-left', scroller.scrollLeft > 2);
      form.classList.toggle('gb-board-frame--more-right', max - scroller.scrollLeft > 2);
    };
    scroller.addEventListener('scroll', update, { passive: true });
    window.addEventListener('resize', update);
    update();

    // size the scroller to the space left below it, so its bottom edge and horizontal scrollbar are on screen
    // and the page itself does not scroll as well (one scrollbar, not two). --gb-board-after is the natural
    // space that follows the board (paddings, borders and margins of its ancestors plus the footer, which is
    // reserved too so the page fits the window exactly); it is summed from styles because #main is stretched
    // to the viewport and would report the stretch as space.
    var setVar = function (name, px) {
      var val = Math.max(0, Math.round(px)) + 'px';
      if (scroller.style.getPropertyValue(name) !== val) scroller.style.setProperty(name, val);
    };
    var num = function (v) { return parseFloat(v) || 0; };
    var trailing = function () {
      var sum = 0;
      for (var node = scroller; node && node !== document.body; node = node.parentElement) {
        var cs = getComputedStyle(node);
        if (cs.display !== 'inline') sum += num(cs.marginBottom);
        var bottom = node.getBoundingClientRect().bottom;
        for (var sib = node.nextElementSibling; sib; sib = sib.nextElementSibling) {
          var ss = getComputedStyle(sib);
          if (ss.display === 'none' || ss.position === 'absolute' || ss.position === 'fixed') continue;
          if (sib.getBoundingClientRect().top < bottom - 1) continue; // beside the board, not below it
          sum += sib.offsetHeight + num(ss.marginTop) + num(ss.marginBottom);
        }
        var parent = node.parentElement;
        if (parent && parent !== document.body) {
          var ps = getComputedStyle(parent);
          sum += num(ps.paddingBottom) + num(ps.borderBottomWidth);
        }
      }
      return sum;
    };
    var place = function () {
      setVar('--gb-board-top', scroller.getBoundingClientRect().top + window.scrollY);
      setVar('--gb-board-after', trailing());
      update();
    };
    var queued = false;
    var later = function () {
      if (queued) return;
      queued = true;
      requestAnimationFrame(function () { queued = false; place(); });
    };
    window.addEventListener('resize', later);
    window.addEventListener('load', later);
    // filter / option sections toggle above the board
    document.addEventListener('click', function (e) {
      if (e.target.closest && e.target.closest('#query_form legend, #query_form .toggle-multiselect, #query_form .add_filter, #query_form input[type=checkbox]')) {
        later();
        setTimeout(later, 250);
      }
    });
    document.addEventListener('change', function (e) {
      if (e.target.closest && e.target.closest('#query_form')) later();
    });
    if (window.ResizeObserver) {
      // anything above the board that changes height (filter card, page header)
      var ro = new ResizeObserver(later);
      ['query_form', 'header', 'top-menu'].forEach(function (idName) {
        var el = document.getElementById(idName);
        if (el) ro.observe(el);
      });
      Array.prototype.forEach.call(document.querySelectorAll('#content > *'), function (el) {
        if (el !== form && !el.contains(form)) ro.observe(el);
      });
    }
    place();
    later();
  }

  // ---- grouped: only the lane in view keeps its title pinned under the column headers ----
  // Every lane title used to be sticky on its own, so a lane that had scrolled away left its title pinned
  // right above the next lane's title (two titles, one of them for cards no longer shown). Now only the lane
  // crossing the header line is pinned, and the next title pushes it up and out as it arrives.
  var laneState = { table: null, raf: 0 };

  function updateLanes() {
    laneState.raf = 0;
    var table = laneState.table;
    if (!table || !table.isConnected) return;
    var scroller = table.closest('.autoscroll');
    if (!scroller) return;
    var rows = table.querySelectorAll(':scope > tbody > tr.group');
    var headH = table.tHead ? table.tHead.offsetHeight : 0;
    var base = scroller.getBoundingClientRect().top - scroller.scrollTop;
    var tops = Array.prototype.map.call(rows, function (tr) { return tr.getBoundingClientRect().top - base; });
    var line = scroller.scrollTop + headH;
    Array.prototype.forEach.call(rows, function (tr, i) {
      var td = tr.firstElementChild;
      if (!td) return;
      var next = i + 1 < tops.length ? tops[i + 1] : Infinity;
      var pinned = tops[i] <= line + 0.5 && next > line + 0.5;
      td.classList.toggle('gb-lane-pinned', pinned);
      if (pinned) {
        var top = Math.min(headH, next - scroller.scrollTop - td.offsetHeight);
        var val = Math.round(top) + 'px';
        if (td.style.getPropertyValue('--gb-lane-top') !== val) td.style.setProperty('--gb-lane-top', val);
      }
    });
  }

  function queueLanes() {
    if (!laneState.raf) laneState.raf = requestAnimationFrame(updateLanes);
  }

  function pinLanes(table) {
    if (!table.classList.contains('gb-board--grouped')) return;
    var scroller = table.closest('.autoscroll');
    if (!scroller) return;
    laneState.table = table;
    if (!scroller.dataset.gbLanes) {
      scroller.dataset.gbLanes = '1';
      scroller.addEventListener('scroll', queueLanes, { passive: true });
      window.addEventListener('resize', queueLanes);
      // a lane folded or unfolded moves every title below it
      table.addEventListener('click', function (e) {
        if (e.target.closest && e.target.closest('tr.group .expander')) queueLanes();
      });
    }
    queueLanes();
  }

  // ---- phones: column headers stay readable while the page scrolls ----
  // On phones the page scrolls (not the board), so the real header row cannot be sticky inside the sideways
  // scroller. A copy of the header row is pinned under the top bar once the real one goes under it, and slides
  // sideways with the board, so the status of the column in view is always shown.
  var heads = null; // { bar, track, table, scroller }

  function topInset() {
    var bottom = 0;
    ['top-menu'].forEach(function (idName) {
      var el = document.getElementById(idName);
      if (!el) return;
      var pos = getComputedStyle(el).position;
      if (pos === 'sticky' || pos === 'fixed') bottom = Math.max(bottom, el.getBoundingClientRect().bottom);
    });
    return Math.max(0, Math.round(bottom));
  }

  function phoneQuery() { return GB.media('phone'); }

  function syncHeads() {
    if (!heads) return;
    var mq = phoneQuery();
    var table = heads.table;
    if (!mq || !mq.matches || !table.isConnected || !table.tHead) {
      heads.bar.classList.remove('is-shown');
      return;
    }
    var top = topInset();
    var head = table.tHead.getBoundingClientRect();
    var rect = table.getBoundingClientRect();
    var show = head.top < top - 0.5 && rect.bottom > top + head.height + 24;
    heads.bar.style.setProperty('--gb-heads-top', top + 'px');
    heads.track.style.transform = 'translateX(' + (-heads.scroller.scrollLeft) + 'px)';
    heads.bar.classList.toggle('is-shown', show);
  }

  function buildHeads() {
    if (!heads) return;
    var mq = phoneQuery();
    if (!mq || !mq.matches) {
      heads.bar.classList.remove('is-shown');
      return;
    }
    var track = heads.track;
    var table = heads.table;
    while (track.firstChild) track.removeChild(track.firstChild);
    track.style.width = table.offsetWidth + 'px';
    Array.prototype.forEach.call(table.querySelectorAll('thead th'), function (th) {
      var col = document.createElement('div');
      col.className = 'gb-board-heads__col';
      var st = th.className.match(/(?:^|\s)(gb-col-st-\d+)/);
      if (st) col.classList.add(st[1]);
      col.style.left = th.offsetLeft + 'px';
      col.style.width = th.offsetWidth + 'px';
      var name = document.createElement('span');
      name.className = 'gb-board-heads__name';
      name.textContent = Array.prototype.filter.call(th.childNodes, function (n) { return n.nodeType === 3; })
        .map(function (n) { return n.nodeValue; }).join('').trim();
      col.appendChild(name);
      var badge = th.querySelector('.badge-count');
      if (badge) {
        var count = document.createElement('span');
        count.className = 'gb-board-heads__count';
        count.textContent = badge.textContent.trim();
        col.appendChild(count);
      }
      track.appendChild(col);
    });
    syncHeads();
  }

  function phoneHeads(table) {
    var scroller = table.closest('.autoscroll');
    var form = scroller && scroller.parentElement;
    if (!scroller || !form) return;
    if (!heads || heads.table !== table) {
      var bar = form.querySelector(':scope > .gb-board-heads');
      if (!bar) {
        bar = document.createElement('div');
        bar.className = 'gb-board-heads';
        bar.setAttribute('aria-hidden', 'true'); // a visual copy; the real header row stays in the table
        var view = document.createElement('div');
        view.className = 'gb-board-heads__view';
        var track = document.createElement('div');
        track.className = 'gb-board-heads__track';
        view.appendChild(track);
        bar.appendChild(view);
        form.insertBefore(bar, scroller);
      }
      heads = { bar: bar, track: bar.querySelector('.gb-board-heads__track'), table: table, scroller: scroller };
      if (!scroller.dataset.gbHeads) {
        scroller.dataset.gbHeads = '1';
        scroller.addEventListener('scroll', syncHeads, { passive: true });
        // the columns are measured once the stylesheets have sized them (the first pass can run before that,
        // which left the copy with 85px columns far off to the left)
        if (window.ResizeObserver) {
          new ResizeObserver(function () {
            var mq2 = phoneQuery();
            if (mq2 && mq2.matches) requestAnimationFrame(buildHeads);
          }).observe(table);
        }
        window.addEventListener('load', function () { requestAnimationFrame(buildHeads); });
      }
      if (!document.body.dataset.gbHeads) {
        document.body.dataset.gbHeads = '1';
        window.addEventListener('scroll', syncHeads, { passive: true });
        window.addEventListener('resize', function () { requestAnimationFrame(buildHeads); });
        var mq = phoneQuery();
        if (mq && mq.addEventListener) mq.addEventListener('change', buildHeads);
      }
    }
    buildHeads();
  }

  // ---- drag: dashed slot where the card was (the plugin moves the card itself, no placeholder element) ----
  function watchDrag() {
    if (document.body.dataset.gbDrag || !window.jQuery) return;
    document.body.dataset.gbDrag = '1';
    jQuery(document).on('dragstart.gbBoard', '.issue-card', function () {
      var card = this;
      var list = card.parentElement;
      if (!list || !list.classList.contains('issue-cards')) return;
      var old = list.querySelector(':scope > .gb-drag-ghost');
      if (old) old.remove();
      var ghost = document.createElement('div');
      ghost.className = 'gb-drag-ghost';
      ghost.setAttribute('aria-hidden', 'true');
      // the card is position:relative; its slot is its offset minus any relative shift left from an earlier drag
      ghost.style.left = (card.offsetLeft - (parseFloat(card.style.left) || 0)) + 'px';
      ghost.style.top = (card.offsetTop - (parseFloat(card.style.top) || 0)) + 'px';
      ghost.style.width = card.offsetWidth + 'px';
      ghost.style.height = card.offsetHeight + 'px';
      list.appendChild(ghost);
    });
    jQuery(document).on('dragstop.gbBoard', '.issue-card', function () {
      document.querySelectorAll('.issue-cards > .gb-drag-ghost').forEach(function (g) { g.remove(); });
    });
  }

  // ---- description preview (subject hover): same key as the card, no empty divider when there is no text ----
  function decoratePreview() {
    var box = document.querySelector('#issue_panel_issue_description .issue');
    if (!box || box.dataset.gbPreview) return;
    box.dataset.gbPreview = '1';
    var link = box.querySelector('.subject a.issue');
    var m = link && link.textContent.trim().match(/^#(\d+)$/);
    if (m) {
      var card = document.querySelector('.issue-card[data-issue-id="' + m[1] + '"] .card-content');
      link.textContent = card ? issueKey(card, m[1]) : issueKey(document.body, m[1]);
      var next = link.nextSibling;
      if (next && next.nodeType === 3) next.nodeValue = next.nodeValue.replace(/^\s*:\s*/, ' ');
    }
    var wiki = box.querySelector('.description .wiki');
    var empty = !wiki || !wiki.textContent.trim() && !wiki.querySelector('img, table');
    // no description: CSS hides the whole box (it would only repeat the card's key and subject)
    box.classList.toggle('gb-preview--no-desc', empty);
    if (!empty && m) placePreview(box.parentElement, document.querySelector('.issue-card[data-issue-id="' + m[1] + '"]'));
  }

  // The plugin puts the preview 16px above the hovered subject and 90px left of it, which covers the card's own
  // first line (tracker, key) and the column to its left. It goes under the card instead, left edges aligned,
  // or above the card when there is no room below; never over the card itself.
  function placePreview(holder, card) {
    if (!holder || !card || !window.jQuery) return;
    var r = card.getBoundingClientRect();
    var w = holder.offsetWidth;
    var h = holder.offsetHeight;
    var gap = 8;
    var vw = document.documentElement.clientWidth;
    var vh = window.innerHeight;
    var left = Math.max(16, Math.min(r.left, vw - w - 16));
    var top = r.bottom + gap;
    if (top + h > vh - gap && r.top - gap - h >= gap) top = r.top - gap - h;
    jQuery(holder).offset({ left: left + window.scrollX, top: top + window.scrollY });
  }

  // the plugin fills the preview box outside jQuery's ajax events, so watch the box itself
  function watchPreview() {
    var holder = document.getElementById('issue_panel_issue_description');
    if (!holder || holder.dataset.gbWatch) return;
    holder.dataset.gbWatch = '1';
    GB.observe(holder, { childList: true }, decoratePreview);
    decoratePreview();
  }

  // ---- keyboard move: 「ステータスを変更」 menu on every card (refs #11) ----
  // Drag & drop needs a pointer. This button lists the other status columns of the card's own row (the same
  // targets a drop allows) and moves the card with the plugin's own request, so workflow checks and the
  // re-render of the columns are exactly those of a drop.
  var moveMenu = null;     // the open menu, if any
  var moveFocus = null;    // issue id whose button gets focus back after the board re-renders

  // ⇄ (Tabler "arrows-left-right", same stroke style as Redmine's sprite): "move between columns", unlike the
  // → that marks 通常 priority on the same card
  var moveIconTpl = null;
  function moveIcon() {
    if (!moveIconTpl) {
      var ns = 'http://www.w3.org/2000/svg';
      var svg = document.createElementNS(ns, 'svg');
      svg.setAttribute('class', 'icon-svg');
      svg.setAttribute('viewBox', '0 0 24 24');
      svg.setAttribute('aria-hidden', 'true');
      ['M21 17H3', 'M6 10L3 7l3-3', 'M3 7h18', 'M18 20l3-3-3-3'].forEach(function (d) {
        var path = document.createElementNS(ns, 'path');
        path.setAttribute('d', d);
        svg.appendChild(path);
      });
      moveIconTpl = svg;
    }
    return moveIconTpl.cloneNode(true);
  }

  function statusCells(card) {
    var td = card.closest('td.issue-card-receiver');
    var row = td && td.parentNode;
    if (!row) return [];
    return Array.prototype.filter.call(row.children, function (c) {
      return c.matches && c.matches('td.issue-card-receiver[data-status-id]');
    });
  }

  // the status a card is in = the status column (cell) holding it
  function cardStatus(card) {
    var td = card.closest('td.issue-card-receiver[data-status-id]');
    return td ? td.getAttribute('data-status-id') : card.getAttribute('data-status-id');
  }

  function cellName(td) {
    var n = td.querySelector(':scope > .gb-cell-head .gb-cell-head__name');
    return n ? n.textContent.trim() : '';
  }

  function cardKey(card) {
    var k = card.querySelector('a.gb-issue-key');
    return k ? k.textContent.trim() : '#' + card.getAttribute('data-issue-id');
  }

  // the live region must exist before its text changes, or screen readers miss the first announcement
  function liveRegion() {
    var live = document.getElementById('gb-board-live');
    if (!live) {
      live = document.createElement('div');
      live.id = 'gb-board-live';
      live.className = 'gb-sr-only';
      live.setAttribute('role', 'status');
      document.body.appendChild(live);
    }
    return live;
  }

  function announce(text) {
    var live = liveRegion();
    live.textContent = '';
    setTimeout(function () { live.textContent = text; }, 50);
  }

  function closeMoveMenu(restore) {
    if (!moveMenu) return;
    var btn = moveMenu.gbButton;
    // focus inside the menu (Tab, scroll, resize) would fall back to <body> once the menu is gone
    if (moveMenu.contains(document.activeElement)) restore = true;
    moveMenu.remove();
    moveMenu = null;
    document.removeEventListener('mousedown', outsideMoveMenu, true);
    window.removeEventListener('resize', closeMoveMenuNoFocus);
    document.removeEventListener('scroll', closeMoveMenuNoFocus, true);
    if (btn) {
      btn.setAttribute('aria-expanded', 'false');
      btn.title = GB.t('board.moveTitle');
      if (restore) btn.focus();
    }
  }
  function closeMoveMenuNoFocus() { closeMoveMenu(false); }
  function outsideMoveMenu(e) {
    if (moveMenu && !moveMenu.contains(e.target) && e.target !== moveMenu.gbButton && !moveMenu.gbButton.contains(e.target)) closeMoveMenu(false);
  }

  function moveCard(card, td) {
    var data = { id: card.getAttribute('data-issue-id'), status_id: td.getAttribute('data-status-id') };
    var pm = location.pathname.match(/\/projects\/([^/]+)\/issues_panel/);
    if (pm) data.project_id = decodeURIComponent(pm[1]);
    if (td.hasAttribute('data-group-key')) data.group_key = td.getAttribute('data-group-key');
    if (td.hasAttribute('data-group-value')) data.group_value = td.getAttribute('data-group-value');
    var key = cardKey(card), name = cellName(td), id = data.id;
    var from = card.closest('td.issue-card-receiver');
    var targetCellId = td.id, fromCellId = from ? from.id : td.id;
    // same URL the plugin's drop handler uses, below Redmine's sub-URI if there is one
    var root = location.pathname.replace(/\/(?:projects\/[^/]+\/)?issues_panel\/?$/, '');
    moveFocus = id;
    jQuery.ajax({ url: root + '/move_issue_card.js', type: 'put', data: data, dataType: 'script' })
      .done(function () {
        var moved = document.getElementById('issue-card-' + id);
        // the plugin removes the card and re-renders the target cell; a card the current query no longer shows
        // is simply gone, which is still a successful move (a refused one is put back in its old cell)
        var ok = moved ? cardStatus(moved) === data.status_id : true;
        // a refusal the server explains (workflow, permissions) already shows the plugin's own alert
        announce(ok ? GB.t('board.moved', { key: key, status: name }) : GB.t('board.moveFailed', { key: key }));
      })
      .fail(function () {
        announce(GB.t('board.moveFailed', { key: key }));
        window.alert(GB.t('board.moveFailedReload', { key: key })); // same feedback as the plugin's drop
      })
      .always(function () {
        // the plugin re-renders the cells; our ajaxComplete pass rebuilds the buttons, then focus returns
        setTimeout(function () {
          var btn = document.querySelector('#issue-card-' + id + ' .gb-card-move');
          // card no longer on the board: land on the target column's first card, else its original column's
          if (!btn) btn = document.querySelector('#' + CSS.escape(targetCellId) + ' .gb-card-move') ||
            document.querySelector('#' + CSS.escape(fromCellId) + ' .gb-card-move');
          if (btn && moveFocus === id) btn.focus();
          moveFocus = null;
        }, 0);
      });
  }

  function openMoveMenu(btn, card) {
    closeMoveMenu(false);
    var current = cardStatus(card);
    var cells = statusCells(card);
    var menu = document.createElement('div');
    menu.className = 'gb-move-menu';
    menu.setAttribute('role', 'menu');
    menu.setAttribute('aria-label', GB.t('board.moveMenu', { key: cardKey(card) }));
    menu.gbButton = btn;
    var items = [];
    cells.forEach(function (td) {
      var sid = td.getAttribute('data-status-id');
      var item = document.createElement('button');
      item.type = 'button';
      item.className = 'gb-move-menu__item gb-col-st-' + sid;
      item.setAttribute('role', 'menuitemradio');
      item.setAttribute('aria-checked', sid === current ? 'true' : 'false');
      item.tabIndex = -1;
      var dot = document.createElement('span');
      dot.className = 'gb-move-menu__dot';
      dot.setAttribute('aria-hidden', 'true');
      var label = document.createElement('span');
      label.textContent = cellName(td);
      item.appendChild(dot);
      item.appendChild(label);
      if (sid === current) {
        var check = GB.icon('checked', 'icon-svg gb-move-menu__check');
        if (check) item.appendChild(check);
      }
      item.addEventListener('click', function () {
        closeMoveMenu(sid === current);
        if (sid !== current) moveCard(card, td);
      });
      menu.appendChild(item);
      items.push(item);
    });
    if (!items.length) return;
    menu.addEventListener('keydown', function (e) {
      var i = items.indexOf(document.activeElement);
      var next = null;
      if (e.key === 'ArrowDown') next = items[(i + 1) % items.length];
      else if (e.key === 'ArrowUp') next = items[(i - 1 + items.length) % items.length];
      else if (e.key === 'Home') next = items[0];
      else if (e.key === 'End') next = items[items.length - 1];
      else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); closeMoveMenu(true); return; }
      else if (e.key === 'Tab') { closeMoveMenu(true); return; } // focus back on the button, then Tab moves on from it
      if (next) { e.preventDefault(); next.focus(); }
    });
    document.body.appendChild(menu);
    var r = btn.getBoundingClientRect();
    var top = r.bottom + window.scrollY + 4;
    var left = Math.min(r.right - menu.offsetWidth, window.innerWidth - menu.offsetWidth - 8) + window.scrollX;
    if (r.bottom + menu.offsetHeight + 8 > window.innerHeight && r.top > menu.offsetHeight + 8) top = r.top + window.scrollY - menu.offsetHeight - 4;
    menu.style.top = top + 'px';
    menu.style.left = Math.max(8 + window.scrollX, left) + 'px';
    moveMenu = menu;
    btn.setAttribute('aria-expanded', 'true');
    btn.removeAttribute('title'); // the tooltip would sit over the menu
    document.addEventListener('mousedown', outsideMoveMenu, true);
    window.addEventListener('resize', closeMoveMenuNoFocus);
    // the menu is placed on the page, so any scroll (window or the board's own scroller) would detach it
    document.addEventListener('scroll', closeMoveMenuNoFocus, true);
    var start = items.filter(function (it) { return it.getAttribute('aria-checked') === 'true'; })[0] || items[0];
    start.focus({ preventScroll: true });
  }

  function bindMoveDelegation(table) {
    if (!table || table.dataset.gbMoveDelegated) return;
    table.dataset.gbMoveDelegated = '1';
    // Capture phase stops mousedown before it reaches the card's jQuery UI draggable listener
    table.addEventListener('mousedown', function (e) {
      if (e.target && e.target.closest && e.target.closest('.gb-card-move')) e.stopPropagation();
    }, true);
    table.addEventListener('click', function (e) {
      var btn = e.target && e.target.closest && e.target.closest('.gb-card-move');
      if (!btn) return;
      var card = btn.closest('.issue-card[data-issue-id]');
      if (!card) return;
      e.preventDefault();
      e.stopPropagation();
      if (moveMenu && moveMenu.gbButton === btn) closeMoveMenu(true);
      else openMoveMenu(btn, card);
    });
    table.addEventListener('keydown', function (e) {
      if (e.key !== 'ArrowDown' && e.key !== 'ArrowUp') return;
      var btn = e.target && e.target.closest && e.target.closest('.gb-card-move');
      if (!btn) return;
      var card = btn.closest('.issue-card[data-issue-id]');
      if (!card) return;
      e.preventDefault();
      openMoveMenu(btn, card);
    });
  }

  function addMoveButton(card, header, statusName, moveTitle) {
    if (header.querySelector('.gb-card-move')) return;
    var btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'gb-card-move';
    btn.setAttribute('aria-haspopup', 'menu');
    btn.setAttribute('aria-expanded', 'false');
    btn.setAttribute('aria-label', GB.t('board.moveLabel', { status: statusName }));
    btn.title = moveTitle;
    btn.appendChild(moveIcon());
    var menuBtn = header.querySelector('.js-contextmenu');
    header.insertBefore(btn, menuBtn || null);
  }

  function decorateMoveButtons(root) {
    if (moveMenu && !document.body.contains(moveMenu.gbButton)) closeMoveMenu(false);
    var hasAnyCard = false;
    var moveTitle = GB.t('board.moveTitle');
    (root || document).querySelectorAll('table.issues-panel').forEach(function (table) {
      bindMoveDelegation(table);
      table.querySelectorAll('tr').forEach(function (row) {
        var cells = Array.prototype.filter.call(row.children, function (c) {
          return c.matches && c.matches('td.issue-card-receiver[data-status-id]');
        });
        if (cells.length < 2) return;
        cells.forEach(function (td) {
          var statusName = cellName(td);
          td.querySelectorAll('.issue-card[data-issue-id]').forEach(function (card) {
            hasAnyCard = true;
            var header = card.querySelector('.card-content > .header');
            if (header) addMoveButton(card, header, statusName, moveTitle);
          });
        });
      });
    });
    if (hasAnyCard) liveRegion();
  }

  // ---- 「完了も表示」: the plugin shows a column per status the status filter lets through, and the default
  // filter is 未完了 (operator o), so closed statuses never get a column. The checkbox flips that filter between
  // 未完了 and すべて (*) and applies the form like 適用 does; Redmine keeps the query in the session, so the choice
  // sticks for this project until it is changed or cleared. Any other status filter (= / ! / c) is the user's own
  // choice and the checkbox stays out of the way.
  // The state comes from the filter the server rendered this board with (core's inline `addFilter("status_id", …)`),
  // not from the form: Back can restore an edited operator into the form while the board still shows the old one.
  // The form is only the fallback when that script is not found.
  function renderedStatusOp() {
    var found;
    Array.prototype.some.call(document.scripts, function (sc) {
      if (sc.src || sc.text.indexOf('initFilters') < 0) return false;
      var m = /addFilter\(\s*["']status_id["']\s*,\s*["']([^"']*)["']/.exec(sc.text);
      found = m ? m[1] : '';  // initFilters without a status row: no status filter
      return true;
    });
    return found;
  }

  function statusFilterState(form) {
    var op = renderedStatusOp();
    if (op === undefined) {
      var cb = form.querySelector('#cb_status_id');
      var sel = form.querySelector('#operators_status_id');
      op = cb && cb.checked ? (sel ? sel.value : null) : '';
    }
    if (op === '' || op === '*') return 'all';  // no status filter / すべて: every status already has a column
    if (op === 'o') return 'open';
    return null;
  }

  var statusBefore = null;  // the status row as it was before the checkbox last changed it

  function removeStatusFields(form) {
    form.querySelectorAll('input.gb-board-closed-field').forEach(function (h) { h.remove(); });
  }

  function setStatusFilter(form, op) {
    var cb = form.querySelector('#cb_status_id');
    var sel = form.querySelector('#operators_status_id');
    if (!cb || !sel) {
      // no status row yet: core's addFilter fetches the status list first (async), so send the filter as plain fields
      // (drop any left by an earlier try, e.g. a page restored from the back/forward cache, so no stale op wins)
      removeStatusFields(form);
      [['f[]', 'status_id'], ['op[status_id]', op]].forEach(function (nv) {
        var h = document.createElement('input');
        h.type = 'hidden';
        h.className = 'gb-board-closed-field';
        h.name = nv[0];
        h.value = nv[1];
        form.appendChild(h);
      });
      return true;
    }
    statusBefore = { checked: cb.checked, op: sel.value };  // put back if Back restores this page (pageshow below)
    cb.checked = true;
    sel.value = op;
    if (typeof window.toggleFilter === 'function') window.toggleFilter('status_id');  // enables the row's inputs
    if (typeof window.toggleOperator === 'function') window.toggleOperator('status_id');
    return sel.value === op;
  }

  function closedToggle() {
    var form = document.getElementById('query_form');
    var bar = form && form.querySelector('#query_form_with_buttons > p.buttons');
    if (!bar) return;
    var state = statusFilterState(form);
    var wrap = bar.querySelector(':scope > .gb-board-closed');
    if (!state) { if (wrap) wrap.remove(); return; }
    if (!wrap) {
      wrap = document.createElement('label');
      wrap.className = 'gb-board-closed';
      wrap.title = GB.t('board.closedTitle');
      var input = document.createElement('input');
      input.type = 'checkbox';
      input.id = 'gb-board-closed';
      // not a query field: without a name it is never submitted
      wrap.appendChild(input);
      var text = document.createElement('span');
      text.textContent = GB.t('board.closedToggle');
      wrap.appendChild(text);
      bar.appendChild(wrap);
      input.addEventListener('change', function () {
        if (!setStatusFilter(form, input.checked ? '*' : 'o')) { input.checked = !input.checked; return; }
        input.disabled = true;
        if (window.jQuery) window.jQuery(form).trigger('submit');
        else form.submit();
      });
    }
    wrap.querySelector('input').checked = state === 'all';
  }

  // core builds the filter rows in a jQuery ready handler registered after this script: read them once it ran
  // (until then an AJAX re-run must not read the half-built form: no status row would read as すべて)
  var closedQueued = false, closedReady = false;
  function queueClosedToggle() {
    if (closedQueued) { if (closedReady) closedToggle(); return; }
    closedQueued = true;
    var later = function () { window.setTimeout(function () { closedReady = true; closedToggle(); }, 0); };
    if (window.jQuery) window.jQuery(later); else later();
  }

  // Back / Forward can restore the page from the bfcache with the checkbox still disabled mid-submit: re-enable it,
  // drop the hidden fields that submit added and read the (restored) form again
  window.addEventListener('pageshow', function (e) {
    if (!e.persisted || !isBoard()) return;
    var form = document.getElementById('query_form');
    if (form) removeStatusFields(form);
    var cb = form && form.querySelector('#cb_status_id');
    var sel = form && form.querySelector('#operators_status_id');
    if (statusBefore && cb && sel) {
      // the board on screen still shows the old filter: put the row back so the checkbox reads it again
      cb.checked = statusBefore.checked;
      sel.value = statusBefore.op;
      if (typeof window.toggleFilter === 'function') window.toggleFilter('status_id');
    }
    statusBefore = null;
    var input = document.getElementById('gb-board-closed');
    if (input) input.disabled = false;
    if (closedReady) closedToggle();
  });

  function run(root) {
    if (!isBoard()) return;
    queueClosedToggle();
    (root || document).querySelectorAll('table.issues-panel').forEach(function (table) {
      decorateHeaders(table);
      decorateGroups(table);
      decorateCells(table);
      watchScroll(table);
      pinLanes(table);
      phoneHeads(table);
    });
    var cards = Array.prototype.slice.call(document.querySelectorAll('.issue-card[data-issue-id]'));
    // a card node that is new but whose issue was already decorated was re-rendered by AJAX
    // (e.g. a context-menu edit): drop its cached due date so the next batched lookup refreshes it
    cards.forEach(function (card) {
      if (card.dataset.gbCard) return;
      var id = card.getAttribute('data-issue-id');
      if (decorated[id]) { delete dueCache[id]; delete dueRequested[id]; }
      decorated[id] = true;
    });
    var currentGroupBy = groupBy();
    cards.forEach(function (card) { decorateCard(card, currentGroupBy); });
    decorateMoveButtons(root);
    loadDueDates(cards);
    watchPreview();
    sizeModal();
    watchDrag();
  }

  GB.onAjax(run);
})();
