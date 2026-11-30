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
# Breakpoints (docs/DESIGN.md §3.9): viewport queries use only 600 / 900 / 1280px
# (min-width: N / max-width: N - 0.02px). @container sizes are not checked.
BAD_MQ="$(grep -nE '@media[^{]*width' "$SRC"/css/*.css | grep -vE '@media screen and (\(max-width: (599|899|1279)\.98px\)|\(min-width: (600|900|1280)px\)|\(min-width: 600px\) and \(max-width: (899|1279)\.98px\)|\(min-width: 900px\) and \(max-width: 1279\.98px\))( *, *\([a-z-]+: *[a-z-]+\))* *\{' || true)"
if [ -n "$BAD_MQ" ]; then
  echo "breakpoints: only screen and (min-width: 600|900|1280px) / (max-width: 599.98|899.98|1279.98px) are allowed (docs/DESIGN.md §3.9):" >&2
  echo "$BAD_MQ" >&2
  exit 1
fi
BAD_JS="$(grep -nE "matchMedia\(['\"][^'\"]*width|innerWidth *[<>]=? *[0-9]" "$SRC"/js/*.js || true)"
if [ -n "$BAD_JS" ]; then
  echo "breakpoints: use GB.mq / GB.media() instead of a literal width in JS:" >&2
  echo "$BAD_JS" >&2
  exit 1
fi
# Kept verbatim: Redmine's asset pipeline rewrites only the url(...) form, which esbuild would shorten away.
CSS_IMPORT='@import url(/application.css);'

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

for f in "$SRC"/css/*.css; do printf '\n/* === %s === */\n' "$(basename "$f")"; cat "$f"; done > "$TMP/body.css"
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

if command -v node >/dev/null 2>&1; then node --check "$OUT_JS"; fi
echo "built ($MODE): css $(wc -c < "$OUT_CSS" | tr -d ' ') bytes, js $(wc -c < "$OUT_JS" | tr -d ' ') bytes"
