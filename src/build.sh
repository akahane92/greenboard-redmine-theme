#!/bin/sh
# Build the Greenboard theme from src/css/*.css and src/js/*.js (concatenated in filename order).
#   ./src/build.sh   -> themes/greenboard/stylesheets/application.css, themes/greenboard/javascripts/theme.js
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/src"
OUT_CSS="$ROOT/themes/greenboard/stylesheets/application.css"
OUT_JS="$ROOT/themes/greenboard/javascripts/theme.js"
# Breakpoints (docs/DESIGN.md §3.9): viewport queries use only 600 / 900 / 1280px in the range syntax.
BAD_MQ="$(grep -nE '@media[^{]*(min-|max-)?width' "$SRC"/css/*.css | grep -vE '@media screen and \((([0-9]+px <= )?width (<|>=) (600|900|1280)px|(600|900)px <= width < (900|1280)px)\)' || true)"
if [ -n "$BAD_MQ" ]; then
  echo "breakpoints: only screen and (width < / >= 600|900|1280px) are allowed (docs/DESIGN.md §3.9):" >&2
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
