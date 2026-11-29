// Catches real mistakes (invalid syntax, unknown properties, typos in values) without enforcing a style.
export default {
  extends: ['stylelint-config-recommended'],
  rules: {
    // The theme overrides Redmine's own CSS on purpose: rules are grouped by component, not by specificity,
    // and a page file may repeat a selector to adjust a shared component. Revisit with proposal 7 (@layer).
    'no-descending-specificity': null,
    'no-duplicate-selectors': null,
    // Redmine's markup still emits <tt> and <strike>, so the theme has to style them.
    'selector-no-deprecated': null,
    // `clip` is part of the visually-hidden pattern and still needed for older engines.
    'property-no-deprecated': [true, { ignoreProperties: ['clip'] }],
  },
};
