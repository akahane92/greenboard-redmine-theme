#!/bin/sh
# Build the Greenboard theme from src/css/*.css and src/js/*.js (concatenated in filename order).
#   ./src/build.sh         -> minified themes/greenboard/stylesheets/application.css, themes/greenboard/javascripts/theme.js
#   ./src/build.sh --dev   -> same files, concatenated only (readable, with per-file markers) for local debugging
# Minification uses esbuild: ./node_modules/.bin/esbuild after `npm ci`, otherwise `npx esbuild@<pinned version>`.
# Commit only the minified build (the default).
set -e
ESBUILD_VERSION=0.28.2   # keep in sync with package.json
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/src"
OUT_CSS="$ROOT/themes/greenboard/stylesheets/application.css"
OUT_JS="$ROOT/themes/greenboard/javascripts/theme.js"
OUT_DIR="$ROOT/themes/greenboard/stylesheets"
# Core stylesheets pulled into the redmine layer, in the order Redmine's layout links them.
CORE_CSS="tribute-5.1.3 application responsive context_menu jstoolbar scm"
# Redmine links these with media="all"; the others use Rails' default media="screen", kept on the @import.
core_media() { case "$1" in tribute-5.1.3|application|responsive) echo '' ;; *) echo ' screen' ;; esac; }

# Cascade layers (DESIGN.md §7). Order = priority for normal declarations, lowest first:
#   gb-core-important  05-*  only !important answers to core's own !important. For !important the layer order
#                            is reversed, which puts this layer above "redmine"; for normal declarations it is the
#                            weakest, so it holds nothing else.
#   redmine            Redmine core stylesheets ($CORE_CSS), imported here so that any theme rule beats
#                      any core rule without out-specifying it. jQuery UI and the RTL sheets join it from 00-core.js.
#   greenboard         every other src/css file, in filename order (inside the theme, specificity and order
#                      decide as before)
#   gb-print           98-print.css: print rules beat every screen rule of the theme without !important
#   (unlayered)        60-board.css must beat the redmine_issues_panel plugin's stylesheet, which Redmine links
#                      unlayered after the theme; an unlayered rule beats every layer.
layer_for() {
  case "$1" in
    05-*) echo gb-core-important ;;
    60-board.css) echo '' ;;
    98-*) echo gb-print ;;
    *) echo greenboard ;;
  esac
}
# Kept verbatim (outside esbuild): Redmine's asset pipeline rewrites only the url(...) form, which esbuild would
# shorten away. The @layer statement must come first so that it fixes the layer order.
CSS_IMPORT="$(
  echo '@layer gb-core-important, redmine, greenboard, gb-print;'
  for c in $CORE_CSS; do echo "@import url(/$c.css) layer(redmine)$(core_media "$c");"; done
)"

MODE=min
case "${1:-}" in
  '') ;;
  --dev) MODE=dev ;;
  -h|--help) sed -n '2,6p' "$0"; exit 0 ;;
  *) echo "unknown option: $1 (use --dev)" >&2; exit 2 ;;
esac

mkdir -p "$(dirname "$OUT_CSS")" "$(dirname "$OUT_JS")"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

for f in "$SRC"/css/*.css; do
  name="$(basename "$f")"
  layer="$(layer_for "$name")"
  if [ -n "$layer" ]; then
    printf '\n/* === %s === */\n@layer %s {\n' "$name" "$layer"; cat "$f"; printf '\n}\n'
  else
    printf '\n/* === %s === */\n' "$name"; cat "$f"
  fi
done > "$TMP/body.css"
for f in "$SRC"/js/*.js; do printf '\n// === %s ===\n' "$(basename "$f")"; cat "$f"; done > "$TMP/theme.js"

if [ "$MODE" = dev ]; then
  { echo "$CSS_IMPORT"; cat "$TMP/body.css"; } > "$OUT_CSS"
  cp "$TMP/theme.js" "$OUT_JS"
else
  if [ -x "$ROOT/node_modules/.bin/esbuild" ]; then
    set -- "$ROOT/node_modules/.bin/esbuild"
  elif command -v npx >/dev/null 2>&1; then
    set -- npx --yes "esbuild@$ESBUILD_VERSION"
  else
    echo "esbuild not found: run 'npm ci' (Node.js required), or use --dev for an unminified build" >&2
    exit 1
  fi
  # No --target: esbuild keeps the source syntax as is and only minifies.
  # --charset=utf8 keeps Japanese text as-is instead of \u escapes (smaller output).
  "$@" "$TMP/body.css" --minify --charset=utf8 --log-level=warning --outfile="$TMP/body.min.css"
  "$@" "$TMP/theme.js" --minify --charset=utf8 --log-level=warning --outfile="$TMP/theme.min.js"
  { echo "$CSS_IMPORT"; cat "$TMP/body.min.css"; } > "$OUT_CSS"
  cp "$TMP/theme.min.js" "$OUT_JS"
fi

# Redmine links these core sheets with their own <link> (unlayered, so they would beat every theme layer).
# A theme stylesheet with the same name replaces the link; the core file is imported into the redmine layer above.
for c in $CORE_CSS; do
  [ "$c" = application ] && continue
  printf '/* Greenboard: Redmine core %s.css is imported into the "redmine" cascade layer by application.css. */\n' "$c" > "$OUT_DIR/$c.css"
done

if command -v node >/dev/null 2>&1; then node --check "$OUT_JS"; fi
echo "built ($MODE): css $(wc -c < "$OUT_CSS" | tr -d ' ') bytes, js $(wc -c < "$OUT_JS" | tr -d ' ') bytes"
