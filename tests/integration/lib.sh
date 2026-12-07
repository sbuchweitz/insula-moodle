# shellcheck shell=bash
# shellcheck disable=SC2034 # FIX, LAST_JAR and others are used by run.sh, which sources this file
# Helpers for the docker-based integration tests (tests/integration/run.sh).
#
# Everything runs through the docker API: files go in with `docker cp` and
# requests are sent from inside the containers, so the tests work the same
# against a local daemon, a remote one (DOCKER_HOST) and a CI runner.

RUN_ID="${RUN_ID:-$$}"
P="imt${RUN_ID}"                    # prefix of every container/volume/network
NET="${P}-net"
FIX="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/fixtures"
IMG_OLD="${IMG_OLD:-insula-moodle:5.3.0-local}"
IMG_NEW="${IMG_NEW:-insula-moodle:5.3.1-local}"
MARIADB_IMAGE="${MARIADB_IMAGE:-mariadb:12.3}"
POSTGRES_IMAGE="${POSTGRES_IMAGE:-postgres:18}"
OFFICE_IMAGE="${OFFICE_IMAGE:-ghcr.io/insulahq/application-catalog/apache-php-office:8.4}"
HOST="moodle.test"
WWWROOT="http://${HOST}:8080"
ADMIN_PASS='Adm1n!pass-$x'

pass=0
fail=0
failures=()
ok() { pass=$((pass + 1)); printf '    ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); failures+=("$CURRENT: $1"); printf '    FAIL %s\n' "$1"; }
# pipefail is off while a check runs: `logs X | grep -q …` would otherwise
# fail whenever grep stops reading early and docker logs gets SIGPIPE.
check() {
  local r
  set +o pipefail
  if eval "$2"; then r=0; else r=1; fi
  set -o pipefail
  if [ "$r" -eq 0 ]; then ok "$1"; else bad "$1"; fi
}
section() { CURRENT="$1"; printf '\n== %s\n' "$1"; }
note() { printf '    .. %s\n' "$*"; }

cleanup_all() {
  docker ps -aq --filter "name=^${P}-" | xargs -r docker rm -f >/dev/null 2>&1
  docker volume ls -q --filter "name=^${P}-" | xargs -r docker volume rm -f >/dev/null 2>&1
  docker network rm "$NET" >/dev/null 2>&1 || true
}

net_up() { docker network create "$NET" >/dev/null; }

# db_up NAME TYPE [IMAGE] — start a database server with an empty "moodle" db.
db_up() {
  local name="$1" type="$2" image="${3:-}"
  case "$type" in
    mariadb)
      docker run -d --name "$P-$name" --network "$NET" \
        -e MARIADB_ROOT_PASSWORD=rootpw -e MARIADB_DATABASE=moodle \
        -e MARIADB_USER=moodle -e 'MARIADB_PASSWORD=db"pa$s\word' \
        "${image:-$MARIADB_IMAGE}" --character-set-server=utf8mb4 --collation-server=utf8mb4_unicode_ci >/dev/null
      local _
      for _ in $(seq 1 60); do
        docker exec "$P-$name" mariadb -uroot -prootpw -e 'SELECT 1' >/dev/null 2>&1 && return 0
        sleep 2
      done
      ;;
    pgsql)
      docker run -d --name "$P-$name" --network "$NET" \
        -e POSTGRES_DB=moodle -e POSTGRES_USER=moodle -e 'POSTGRES_PASSWORD=db"pa$s\word' \
        "${image:-$POSTGRES_IMAGE}" >/dev/null
      local _
      for _ in $(seq 1 60); do
        docker exec "$P-$name" pg_isready -U moodle -d moodle >/dev/null 2>&1 && sleep 2 && return 0
        sleep 2
      done
      ;;
  esac
  echo "database $name did not come up" >&2
  return 1
}

# Root shell on a MariaDB server.
maria() { docker exec -i "$P-$1" mariadb -uroot -prootpw "${@:2}"; }
# SQL against the moodle database, tab-separated, no header.
msql() { docker exec -i "$P-$1" mariadb -uroot -prootpw -N -B "${3:-moodle}" -e "$2"; }
psql_() { docker exec -i "$P-$1" psql -U moodle -d "${3:-moodle}" -X -A -t -c "$2"; }

# The mount for a deployment's volume. VOLUME:DIR mounts only DIR of VOLUME,
# the way Insula mounts a deployment's folder of the tenant's one volume: other
# folders (another site's files) sit on the same filesystem, out of sight.
vol_mount() {
  local vol="$1" dst="$2"
  case "$vol" in
    *:*) printf '%s\n' --mount "type=volume,src=$P-${vol%%:*},dst=$dst,volume-subpath=${vol#*:}" ;;
    *) printf '%s\n' -v "$P-$vol:$dst" ;;
  esac
}

# moodle_start NAME IMAGE VOLUME DBNAME [EXTRA docker args/env…] — start a
# Moodle container against the database container DBNAME. With MOODLE_MEMORY
# set (e.g. 512m) it runs under that memory limit, as a deployment does.
moodle_start() {
  local name="$1" image="$2" vol="$3" db="$4" cid mount mem=()
  shift 4
  mapfile -t mount < <(vol_mount "$vol" /var/www/moodle)
  [ -n "${MOODLE_MEMORY:-}" ] && mem=(--memory "$MOODLE_MEMORY" --memory-swap "$MOODLE_MEMORY")
  docker rm -f "$P-$name" >/dev/null 2>&1 || true
  cid="$(docker run -d --name "$P-$name" --network "$NET" --add-host "$HOST:127.0.0.1" \
    "${mount[@]}" "${mem[@]}" \
    -e DB_HOST="$P-$db" -e DB_NAME=moodle -e DB_USER=moodle -e 'DB_PASSWORD=db"pa$s\word' \
    -e MOODLE_WWWROOT="$WWWROOT" -e MOODLE_ADMIN_PASSWORD="$ADMIN_PASS" \
    -e MOODLE_ADMIN_EMAIL=admin@example.test -e MOODLE_DB_WAIT_SECONDS=60 \
    "$@" "$image")"
  [ -n "${MOODLE_MEMORY:-}" ] && { mem_sample "$cid" & }
  return 0
}

# Highest anonymous memory (what cannot be dropped like page cache) of a
# container, sampled every second for as long as it runs.
mem_sample() {
  local cid="$1" max=0 a
  while a="$(docker exec "$cid" sed -n 's/^anon //p' /sys/fs/cgroup/memory.stat 2>/dev/null)"; do
    if [ -n "$a" ] && [ "$a" -gt "$max" ]; then
      max="$a"
      echo "$max" > "$LOGS/mem-$cid"
    fi
    sleep 1
  done
}

# mem_note NAME WHAT — record what a container used so far (MOODLE_MEMORY runs).
mem_note() {
  [ -n "${MOODLE_MEMORY:-}" ] || return 0
  local name="$1" what="$2" cid peak anon oom
  cid="$(docker inspect -f '{{.Id}}' "$P-$name")"
  peak="$(docker exec "$P-$name" cat /sys/fs/cgroup/memory.peak 2>/dev/null || echo 0)"
  anon="$(cat "$LOGS/mem-$cid" 2>/dev/null || echo 0)"
  oom="$(docker inspect -f '{{.State.OOMKilled}}' "$P-$name")"
  printf '%-48s peak %4d MiB (page cache included), anon max %4d MiB, OOM-killed %s\n' \
    "$what" "$((peak / 1048576))" "$((anon / 1048576))" "$oom" | tee -a "$LOGS/memory.txt" | sed 's/^/    .. memory: /'
}

# wait_start NAME [TIMEOUT] — wait until the lifecycle finished and Apache
# answers (returns 0), or the container exited (returns 1). Saves the log.
wait_start() {
  local name="$1" timeout="${2:-600}" t=0 state
  while [ "$t" -lt "$timeout" ]; do
    state="$(docker inspect -f '{{.State.Status}}' "$P-$name" 2>/dev/null || echo gone)"
    if [ "$state" = exited ] || [ "$state" = gone ]; then
      docker logs "$P-$name" > "$LOGS/$name.$(date +%s).log" 2>&1 || true
      return 1
    fi
    # -f: the maintenance page answers 503 on every path while the lifecycle
    # works; only Apache's /healthcheck answers 200.
    if docker exec "$P-$name" curl -sf -o /dev/null --max-time 5 http://127.0.0.1:8080/healthcheck 2>/dev/null; then
      docker logs "$P-$name" > "$LOGS/$name.$(date +%s).log" 2>&1 || true
      return 0
    fi
    sleep 3
    t=$((t + 3))
  done
  docker logs "$P-$name" > "$LOGS/$name.$(date +%s).log" 2>&1 || true
  echo "timed out waiting for $name" >&2
  return 2
}

logs() { docker logs "$P-$1" 2>&1; }

# catch_maint_page NAME OUT [TIMEOUT] — poll the site until the maintenance
# page answers (saved to OUT, returns 0); 1 if the container exits first or
# Moodle answers without the page ever having been seen.
catch_maint_page() {
  local name="$1" out="$2" timeout="${3:-300}" t=0 r
  while [ "$t" -lt $((timeout * 4)) ]; do
    r="$(docker exec "$P-$name" curl -s -i --max-time 2 "http://127.0.0.1:8080/course/view.php?id=1" 2>/dev/null || true)"
    if printf '%s' "$r" | head -1 | grep -q " 503 " && printf '%s' "$r" | grep -q "This site is being updated"; then
      printf '%s\n' "$r" > "$out"
      return 0
    fi
    if printf '%s' "$r" | head -1 | grep -qE " (200|303) "; then return 1; fi
    [ "$(docker inspect -f '{{.State.Status}}' "$P-$name" 2>/dev/null)" = running ] || return 1
    sleep 0.25
    t=$((t + 1))
  done
  return 1
}
exit_code() { docker inspect -f '{{.State.ExitCode}}' "$P-$1"; }

# Run a command in a stopped-or-running site's volume as www-data, using the
# Moodle image itself (so the user and tools are the real ones).
vol_sh() {
  local vol="$1" mount
  shift
  mapfile -t mount < <(vol_mount "$vol" /var/www/moodle)
  docker run --rm -i --entrypoint bash "${mount[@]}" "$IMG_NEW" -c "$*"
}
# Copy a local directory into a volume path (as www-data).
vol_put() { # vol_put VOL SRC_DIR DEST_PATH
  local vol="$1" src="$2" dest="$3"
  tar -C "$src" -cf - . | docker run --rm -i --entrypoint bash -v "$P-$vol:/var/www/moodle" "$IMG_NEW" \
    -c "rm -rf '$dest' && mkdir -p '$dest' && tar -xf - -C '$dest'"
}

# HTTP from inside the container, with the site's host name.
mcurl() { local name="$1"; shift; docker exec "$P-$name" curl -s --resolve "$HOST:8080:127.0.0.1" "$@"; }

# Moodle CLI in a running container.
mcli() { local name="$1"; shift; docker exec -w /var/www/moodle/code "$P-$name" php "$@"; }
# Run PHP with Moodle bootstrapped (CLI_SCRIPT); code on stdin.
mphp() {
  local name="$1"
  { printf '<?php define("CLI_SCRIPT", true); require "/var/www/moodle/code/config.php";\n'; cat; } \
    | docker exec -i -w /var/www/moodle/code "$P-$name" php
}

# login NAME USER PASS — a real browser-style login; 0 when the dashboard loads.
login() {
  local name="$1" user="$2" pass="$3" jar="/tmp/jar-$RANDOM" token code
  token="$(docker exec "$P-$name" sh -c "curl -s -c $jar --resolve $HOST:8080:127.0.0.1 $WWWROOT/login/index.php" \
    | sed -n 's/.*name="logintoken" value="\([^"]*\)".*/\1/p' | head -n1)"
  [ -n "$token" ] || { rm_jar "$name" "$jar"; return 1; }
  # The password travels as an environment variable: no shell quoting can
  # mangle it on the way into curl.
  docker exec -e "PW=$pass" "$P-$name" sh -c "curl -s -b $jar -c $jar --resolve $HOST:8080:127.0.0.1 -o /dev/null \
    --data-urlencode 'username=$user' --data-urlencode \"password=\$PW\" --data-urlencode 'logintoken=$token' \
    $WWWROOT/login/index.php"
  code="$(docker exec "$P-$name" sh -c "curl -s -b $jar --resolve $HOST:8080:127.0.0.1 -o /dev/null -w '%{http_code} %{redirect_url}' $WWWROOT/my/")"
  LAST_JAR="$jar"
  [ "${code%% *}" = 200 ]
}
rm_jar() { docker exec "$P-$1" rm -f "$2" >/dev/null 2>&1 || true; }

# The database fingerprint the lifecycle uses, computed by the lifecycle's own
# code inside the image (MariaDB track only).
fingerprint() { # fingerprint DBCONTAINER [PREFIX] [DBTYPE]
  local db="$1" prefix="${2-mdl_}" type="${3:-mariadb}"   # "" = no prefix
  docker run --rm --network "$NET" --entrypoint bash \
    -e DB_TYPE="$type" -e DB_HOST="$P-$db" -e DB_PORT="$([ "$type" = pgsql ] && echo 5432 || echo 3306)" \
    -e DB_NAME=moodle -e DB_USER=moodle -e 'DB_PASSWORD=db"pa$s\word' -e DB_PREFIX="$prefix" \
    -e INSULA_MOODLE_ETC=/tmp "$IMG_NEW" -c \
    '. /usr/local/lib/insula-moodle/common.sh; . /usr/local/lib/insula-moodle/db.sh; db_prepare_client; db_fingerprint'
}

# All of Moodle's status checks OK, allowing one cron cycle: right after a
# start that followed downtime, "Cron running" rightly warns about the gap
# between the last two runs until the next run (a minute later) closes it.
checks_ok() {
  local name="$1" i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    if mcli "$name" admin/cli/checks.php > "$LOGS/checks-$name.txt" 2>&1 \
       && grep -q "All .status. checks OK" "$LOGS/checks-$name.txt"; then
      return 0
    fi
    sleep 10
  done
  return 1
}

db_release() { msql "$1" "SELECT value FROM ${2:-mdl_}config WHERE name='release'"; }
pg_release() { psql_ "$1" "SELECT value FROM ${2:-mdl_}config WHERE name='release'"; }
code_id() { vol_sh "$1" 'cat /var/www/moodle/code/.insula-code-id 2>/dev/null'; }
image_id() { docker run --rm --entrypoint cat "$1" /usr/src/moodle/.insula-code-id; }
# The $plugin->version of a plugin's version.php, read on stdin.
php_plugin_version() { sed -n 's/^[[:space:]]*\$plugin->version[[:space:]]*=[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n 1; }
# image_plugin_version IMAGE DIR — the version of a plugin the image bundles
# (DIR like local/bbbrecordingsync), empty if it bundles none.
image_plugin_version() {
  docker run --rm --entrypoint sh "$1" -c "cat '/usr/src/moodle/public/$2/version.php' 2>/dev/null" | php_plugin_version
}

# The Moodle release string of an image's code, exactly as the lifecycle logs it
# and Moodle stores it in config "release": "5.3.1 (Build: 20261110)". A .0
# release has no patch number ("5.3 (Build: …)"). Same lookup as the
# lifecycle's tree_release: public/version.php first, then version.php.
image_release() {
  docker run --rm --entrypoint sh "$1" -c \
    'cat /usr/src/moodle/public/version.php 2>/dev/null || cat /usr/src/moodle/version.php' |
    sed -n "s/^[[:space:]]*\$release[[:space:]]*=[[:space:]]*'\([^']*\)'.*/\1/p" | head -n 1
}
