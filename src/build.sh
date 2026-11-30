#!/bin/sh
# Build the Greenboard theme from src/css/*.css and src/js/*.js (concatenated in filename order).
#   ./src/build.sh   -> themes/greenboard/stylesheets/application.css, themes/greenboard/javascripts/theme.js
set -e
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
mkdir -p "$(dirname "$OUT_CSS")" "$(dirname "$OUT_JS")"
{
  echo '@import url(/application.css);'
  for f in "$SRC"/css/*.css; do printf '\n/* === %s === */\n' "$(basename "$f")"; cat "$f"; done
} > "$OUT_CSS"
for f in "$SRC"/js/*.js; do printf '\n// === %s ===\n' "$(basename "$f")"; cat "$f"; done > "$OUT_JS"
if command -v node >/dev/null 2>&1; then node --check "$OUT_JS"; fi
echo "built: $(wc -l < "$OUT_CSS") css lines, $(wc -l < "$OUT_JS") js lines"
