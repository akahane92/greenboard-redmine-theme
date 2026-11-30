import js from '@eslint/js';
import globals from 'globals';

export default [
  { ignores: ['themes/**', 'site/**', 'site-src/**', 'node_modules/**', 'test-results/**', 'playwright-report/**'] },
  js.configs.recommended,
  {
    files: ['src/js/**/*.js'],
    languageOptions: {
      ecmaVersion: 2020,
      sourceType: 'script',
      // GB is the theme's shared namespace (window.GB, set up in 00-core.js); jQuery comes with Redmine.
      globals: { ...globals.browser, GB: 'readonly', jQuery: 'readonly' },
    },
    rules: {
      // `catch (e) {}` and `var x = null; try { x = ... } catch (e) { x = null; }` are the house style.
      'no-unused-vars': ['error', { caughtErrors: 'none' }],
      'no-useless-assignment': 'off',
      // `\/` inside regular expressions is kept for readability.
      'no-useless-escape': 'off',
    },
  },
  {
    files: ['tests/**/*.{js,mjs}', '*.config.{js,mjs}'],
    languageOptions: { globals: { ...globals.node } },
  },
  {
    // CommonJS scripts run by node; page.evaluate() callbacks inside them run in the browser
    files: ['tests/**/*.cjs', 'src/favicon/*.cjs'],
    languageOptions: { sourceType: 'commonjs', globals: { ...globals.node, ...globals.browser } },
  },
];
