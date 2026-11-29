// 01-i18n: wording for every string the theme adds to the page (DESIGN.md §4.4).
// Public API (add only, never change signatures):
//   GB.t(key, vars?)        -> the string for key in the page language; vars fill %{name} placeholders
//   GB.tScope(prefix)       -> object whose properties read GB.t(prefix + '.' + name) when accessed
//   GB.lang()               -> dictionary language in use ('ja' or 'en', or one added with GB.i18n.add)
//   GB.i18n.add(lang, dict) -> add / override strings for a language ({ 'wiki.split': '...' })
// Language: <html lang> (Redmine writes the user's language there). Unknown languages use English.
// The redmine_greenboard plugin can override any key from Rails i18n (gb_js.* -> gb-data "i18n").
// Lookup order: plugin override -> page language -> English -> Japanese -> the key itself.
(function () {
  var GB = window.GB = window.GB || {};
  var dicts = { ja: {}, en: {} };

  function pageLang() {
    var raw = String((document.documentElement && document.documentElement.lang) || 'en').toLowerCase();
    if (dicts[raw]) return raw;
    var base = raw.split(/[-_]/)[0];
    return dicts[base] ? base : 'en';
  }

  // gb-data is printed by the plugin's html head hook, after theme.js: read it on first use once present.
  var overrides = null;
  function serverStrings() {
    if (overrides) return overrides;
    var el = document.getElementById('gb-data');
    if (!el) return null;
    var data = null;
    try { data = JSON.parse(el.textContent); } catch (e) { data = null; }
    overrides = (data && data.i18n && typeof data.i18n === 'object') ? data.i18n : {};
    return overrides;
  }

  function fill(str, vars) {
    if (!vars) return str;
    return str.replace(/%\{(\w+)\}/g, function (m, name) {
      return Object.prototype.hasOwnProperty.call(vars, name) ? String(vars[name]) : m;
    });
  }

  function has(obj, key) { return !!obj && Object.prototype.hasOwnProperty.call(obj, key) && typeof obj[key] === 'string'; }

  GB.lang = pageLang;

  GB.t = function (key, vars) {
    var srv = serverStrings();
    if (has(srv, key)) return fill(srv[key], vars);
    var lang = pageLang();
    var order = [lang, 'en', 'ja'];
    for (var i = 0; i < order.length; i++) {
      if (has(dicts[order[i]], key)) return fill(dicts[order[i]][key], vars);
    }
    return key;
  };

  GB.tScope = function (prefix) {
    var scope = {};
    var names = {};
    Object.keys(dicts.ja).concat(Object.keys(dicts.en)).forEach(function (k) {
      if (k.indexOf(prefix + '.') === 0) names[k.slice(prefix.length + 1)] = true;
    });
    Object.keys(names).forEach(function (name) {
      Object.defineProperty(scope, name, {
        enumerable: true,
        get: function () { return GB.t(prefix + '.' + name); }
      });
    });
    return scope;
  };

  GB.i18n = {
    add: function (lang, dict) {
      var l = String(lang || '').toLowerCase();
      if (!l || !dict) return;
      dicts[l] = dicts[l] || {};
      Object.keys(dict).forEach(function (k) { dicts[l][k] = dict[k]; });
    }
  };
})();
