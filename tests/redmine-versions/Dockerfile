# Greenboard on one Redmine version, for the multi-version smoke test (tests/redmine-versions/run.sh).
# Build from the repository root:
#   docker build -f tests/redmine-versions/Dockerfile --build-arg REDMINE_IMAGE=redmine:6.0 -t gb-redmine:6.0 .
#
#   REDMINE_IMAGE     official image to start from (redmine:6.0, redmine:6.1, redmine:7.0 ...)
#   REDMINE_REF       empty = use the Redmine inside the image. A branch or tag of github.com/redmine/redmine
#                     (e.g. master) = replace it with that source and its gems (the development version).
#   BUILDER_IMAGE     with REDMINE_REF: a full Ruby image (compilers and -dev libraries) whose Ruby matches the
#                     one in REDMINE_IMAGE, e.g. ruby:4.0-trixie for redmine:7.0. The official Redmine image has
#                     no compilers, so the gems are built there and copied over.
#   ISSUES_PANEL_REF  branch or tag of redmica/redmine_issues_panel (the board)
#
# The database is SQLite (the image's fallback when no DB_* variables are set): the test throws it away.
ARG REDMINE_IMAGE=redmine:6.1
ARG BUILDER_IMAGE=${REDMINE_IMAGE}

# --- Redmine source + gems for REDMINE_REF (empty /out when REDMINE_REF is empty) ---
FROM ${BUILDER_IMAGE} AS source
ARG REDMINE_REF=""
RUN set -eux; \
  mkdir -p /out; \
  if [ -n "${REDMINE_REF}" ]; then \
    git clone --depth 1 --branch "${REDMINE_REF}" https://github.com/redmine/redmine.git /out/redmine; \
    rm -rf /out/redmine/.git; \
    cd /out/redmine; \
    # the official image adds puma (the web server) to the Gemfile the same way
    printf "\ngem 'puma'\n" >> Gemfile; \
    bundle config set --local without 'development test'; \
    for adapter in sqlite3 postgresql mysql2; do \
      printf 'production:\n  adapter: %s\n' "$adapter" > config/database.yml; \
      bundle install --jobs "$(nproc)"; \
    done; \
    rm -rf config/database.yml .bundle; \
    cp -a "${GEM_HOME:-/usr/local/bundle}" /out/bundle; \
  fi

# --- the image under test ---
FROM ${REDMINE_IMAGE}
ARG ISSUES_PANEL_REF=v1.2.2

COPY --from=source /out /tmp/gb-source
RUN set -eux; \
  if [ -d /tmp/gb-source/redmine ]; then \
    find . -mindepth 1 -maxdepth 1 ! -name files ! -name sqlite -exec rm -rf {} +; \
    cp -a /tmp/gb-source/redmine/. .; \
    rm -rf /usr/local/bundle/gems /usr/local/bundle/specifications /usr/local/bundle/extensions /usr/local/bundle/bin; \
    cp -a /tmp/gb-source/bundle/gems /tmp/gb-source/bundle/specifications /tmp/gb-source/bundle/extensions \
          /tmp/gb-source/bundle/bin /usr/local/bundle/; \
    mkdir -p log public/assets tmp/pdf sqlite; \
    chown -R redmine:redmine .; \
  fi; \
  rm -rf /tmp/gb-source; \
  git clone --depth 1 --branch "${ISSUES_PANEL_REF}" \
    https://github.com/redmica/redmine_issues_panel.git plugins/redmine_issues_panel; \
  rm -rf plugins/redmine_issues_panel/.git; \
  chown -R redmine:redmine plugins/redmine_issues_panel

COPY --chown=redmine:redmine themes/greenboard themes/greenboard
COPY --chown=redmine:redmine plugins/redmine_greenboard plugins/redmine_greenboard
COPY --chown=redmine:redmine tests/redmine-versions/seed.rb /usr/src/greenboard-test/seed.rb
