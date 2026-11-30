#!/bin/sh
# Build the Greenboard theme from src/css/*.css and src/js/*.js (concatenated in filename order).
#   ./src/build.sh   -> themes/greenboard/stylesheets/*.css, themes/greenboard/javascripts/theme.js
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/src"
OUT_CSS="$ROOT/themes/greenboard/stylesheets/application.css"
OUT_JS="$ROOT/themes/greenboard/javascripts/theme.js"
mkdir -p "$(dirname "$OUT_CSS")" "$(dirname "$OUT_JS")"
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
#                      any core rule without out-specifying it. jQuery UI joins it from 00-core.js.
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
{
  echo '@layer gb-core-important, redmine, greenboard, gb-print;'
  for c in $CORE_CSS; do echo "@import url(/$c.css) layer(redmine)$(core_media "$c");"; done
  for f in "$SRC"/css/*.css; do
    name="$(basename "$f")"
    layer="$(layer_for "$name")"
    if [ -n "$layer" ]; then
      printf '\n/* === %s === */\n@layer %s {\n' "$name" "$layer"; cat "$f"; printf '\n}\n'
    else
      printf '\n/* === %s === */\n' "$name"; cat "$f"
    fi
  done
} > "$OUT_CSS"
# Redmine links these core sheets with their own <link> (unlayered, so they would beat every theme layer).
# A theme stylesheet with the same name replaces the link; the core file is imported into the redmine layer above.
for c in $CORE_CSS; do
  [ "$c" = application ] && continue
  printf '/* Greenboard: Redmine core %s.css is imported into the "redmine" cascade layer by application.css. */\n' "$c" > "$OUT_DIR/$c.css"
done
for f in "$SRC"/js/*.js; do printf '\n// === %s ===\n' "$(basename "$f")"; cat "$f"; done > "$OUT_JS"
if command -v node >/dev/null 2>&1; then node --check "$OUT_JS"; fi
echo "built: $(wc -l < "$OUT_CSS") css lines, $(wc -l < "$OUT_JS") js lines"
