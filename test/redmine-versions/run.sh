#!/bin/sh
# Start Greenboard on several Redmine versions, one after another, and run the smoke test on each.
#
#   ./test/redmine-versions/run.sh                 # every target below
#   ./test/redmine-versions/run.sh 6.1 master      # only these
#
# Needs Docker and Node.js with Playwright (cd test/redmine-versions && npm ci && npx playwright install chromium).
# Results: test-results/<target>/ (screenshots, report.json, redmine.log). Exit code 1 if any target failed.
#
# Environment: GB_PORT (default 3100), GB_KEEP=1 keeps the containers running after the test (each target on
#   its own port: GB_PORT, GB_PORT+1, ... in the order run),
#   GB_BUILD_ARGS extra arguments for docker build (e.g. "--network host --build-arg HTTPS_PROXY=...").
set -eu

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
HERE="$ROOT/test/redmine-versions"
PORT="${GB_PORT:-3100}"

# target | base image | Redmine source ref (empty = the image's) | redmine_issues_panel ref | builder image
# (the builder compiles the gems of a source ref; its Ruby must match the base image's: see Dockerfile)
TARGETS='
6.0|redmine:6.0||v1.2.2|
6.1|redmine:6.1||v1.2.2|
7.0|redmine:7.0||v1.2.2|
master|redmine:7.0|master|v1.2.2|ruby:4.0-trixie
7.0-panel-master|redmine:7.0||master|
'

target_line() { printf '%s\n' "$TARGETS" | grep "^$1|" || { echo "unknown target: $1" >&2; exit 2; }; }

if [ $# -eq 0 ]; then
  set -- $(printf '%s\n' "$TARGETS" | sed -n 's/^\([^|][^|]*\)|.*/\1/p')
fi

failed=''
n=0
for target in "$@"; do
  # with GB_KEEP=1 the previous container still holds its port: give each target its own
  if [ "${GB_KEEP:-}" = 1 ]; then PORT=$((${GB_PORT:-3100} + n)); fi
  n=$((n + 1))
  line="$(target_line "$target")"
  image="$(echo "$line" | cut -d'|' -f2)"
  ref="$(echo "$line" | cut -d'|' -f3)"
  panel="$(echo "$line" | cut -d'|' -f4)"
  builder="$(echo "$line" | cut -d'|' -f5)"
  tag="greenboard-test:$target"
  name="greenboard-test-$target"
  out="$ROOT/test-results/$target"
  rm -rf "$out"; mkdir -p "$out"

  echo "=== $target: $image${ref:+ + redmine@$ref}, redmine_issues_panel@$panel ==="
  # shellcheck disable=SC2086 # GB_BUILD_ARGS is a list of extra arguments (e.g. proxy settings)
  docker build --progress=plain -f "$HERE/Dockerfile" -t "$tag" ${GB_BUILD_ARGS:-} \
    --build-arg REDMINE_IMAGE="$image" --build-arg REDMINE_REF="$ref" --build-arg ISSUES_PANEL_REF="$panel" \
    --build-arg BUILDER_IMAGE="${builder:-$image}" \
    "$ROOT" > "$out/build.log" 2>&1 || {
      echo "docker build failed (test-results/$target/build.log):" >&2
      tail -30 "$out/build.log" >&2
      failed="$failed $target"
      continue
    }

  docker rm -f "$name" >/dev/null 2>&1 || true
  if ! docker run -d --name "$name" -p "127.0.0.1:$PORT:3000" -e REDMINE_PLUGINS_MIGRATE=1 \
      -e REDMINE_SECRET_KEY_BASE=greenboard-smoke-test-only "$tag" >/dev/null; then
    echo "docker run failed (is port $PORT in use?)" >&2
    failed="$failed $target"
    docker rm -f "$name" >/dev/null 2>&1 || true
    continue
  fi

  # wait for the server (db:migrate and asset precompilation run first)
  i=0
  until curl -fsS -o /dev/null "http://127.0.0.1:$PORT/login" 2>/dev/null; do
    i=$((i + 1))
    if [ $i -gt 300 ] || [ "$(docker inspect -f '{{.State.Running}}' "$name")" != true ]; then
      echo "Redmine did not start" >&2
      docker logs "$name" > "$out/redmine.log" 2>&1 || true
      tail -40 "$out/redmine.log" >&2
      failed="$failed $target"
      [ "${GB_KEEP:-}" = 1 ] || docker rm -f "$name" >/dev/null 2>&1 || true
      continue 2
    fi
    sleep 2
  done

  # set -e would end the whole script here: record the failure and go on with the next target
  # GB_ADMIN_PASSWORD (when set) goes to seed.rb too, so smoke.cjs logs in with the same password
  if ! docker exec -u redmine -e RAILS_ENV=production -e SECRET_KEY_BASE=greenboard-smoke-test-only \
      -e GB_ADMIN_PASSWORD "$name" \
      bundle exec rails runner /usr/src/greenboard-test/seed.rb; then
    echo "seed.rb failed" >&2
    docker logs "$name" > "$out/redmine.log" 2>&1 || true
    failed="$failed $target"
    [ "${GB_KEEP:-}" = 1 ] || docker rm -f "$name" >/dev/null 2>&1 || true
    continue
  fi

  if ! node "$HERE/smoke.cjs" --base "http://127.0.0.1:$PORT" --label "$target" --out "$out"; then
    failed="$failed $target"
  fi

  # Redmine ids/classes the theme uses that this version no longer has (informational, does not fail)
  mkdir -p "$out/redmine-src"
  for d in app lib public/javascripts public/stylesheets plugins config/locales; do
    mkdir -p "$out/redmine-src/$(dirname "$d")"
    docker cp "$name:/usr/src/redmine/$d" "$out/redmine-src/$d" >/dev/null 2>&1 || true
  done
  node "$HERE/dom-inventory.cjs" --redmine "$out/redmine-src" > "$out/dom-missing.txt" || true
  rm -rf "$out/redmine-src"
  head -1 "$out/dom-missing.txt" | sed 's|^.*: |DOM check: |' || true

  docker logs "$name" > "$out/redmine.log" 2>&1 || true
  if grep -nE '(FATAL|Error during|ActionView::Template::Error|NoMethodError|NameError)' "$out/redmine.log" > "$out/server-errors.txt"; then
    echo "server errors in redmine.log:"; head -20 "$out/server-errors.txt"
    failed="$failed $target"
  else
    rm -f "$out/server-errors.txt"
  fi

  [ "${GB_KEEP:-}" = 1 ] || docker rm -f "$name" >/dev/null
done

if [ -n "$failed" ]; then
  echo "FAILED:$(printf '%s\n' $failed | sort -u | tr '\n' ' ')"
  exit 1
fi
echo "all targets passed"
