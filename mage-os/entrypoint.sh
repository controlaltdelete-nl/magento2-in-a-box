#!/bin/bash

# The HEALTHCHECK only passes once this file exists, so it is removed first in
# case the container is restarted.
READY_MARKER=/tmp/entrypoint-ready
# Lives in the MySQL datadir so it shares the database's lifecycle: a fresh
# volume (or a fresh container without one) runs the once hook again.
ONCE_MARKER=/var/lib/mysql/.custom-entrypoint-once-done

rm -f "$READY_MARKER"

# Volume mounts exist before the entrypoint starts. A module copied in with
# docker cp after docker run arrives later and is left to the user's own
# composer require, so existing CI setups keep working.
MOUNTED_EXTENSION_MANIFESTS=(extensions/*/composer.json)

# mysqld_safe ignores SIGTERM, so supervisord cannot stop MySQL cleanly. Mark it
# as stopping first (so supervisord does not restart it), then shut mysqld down
# with mysqladmin, which waits until InnoDB is flushed.
stop_services() {
  echo "Stopping services..."
  /usr/bin/supervisorctl stop all > /dev/null &
  local stop_pid=$!

  for _ in $(seq 1 50); do
    /usr/bin/supervisorctl status mysql 2>/dev/null | grep -q -e STOPPING -e STOPPED -e EXITED -e FATAL && break
    sleep 0.1
  done

  mysqladmin -u root shutdown 2>/dev/null
  wait "$stop_pid"
  /usr/bin/supervisorctl shutdown > /dev/null
  echo "Services stopped."
  exit "${1:-0}"
}

fail() {
  echo "$1"
  stop_services 1
}

trap stop_services TERM INT

sql_escape() {
  local value="${1//\\/\\\\}"
  printf '%s' "${value//\'/\'\'}"
}

# Requires every mounted package in /data/extensions that is not in the root
# composer.json yet. setup:upgrade only runs when something was added, so
# restarts stay fast.
require_mounted_extensions() {
  if [ "$AUTO_REQUIRE_EXTENSIONS" = "false" ]; then
    return
  fi

  local packages=()
  local manifest name
  for manifest in "${MOUNTED_EXTENSION_MANIFESTS[@]}"; do
    [ -f "$manifest" ] || continue
    name=$(jq -r '.name // empty' "$manifest")
    if [ -z "$name" ]; then
      echo "Skipping $manifest: it has no name"
      continue
    fi
    if jq -e --arg name "$name" '(.require // {} | has($name)) or (."require-dev" // {} | has($name))' composer.json > /dev/null; then
      continue
    fi
    packages+=("$name:@dev")
  done

  if [ ${#packages[@]} -eq 0 ]; then
    return
  fi

  echo "Requiring mounted extensions: ${packages[*]}"
  composer require "${packages[@]}" || fail "Could not require the mounted extensions"
  php bin/magento setup:upgrade || fail "setup:upgrade failed after requiring the mounted extensions"
}

configure_admin_user() {
  if [ -z "$ADMIN_USER" ] && [ -z "$ADMIN_PASSWORD" ]; then
    return
  fi
  if [ -z "$ADMIN_USER" ] || [ -z "$ADMIN_PASSWORD" ]; then
    fail "Set both ADMIN_USER and ADMIN_PASSWORD, or neither"
  fi

  local user_sql
  user_sql=$(sql_escape "$ADMIN_USER")

  if [ "$(mysql -N -B -u root magento -e "SELECT COUNT(*) FROM admin_user WHERE username = '$user_sql'")" = "0" ]; then
    echo "Creating admin user $ADMIN_USER"
    magerun2 --skip-root-check admin:user:create \
      --admin-user="$ADMIN_USER" \
      --admin-password="$ADMIN_PASSWORD" \
      --admin-email="${ADMIN_EMAIL:-$ADMIN_USER@example.com}" \
      --admin-firstname=Example \
      --admin-lastname=Example || fail "Could not create admin user $ADMIN_USER"
    return
  fi

  echo "Updating admin user $ADMIN_USER"
  magerun2 --skip-root-check admin:user:change-password -- "$ADMIN_USER" "$ADMIN_PASSWORD" \
    || fail "Could not change the password of admin user $ADMIN_USER"
  if [ -n "$ADMIN_EMAIL" ]; then
    mysql -u root magento -e "UPDATE admin_user SET email = '$(sql_escape "$ADMIN_EMAIL")' WHERE username = '$user_sql'"
  fi
}

# Comes from the parent image, starts supervisord (mysql, elasticsearch, php-fpm,
# nginx, and optionally varnish when ENABLE_VARNISH=true). When ENABLE_VARNISH=true
# the parent image's start-services switches nginx from port 80 to 8080 so Varnish
# can front it on 80.
./start-services

# Config changes are written straight to core_config_data so we only pay the
# Magento bootstrap cost once (a single cache:flush at the end).
need_flush=0
need_reindex=0

if [ "$ENABLE_VARNISH" = "true" ]; then
  mysql -u root magento -e "\
INSERT INTO core_config_data (scope, scope_id, path, value) VALUES \
  ('default', 0, 'system/full_page_cache/caching_application', '2') \
ON DUPLICATE KEY UPDATE value = VALUES(value);"
  need_flush=1
fi

if [ -n "$URL" ]; then
  url_sql="${URL//\'/\'\'}"
  mysql -u root magento -e "\
INSERT INTO core_config_data (scope, scope_id, path, value) VALUES \
  ('default', 0, 'web/unsecure/base_url',      '$url_sql'), \
  ('default', 0, 'web/secure/base_url',        '$url_sql'), \
  ('default', 0, 'web/unsecure/base_link_url', '$url_sql'), \
  ('default', 0, 'web/secure/base_link_url',   '$url_sql') \
ON DUPLICATE KEY UPDATE value = VALUES(value);"
  need_flush=1
fi

require_mounted_extensions
configure_admin_user

# Allow to set the commands in an environment variable
if [[ -n "${CUSTOM_ENTRYPOINT_ONCE_COMMAND}" ]]; then
  echo "${CUSTOM_ENTRYPOINT_ONCE_COMMAND}" > custom-entrypoint-once.sh
fi

if [[ ! -z "${CUSTOM_ENTRYPOINT_COMMAND}" ]]; then
  echo "${CUSTOM_ENTRYPOINT_COMMAND}" > custom-entrypoint.sh
fi

if [ -f custom-entrypoint-once.sh ] && [ ! -f "$ONCE_MARKER" ]; then
  echo "Running custom-entrypoint-once.sh"
  bash ./custom-entrypoint-once.sh || fail "custom-entrypoint-once.sh failed, it runs again on the next start"
  touch "$ONCE_MARKER"
fi

if [ -f custom-entrypoint.sh ]; then
  bash ./custom-entrypoint.sh
fi

if [ "$FLAT_TABLES" = "true" ]; then
  echo "Enabling Flat Tables"
  mysql -u root magento -e "\
INSERT INTO core_config_data (scope, scope_id, path, value) VALUES \
  ('default', 0, 'catalog/frontend/flat_catalog_category', '1'), \
  ('default', 0, 'catalog/frontend/flat_catalog_product',  '1') \
ON DUPLICATE KEY UPDATE value = VALUES(value);"
  need_flush=1
  need_reindex=1
fi

# Matches only the enabled state so the disable is skipped when it was already
# applied at build time.
if [ "$DISABLE_2FA" = "true" ] && grep -q "'Magento_TwoFactorAuth' => 1" "app/etc/config.php"; then
  echo "Disabling Two Factor Authentication"
  php bin/magento module:disable Magento_TwoFactorAuth -f
fi

if [ "$need_flush" = "1" ]; then
  php bin/magento cache:flush
fi

if [ "$need_reindex" = "1" ]; then
  php bin/magento indexer:reindex
fi

touch "$READY_MARKER"

# sleep runs in the background so the TERM trap fires right away instead of
# after the sleep finishes.
while true; do
  sleep 5 &
  wait $!

  ps aux |grep elasticsearch |grep -q -v grep
  ELASTICSEARCH_STATUS=$?
  ps aux |grep mysqld_safe |grep -q -v grep
  MYSQL_STATUS=$?
  ps aux |grep php |grep -q -v grep
  PHP_STATUS=$?

  if [ $ELASTICSEARCH_STATUS -ne 0 -o $MYSQL_STATUS -ne 0 -o $PHP_STATUS -ne 0 ]; then
    echo "One of the processes has already exited."
    exit 1
  fi

  if [ "$ENABLE_VARNISH" = "true" ]; then
    ps aux |grep varnishd |grep -q -v grep
    VARNISH_STATUS=$?
    if [ $VARNISH_STATUS -ne 0 ]; then
      echo "Varnish has exited."
      exit 1
    fi
  fi
done
