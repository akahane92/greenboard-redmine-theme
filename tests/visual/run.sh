#!/bin/sh
# Visual regression test, the same way CI runs it.
#   tests/visual/run.sh            compare the main pages with tests/visual/screenshots/
#   tests/visual/run.sh --update   write new baselines (commit them when the change is intended)
# Needs Docker. Builds the theme image, starts a throwaway Redmine with fixed demo data and a fixed date,
# takes screenshots in the official Playwright image (same browser and fonts as CI), then removes everything.
set -eu
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
COMPOSE="docker compose -f $ROOT/tests/visual/compose.yaml"
PLAYWRIGHT_IMAGE="mcr.microsoft.com/playwright:v$(node -p "require('$ROOT/node_modules/@playwright/test/package.json').version")-noble"
REDMINE_IMAGE="${REDMINE_IMAGE:-redmine:6.1.6}"

ARGS=""
if [ "${1:-}" = "--update" ]; then ARGS="--update-snapshots=changed"; fi

cleanup() { $COMPOSE down --volumes --remove-orphans >/dev/null 2>&1 || true; }
trap cleanup EXIT

if [ "${SKIP_BUILD:-}" != "1" ]; then
  docker build -f "$ROOT/docker/Dockerfile" --build-arg REDMINE_IMAGE="$REDMINE_IMAGE" -t greenboard-redmine:visual "$ROOT"
fi
cleanup  # start from an empty database even if an earlier run was interrupted
$COMPOSE up -d

echo "waiting for Redmine..."
i=0
until curl -fsS -o /dev/null http://127.0.0.1:3000/login; do
  i=$((i + 1)); if [ "$i" -gt 150 ]; then $COMPOSE logs redmine | tail -50; exit 1; fi; sleep 2
done
$COMPOSE exec -T -u redmine redmine bundle exec rails runner /greenboard-visual/seed.rb

docker run --rm --network host --ipc host -e CI="${CI:-}" \
  -u "$(id -u):$(id -g)" -e HOME=/tmp \
  -v "$ROOT:/work" -w /work "$PLAYWRIGHT_IMAGE" \
  npx playwright test -c tests/visual $ARGS
