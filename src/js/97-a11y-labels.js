// 97-a11y-labels — accessible names for Redmine core controls that have none (refs #11)
// axe reports these as critical on the main pages. Only names are added; nothing visible changes and a
// control that already has a name (aria-label, aria-labelledby or a <label>) is left alone (except the reaction button, whose name follows its state).
//   - filter rows: the operator select and value fields  → 「ステータスの条件」 / 「ステータスの値」
//   - issue list: row checkboxes → 「DEMO-5 を選択」, the select-all box → its own title
//   - editor textareas without a label (wiki page body)  → 「本文」
//   - activity sidebar user select → the text in front of it (「ユーザー」)
//   - reaction button (icon only) → 「リアクション」 / 「リアクションを取り消す」
(function () {
  var GB = window.GB;
  if (!GB) return;

  function hasName(el) {
    if (el.getAttribute('aria-label') || el.getAttribute('aria-labelledby')) return true;
    if (el.labels && el.labels.length) return true;
    return !!el.closest('label');
  }

  function name(el, text) {
    text = (text || '').replace(/\s+/g, ' ').trim();
    if (text && !hasName(el)) el.setAttribute('aria-label', text);
  }

  function labelFilters(root) {
    root.querySelectorAll('#filters-table .filter, #filters-table tr.filter').forEach(function (row) {
      var label = row.querySelector('.field label, td.field label');
      var field = label ? label.textContent.trim() : '';
      if (!field) return;
      row.querySelectorAll('.operator select, td.operator select').forEach(function (s) { name(s, GB.t('a11y.filterOperator', { field: field })); });
      var values = row.querySelectorAll('.values :is(select, input:not([type=hidden])), td.values :is(select, input:not([type=hidden]))');
      // 「の間」 (between) has two fields: number them so each one has its own name
      values.forEach(function (s, i) {
        name(s, values.length > 1 ? GB.t('a11y.filterValueN', { field: field, n: i + 1 }) : GB.t('a11y.filterValue', { field: field }));
      });
    });
  }

  function labelIssueRows(root) {
    root.querySelectorAll('table.list tr.hascontextmenu td.checkbox input[type=checkbox]').forEach(function (cb) {
      var row = cb.closest('tr');
      var key = row.querySelector('td.id a, a.gb-issue-key');
      var subject = row.querySelector('td.subject a, td.name a');
      var text = key ? key.textContent : subject ? subject.textContent : '';
      if (text) name(cb, GB.t('a11y.selectRow', { key: text.trim() }));
    });
    var all = root.querySelector('#check_all');
    if (all) name(all, all.title || GB.t('a11y.selectAll'));
  }

  function labelEditors(root) {
    root.querySelectorAll('textarea.wiki-edit').forEach(function (t) { name(t, GB.t('a11y.body')); });
  }

  function labelSidebarSelects(root) {
    root.querySelectorAll('#sidebar p > select, #sidebar form select').forEach(function (s) {
      var p = s.parentNode;
      var text = Array.prototype.filter.call(p.childNodes, function (n) { return n.nodeType === 3; })
        .map(function (n) { return n.nodeValue; }).join('');
      name(s, text);
    });
  }

  function labelReactions(root) {
    root.querySelectorAll('a.reaction-button').forEach(function (a) {
      // a link (data-method), so no aria-pressed: the name says what activating it does. aria-label replaces
      // the link's content, so the visible count is kept in the name
      var count = (a.textContent || '').replace(/\s+/g, ' ').trim();
      var label = GB.t(a.classList.contains('reacted') ? 'a11y.unreact' : 'a11y.reaction');
      a.setAttribute('aria-label', count ? label + ' ' + count : label);
    });
  }

  function run() {
    labelFilters(document);
    labelIssueRows(document);
    labelEditors(document);
    labelSidebarSelects(document);
    labelReactions(document);
  }

  GB.ready(run);
  // core builds the filter rows in its own DOM-ready handler, which may run after ours
  window.addEventListener('load', run);
  GB.onAjax(run);
  // 「フィルタを追加」 builds the new row synchronously in core's own change handler, outside any AJAX
  document.addEventListener('change', function (e) {
    if (e.target && e.target.id === 'add_filter_select') setTimeout(function () { labelFilters(document); }, 0);
  });
})();
