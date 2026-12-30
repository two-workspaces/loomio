#!/bin/bash
# Railway entrypoint for Loomio: one container runs
#   Thruster + Puma on $PORT   the web app, live updates (/cable) and collaborative editing
#                              (/collab_server), as upstream's "app" container
#   Solid Queue                background jobs: notifications, closing polls, e-mail, search index
# They share uploaded files, and a Railway volume belongs to one service, so they share one.
# Upstream's optional third container, "hotcell" (image, PDF and video previews in a sandbox),
# refuses to start on Railway's machines: it wants kernel.yama.ptrace_scope=1, which a container
# can't set. Without it Loomio makes previews inside the app, as it did before 3.18.
# It starts as root only to prepare the volume. Anything that would stop it at startup shows
# a notice page on $PORT instead, so the deploy doesn't restart in a loop.
set -u
set -o pipefail
cd /loomio || exit 1

R=/usr/local/share/railway
DATA=/data
export PORT="${PORT:-8080}"
NOTICE_PID=
NOTICE_TEXT=
PIDS=()
STOPPING=

log() { echo "railway: $*" >&2; }
# A plain command, not a function: `"${AS_APP[@]}" cmd &` gives the PID of the program itself.
AS_APP=(env HOME=/tmp setpriv --reuid=1000 --regid=1000 --init-groups)

stop_notice() {
  if [ -n "$NOTICE_PID" ]; then
    kill "$NOTICE_PID" 2>/dev/null
    wait "$NOTICE_PID" 2>/dev/null
    NOTICE_PID=
    NOTICE_TEXT=
  fi
}

# show_notice TITLE BODY: the notice page in the background while we keep retrying
show_notice() {
  if [ "$NOTICE_TEXT" = "$1|$2" ] && kill -0 "$NOTICE_PID" 2>/dev/null; then return 0; fi
  stop_notice
  env -i PATH="$PATH" LANG=C.UTF-8 setpriv --reuid=1000 --regid=1000 --clear-groups \
    ruby "$R/notice.rb" "$PORT" "$1" "$2" &
  NOTICE_PID=$!
  NOTICE_TEXT="$1|$2"
}

# notice TITLE BODY: stop here until a variable changes (which redeploys the service)
notice() {
  log "$1"
  printf '%s\n' "$2" | sed 's/^/railway:   /' >&2
  stop_notice
  exec env -i PATH="$PATH" LANG=C.UTF-8 setpriv --reuid=1000 --regid=1000 --clear-groups \
    ruby "$R/notice.rb" "$PORT" "$1" "$2"
}

on_term() {
  STOPPING=1
  stop_notice
  for p in "${PIDS[@]}"; do kill -TERM "$p" 2>/dev/null; done
  for p in "${PIDS[@]}"; do wait "$p" 2>/dev/null; done
  exit 0
}
trap on_term TERM INT

# --- Loomio treats most switches as on when the variable exists at all, so FEATURE=false would
# turn the feature on. Read empty, 0, false, no and off as "not set".
for name in $(compgen -e | grep -E '^(FEATURES_|LOOMIO_|THEME_|SMTP_|SAML_|OAUTH_|TURNSTILE_|STORAGE_|AWS_|DO_|VAPID_|SENTRY_|FORCE_SSL$|ASSUME_SSL$|ALLOW_ROBOTS$|USE_RACK_ATTACK$|SUPPORT_EMAIL$|REPLY_HOSTNAME$|NOTIFICATIONS_EMAIL_ADDRESS$|TERMS_URL$|PRIVACY_URL$|SERVER_API_KEY$|WEB_CONCURRENCY$|MAX_THREADS$|FILE_UPLOAD_MAX_MB$|SITE_NAME$|DEFAULT_ONBOARDING_GROUP_ID$)'); do
  case "${!name,,}" in
    '') unset "$name" ;;
    0|false|no|off)
      case "$name" in
        *_DAYS|WEB_CONCURRENCY|SENTRY_*_RATE) ;; # 0 is a real value here
        *) unset "$name" ;;
      esac ;;
  esac
done

# --- memory: under the floor the kernel kills the web app or the worker over and over
limit=$(cat /sys/fs/cgroup/memory.max 2>/dev/null || echo max)
mem_mb=0
case "$limit" in ''|max) ;; *[!0-9]*) ;; *) mem_mb=$((limit / 1024 / 1024)) ;; esac
floor="${LOOMIO_MIN_MEMORY_MB:-900}"
if [ "$mem_mb" -gt 0 ] && [ "$mem_mb" -lt "$floor" ] 2>/dev/null; then
  notice "not enough memory" "This service has ${mem_mb} MB of memory; Loomio (web app and background worker in one service) needs at least ${floor} MB.
Raise the memory limit in the service's settings (or remove it), then redeploy."
fi

# --- variables
if ! out=$("${AS_APP[@]}" ruby "$R/check.rb" vars 2>&1); then
  notice "$(head -n 1 <<<"$out")" "$(tail -n +2 <<<"$out")"
fi

# --- volume: uploaded files, the browser push key pair, optional logo files for THEME_*
if ! grep -q " $DATA " /proc/mounts; then
  notice "no volume is attached" "Loomio keeps uploaded files in $DATA, and no volume is mounted there, so they would be lost at the next deploy.
Attach a volume to this service with the mount path $DATA."
fi
mkdir -p "$DATA/storage" "$DATA/files" "$DATA/railway"
for dir in storage files railway; do
  if [ "$(stat -c %u "$DATA/$dir")" != 1000 ]; then chown -R 1000:1000 "$DATA/$dir"; fi
done
chmod 0750 "$DATA/storage"
chmod 0700 "$DATA/railway"
if ! "${AS_APP[@]}" touch "$DATA/storage/.railway-write-test" 2>/dev/null; then
  notice "the data volume is not writable" "Loomio could not write to $DATA/storage, where it keeps uploaded files.
Check the volume attached to this service (mount path $DATA): it may be full."
fi
rm -f "$DATA/storage/.railway-write-test"

# --- browser push: a key pair can't be generated as a Railway variable, so the first boot
# makes one and keeps it on the volume. Set VAPID_PUBLIC_KEY/VAPID_PRIVATE_KEY to use your own.
if [ -z "${VAPID_PRIVATE_KEY:-}" ] || [ -z "${VAPID_PUBLIC_KEY:-}" ]; then
  keys="$DATA/railway/vapid.env"
  if [ ! -s "$keys" ]; then
    (umask 077; "${AS_APP[@]}" ruby "$R/check.rb" vapid > "$keys.tmp") && mv "$keys.tmp" "$keys"
    chown 1000:1000 "$keys"
  fi
  VAPID_PUBLIC_KEY=$(sed -n 's/^VAPID_PUBLIC_KEY=//p' "$keys")
  VAPID_PRIVATE_KEY=$(sed -n 's/^VAPID_PRIVATE_KEY=//p' "$keys")
  export VAPID_PUBLIC_KEY VAPID_PRIVATE_KEY
fi
export VAPID_SUBJECT="${VAPID_SUBJECT:-https://$CANONICAL_HOST}"

# --- derived settings
export CANONICAL_HOST="${CANONICAL_HOST,,}"
export PUBLIC_APP_URL="https://$CANONICAL_HOST"
export REDIS_CACHE_URL="$REDIS_URL"
export SMTP_DOMAIN="${SMTP_DOMAIN:-$CANONICAL_HOST}"
export REPLY_HOSTNAME="${REPLY_HOSTNAME:-$CANONICAL_HOST}"
# The size limit for uploads; Loomio reads the second one for groups without a paid plan.
export FILE_UPLOAD_MAX_MB="${FILE_UPLOAD_MAX_MB:-100}"
export TRIAL_MAX_UPLOAD_BYTES="${TRIAL_MAX_UPLOAD_BYTES:-$((FILE_UPLOAD_MAX_MB * 1024 * 1024))}"
# One Puma process with threads serves a group of this size; upstream's "auto" would start one
# process of ~300 MB per CPU core, and Railway's machines have dozens.
export WEB_CONCURRENCY="${WEB_CONCURRENCY:-0}"
if [ "$mem_mb" -gt 0 ] && [ "$mem_mb" -lt 1900 ]; then default_threads=3; else default_threads=5; fi
export MAX_THREADS="${MAX_THREADS:-$default_threads}"
# libvips (image previews) would start a thread per CPU core as well, each with its own buffers.
export VIPS_CONCURRENCY="${VIPS_CONCURRENCY:-2}"
# jemalloc keeps the memory of Loomio's many threads from fragmenting. Upstream's own start
# script preloads it since 3.23 (which no longer sets MALLOC_ARENA_MAX), and this one replaces it.
if [ -z "${LD_PRELOAD+x}" ]; then
  LD_PRELOAD=$(find /usr/lib -name libjemalloc.so.2 -print -quit)
  if [ -n "$LD_PRELOAD" ]; then export LD_PRELOAD; else unset LD_PRELOAD; fi
fi
# Web threads, live-update threads and the worker's pools each need their own connection
# (max_connections). The rest notices within ~15 seconds that Postgres was restarted; without it
# background jobs wait up to five minutes on a connection to the container that is gone.
add_db_option() {
  case "$DATABASE_URL" in
    *[?\&]"$1"=*) ;;
    *\?*) DATABASE_URL="$DATABASE_URL&$1=$2" ;;
    *) DATABASE_URL="$DATABASE_URL?$1=$2" ;;
  esac
}
add_db_option max_connections 20
add_db_option connect_timeout 5
add_db_option keepalives_idle 10
add_db_option keepalives_interval 5
add_db_option keepalives_count 2
add_db_option tcp_user_timeout 15000
export DATABASE_URL

# --- wait_for db|redis: retry until it answers, behind a notice page after a few tries
wait_for() {
  local what=$1 out rc tries=0
  while :; do
    out=$("${AS_APP[@]}" ruby "$R/check.rb" "$what" 2>&1)
    rc=$?
    if [ $rc -eq 0 ]; then
      CHECK_OUT=$out
      return 0
    fi
    [ $rc -eq 2 ] && notice "$(head -n 1 <<<"$out")" "$(tail -n +2 <<<"$out")"
    tries=$((tries + 1))
    if [ $tries -eq 1 ] || [ $((tries % 20)) -eq 0 ]; then
      log "$(head -n 1 <<<"$out"): $(tail -n +2 <<<"$out" | head -n 1)"
    fi
    # some grace first: Postgres and Redis often start alongside us
    [ $tries -ge 8 ] && show_notice "$(head -n 1 <<<"$out")" "$(tail -n +2 <<<"$out")"
    if [ $tries -lt 20 ]; then sleep 5 & else sleep 15 & fi
    wait $!
  done
}
CHECK_OUT=
wait_for db
users=$(sed -n 's/^users=\([0-9]*\).*/\1/p' <<<"$CHECK_OUT")
wait_for redis
log "Postgres and Redis answer (${users:-0} accounts)"

# --- create or migrate the database, and the administrator on the first boot
# (error: at warn, Rails prints hundreds of lines about upstream's load order here)
env RAILS_LOG_LEVEL=error "${AS_APP[@]}" bundle exec rake railway:setup > >(tee /tmp/setup.log >&2) 2>&1 &
setup=$!
PIDS=("$setup")
wait "$setup"
rc=$?
PIDS=()
if [ $rc -eq 3 ]; then
  notice "$(sed -n 's/^railway-notice: //p' /tmp/setup.log | tail -n 1)" "The first administrator is created from ADMIN_EMAIL, ADMIN_NAME and ADMIN_PASSWORD on the first boot.
Correct the variable; nothing has been created yet."
elif [ $rc -ne 0 ]; then
  notice "the database could not be prepared" "Creating or migrating the database failed. The deploy logs have the full message; redeploy to try again."
fi
rm -f /tmp/setup.log
stop_notice
[ -n "${SMTP_SERVER:-}" ] || log "SMTP_SERVER is not set: no e-mail is sent. Let people in with one-time links: Admin > Users > Sign in as."

# keep NAME COMMAND...: run it in the background and start it again if it ever ends
keep() {
  local name=$1 score=$2
  shift 2
  (
    child=
    trap 'kill -TERM "$child" 2>/dev/null; wait "$child"; exit 0' TERM INT
    echo "$score" > /proc/self/oom_score_adj 2>/dev/null
    while :; do
      "$@" &
      child=$!
      wait "$child"
      log "$name ended with code $?; starting it again in 5 seconds"
      sleep 5 &
      child=$!
      wait "$child"
    done
  ) &
  PIDS+=($!)
}

log "starting the web app on port $PORT (${MAX_THREADS} threads) and the background worker"
# Thruster ends when Puma does, and the container with it; Railway then restarts it.
env HTTP_PORT="$PORT" TARGET_PORT=3000 "${AS_APP[@]}" bundle exec thrust puma -C config/puma.rb &
web=$!
PIDS=("$web")
# async: all of the worker's pools as threads of one process instead of six processes
keep "the background worker" 300 "${AS_APP[@]}" bundle exec bin/jobs start --mode async

wait "$web"
rc=$?
[ -n "$STOPPING" ] && exit 0
log "the web app stopped (code $rc); stopping the rest"
for p in "${PIDS[@]}"; do kill -TERM "$p" 2>/dev/null; done
for p in "${PIDS[@]}"; do wait "$p" 2>/dev/null; done
exit "$rc"
