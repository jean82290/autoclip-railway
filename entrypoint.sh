#!/bin/bash
# Adapts AutoClip to Railway, then supervises its processes.
#
#   1. Makes the volume writable for the unprivileged "autoclip" user and drops root.
#   2. Resolves the web login and the API key (from variables, or generated
#      once and kept on the volume).
#   3. Starts the job queue's broker (Valkey) on 127.0.0.1, unless REDIS_URL
#      points to one of your own.
#   4. Prepares the database, then starts AutoClip's web app and API (FastAPI)
#      on 127.0.0.1, its Celery worker and its Celery beat.
#   5. Starts Caddy on $PORT, the port Railway routes to (see the Caddyfile).
#
# If any process stops, the container stops and Railway restarts it.
#
# Variables (all optional):
#   WEBUI_USERNAME               web login name (default: admin)
#   WEBUI_PASSWORD               web login password; generated and logged once if empty
#   AUTOCLIP_ACCESS_KEY          API key (x-api-key header or Bearer token);
#                                generated and logged once if empty
#   AUTOCLIP_WORKER_CONCURRENCY  jobs processed at the same time (default 2)
#   REDIS_URL                    use your own Redis/Valkey instead of the built-in one
#   LLM_PROVIDER, API_MODEL_NAME, API_<PROVIDER>_API_KEY, OPENAI_BASE_URL,
#   UPLOAD_POST_API_KEY, UPLOAD_POST_USER and AutoClip's other variables are
#                                passed to AutoClip as they are (empty ones are dropped)
#   PORT                         public port Railway routes to (default 8080)
#   AUTOCLIP_RAILWAY_DATA        volume mount path (default /data)
set -euo pipefail

pids=()
log() { echo "autoclip-railway: $*"; }
die() {
  echo "autoclip-railway: ERROR: $*" >&2
  for pid in "${pids[@]}"; do kill -TERM "$pid" 2>/dev/null || true; done
  exit 1
}

APP_DIR="${AUTOCLIP_APP_DIR:-/app}"
RAILWAY_DIR="$(cd "$(dirname "$0")" && pwd)"
DATA_DIR="${AUTOCLIP_RAILWAY_DATA:-/data}"
RUN_USER="${AUTOCLIP_RUN_USER:-autoclip}"

# --- 1. volume ownership, then drop root ------------------------------------
if [ "$(id -u)" -eq 0 ]; then
  mkdir -p "$DATA_DIR"
  # A Railway volume shows up as a mount point. Without one, every redeploy
  # starts from scratch: settings, projects and clips are gone.
  if ! awk -v d="$DATA_DIR" '$2 == d { found = 1 } END { exit !found }' /proc/mounts 2>/dev/null; then
    log "WARNING: $DATA_DIR is not a mounted volume. Settings, projects and clips will be LOST on every redeploy."
    log "WARNING: attach a Railway volume with mount path $DATA_DIR."
  fi
  run_uid="$(id -u "$RUN_USER")" || die "user $RUN_USER does not exist in the image"
  # Railway mounts volumes owned by root. Fix it once; skip the walk when the
  # volume is already ours (it can hold many gigabytes of video).
  if [ "$(stat -c %u "$DATA_DIR")" != "$run_uid" ]; then
    log "making $DATA_DIR writable for user $RUN_USER"
    chown -R "$RUN_USER:$RUN_USER" "$DATA_DIR"
  fi
  exec setpriv --reuid "$RUN_USER" --regid "$RUN_USER" --init-groups "$0" "$@"
fi

umask 077
PORT="${PORT:-8080}"
case "$PORT" in
  ''|*[!0-9]*) die "PORT must be a number, got '$PORT'" ;;
esac
[ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ] || die "PORT must be between 1 and 65535, got '$PORT'"

# Internal ports, moved out of the way if Railway picked one of them as PORT.
APP_PORT=8000
BROKER_PORT=6379
[ "$APP_PORT" != "$PORT" ] || APP_PORT=18000
[ "$BROKER_PORT" != "$PORT" ] || BROKER_PORT=16379

AUTOCLIP_DIR="$DATA_DIR/autoclip"
STATE_DIR="$DATA_DIR/.railway"
mkdir -p "$AUTOCLIP_DIR/uploads" "$AUTOCLIP_DIR/logs" "$STATE_DIR" "$DATA_DIR/.home" "$DATA_DIR/.cache"
[ -w "$DATA_DIR" ] || die "$DATA_DIR is not writable"
export HOME="$DATA_DIR/.home"
export XDG_CACHE_HOME="$DATA_DIR/.cache"
export PYTHONPATH="$APP_DIR"

random_secret() { head -c 64 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c "$1"; }

# --- 2. web login and API key -----------------------------------------------
WEBUI_USERNAME="${WEBUI_USERNAME:-admin}"
case "$WEBUI_USERNAME" in
  *[!A-Za-z0-9._@-]*) die "WEBUI_USERNAME may only contain letters, digits and . _ @ -" ;;
esac

# stored_secret <file> <label> <length> <hint>: print the secret kept in
# <file>, creating it (and logging it once) on the first boot.
stored_secret() {
  if [ ! -s "$1" ]; then
    random_secret "$3" > "$1"
    chmod 600 "$1"
    {
      echo "autoclip-railway: ============================================================"
      echo "autoclip-railway: $2 was not set, so one was generated:"
      echo "autoclip-railway:     $(cat "$1")"
      echo "autoclip-railway: $4"
      echo "autoclip-railway: It is shown only this once. It is kept in $1."
      echo "autoclip-railway: ============================================================"
    } >&2
  fi
  cat "$1"
}

if [ -z "${WEBUI_PASSWORD:-}" ]; then
  WEBUI_PASSWORD="$(stored_secret "$STATE_DIR/webui-password" "WEBUI_PASSWORD" 24 \
    "Log in to AutoClip as '$WEBUI_USERNAME' with it, or set the WEBUI_PASSWORD variable.")"
fi
if [ -z "${AUTOCLIP_ACCESS_KEY:-}" ]; then
  AUTOCLIP_ACCESS_KEY="$(stored_secret "$STATE_DIR/access-key" "AUTOCLIP_ACCESS_KEY" 48 \
    "Send it as the x-api-key header (or as a Bearer token) to the API, or set the AUTOCLIP_ACCESS_KEY variable.")"
fi
[ "${#WEBUI_PASSWORD}" -ge 8 ] || log "WARNING: WEBUI_PASSWORD is shorter than 8 characters. Anyone who guesses it can read your API keys and spend your credits."
case "$AUTOCLIP_ACCESS_KEY" in
  *[!A-Za-z0-9_-]*) die "AUTOCLIP_ACCESS_KEY may only contain letters, digits, _ and -" ;;
esac
[ "${#AUTOCLIP_ACCESS_KEY}" -ge 24 ] || die "AUTOCLIP_ACCESS_KEY must be at least 24 characters long"

AUTOCLIP_WEBUI_PASSWORD_HASH="$(printf '%s\n' "$WEBUI_PASSWORD" | caddy hash-password --algorithm bcrypt --bcrypt-cost 11)" \
  || die "could not hash WEBUI_PASSWORD"

# Session cookie value: changes whenever the login changes, survives restarts.
if [ ! -s "$STATE_DIR/session-salt" ]; then
  random_secret 48 > "$STATE_DIR/session-salt"
  chmod 600 "$STATE_DIR/session-salt"
fi
AUTOCLIP_SESSION_TOKEN="$(printf '%s:%s:%s' "$(cat "$STATE_DIR/session-salt")" "$WEBUI_USERNAME" "$WEBUI_PASSWORD" | sha256sum | cut -d' ' -f1)"

# On Railway visitors always arrive over HTTPS. Elsewhere (docker run on a
# laptop) the cookie must also work over plain HTTP.
if [ -n "${RAILWAY_ENVIRONMENT_ID:-}${RAILWAY_PUBLIC_DOMAIN:-}" ] || [ "${AUTOCLIP_PUBLIC_SCHEME:-}" = "https" ]; then
  AUTOCLIP_PUBLIC_SCHEME=https
  AUTOCLIP_COOKIE_SECURE="; Secure"
else
  AUTOCLIP_PUBLIC_SCHEME=http
  AUTOCLIP_COOKIE_SECURE=""
fi

# --- AutoClip's own settings --------------------------------------------------
# Drop variables the template left empty, so AutoClip falls back to the
# settings saved in its web app instead of an empty provider or key.
for name in $(compgen -e); do
  case "$name" in
    LLM_*|API_*|OPENAI_*|DASHSCOPE_*|UPLOAD_POST_*|AUTOCLIP_*|SENTRY_DSN|REDIS_URL)
      if [ -z "${!name:-}" ]; then unset "$name"; fi ;;
  esac
done

export AUTOCLIP_DATA_DIR="$AUTOCLIP_DIR"
export DATABASE_URL="sqlite:///$AUTOCLIP_DIR/autoclip.db"
export LOG_FILE="$AUTOCLIP_DIR/logs/backend.log"
export ENVIRONMENT=production DEBUG=false
export LOG_LEVEL="${LOG_LEVEL:-INFO}"
# The app checks the Origin of every change against this list (or the Host).
origins="${AUTOCLIP_ALLOWED_ORIGINS:-}"
[ -z "${RAILWAY_PUBLIC_DOMAIN:-}" ] || origins="${origins:+$origins,}https://$RAILWAY_PUBLIC_DOMAIN"
[ -z "$origins" ] || export AUTOCLIP_ALLOWED_ORIGINS="$origins"

# Keep the log file from growing without limit; everything also goes to the
# Railway logs.
if [ -f "$LOG_FILE" ] && [ "$(stat -c %s "$LOG_FILE")" -gt 52428800 ]; then
  mv -f "$LOG_FILE" "$LOG_FILE.1"
fi

CONCURRENCY="${AUTOCLIP_WORKER_CONCURRENCY:-2}"
case "$CONCURRENCY" in
  ''|*[!0-9]*|0) die "AUTOCLIP_WORKER_CONCURRENCY must be a whole number of 1 or more, got '$CONCURRENCY'" ;;
esac

export PORT AUTOCLIP_INTERNAL_PORT="$APP_PORT" AUTOCLIP_ACCESS_KEY \
  AUTOCLIP_WEBUI_USERNAME="$WEBUI_USERNAME" AUTOCLIP_WEBUI_PASSWORD_HASH AUTOCLIP_SESSION_TOKEN \
  AUTOCLIP_PUBLIC_SCHEME AUTOCLIP_COOKIE_SECURE

# AutoClip does not need the login; keep it out of reach of anything it starts.
unset WEBUI_PASSWORD

# --- start everything ---------------------------------------------------------
stopping=0
stop() {
  stopping=1
  for pid in "${pids[@]}"; do
    kill -TERM "$pid" 2>/dev/null || true
  done
}
trap stop TERM INT

# The apps get neither the login hash, the session token nor the API key.
# (exec: the background job must be the program itself, so the stop signal
# reaches it.)
run_app() {
  exec env -u AUTOCLIP_WEBUI_PASSWORD_HASH -u AUTOCLIP_SESSION_TOKEN -u AUTOCLIP_ACCESS_KEY "$@"
}

cd "$APP_DIR"
log "starting AutoClip ${AUTOCLIP_VERSION:-} (app on 127.0.0.1:$APP_PORT, public port $PORT, $CONCURRENCY job(s) at a time)"

# 3. broker
broker_pid=""
if [ -z "${REDIS_URL:-}" ]; then
  mkdir -p "$DATA_DIR/valkey"
  valkey-server --bind 127.0.0.1 --port "$BROKER_PORT" --protected-mode yes \
    --dir "$DATA_DIR/valkey" --appendonly yes --save "" --daemonize no --loglevel warning &
  broker_pid=$!
  pids+=("$broker_pid")
  export REDIS_URL="redis://127.0.0.1:$BROKER_PORT/0"
else
  log "using your own broker from REDIS_URL"
fi

broker_ready() {
  python -I - <<'PY' >/dev/null 2>&1
import os, redis
redis.Redis.from_url(os.environ["REDIS_URL"], socket_connect_timeout=2, socket_timeout=2).ping()
PY
}
for _ in $(seq 1 120); do
  [ "$stopping" -eq 0 ] || break
  [ -z "$broker_pid" ] || kill -0 "$broker_pid" 2>/dev/null || die "the broker (Valkey) stopped during start-up (see its messages above)"
  broker_ready && break
  sleep 0.5
done
[ "$stopping" -eq 0 ] || { stop; wait 2>/dev/null || true; exit 0; }
broker_ready || die "the job queue's broker did not answer within 60 seconds (REDIS_URL)"

# 4. database, then the app and its workers
(run_app python init_database.py) >/dev/null || die "could not prepare the database (see the messages above)"

run_app python -m uvicorn backend.main:app \
  --host 127.0.0.1 --port "$APP_PORT" \
  --proxy-headers --forwarded-allow-ips 127.0.0.1 \
  --no-server-header &
app_pid=$!
pids+=("$app_pid")

# Same queues as upstream's docker-compose.yml: a worker without them leaves
# jobs waiting forever.
run_app celery -A backend.core.celery_app worker \
  --loglevel=info --concurrency="$CONCURRENCY" \
  -Q celery,processing,video,notification,upload &
worker_pid=$!
pids+=("$worker_pid")

run_app celery -A backend.core.celery_app beat \
  --loglevel=info --schedule "$STATE_DIR/celerybeat-schedule" &
beat_pid=$!
pids+=("$beat_pid")

# Open the public port only once the app accepts connections, so Railway's
# health check does not see proxy errors while it imports its libraries.
port_open() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }
for _ in $(seq 1 360); do
  [ "$stopping" -eq 0 ] || break
  kill -0 "$app_pid" 2>/dev/null || die "the app stopped during start-up (see its messages above)"
  port_open "$APP_PORT" && break
  sleep 0.5
done
if [ "$stopping" -eq 1 ]; then
  wait 2>/dev/null || true
  exit 0
fi
port_open "$APP_PORT" || die "the app did not start listening within 3 minutes"

caddy run --config "$RAILWAY_DIR/Caddyfile" --adapter caddyfile &
caddy_pid=$!
pids+=("$caddy_pid")
log "ready: log in as '$WEBUI_USERNAME'; API docs at /docs (x-api-key header)"

status=0
watched=("$app_pid" "$worker_pid" "$beat_pid" "$caddy_pid")
[ -z "$broker_pid" ] || watched+=("$broker_pid")
wait -n "${watched[@]}" || status=$?
if [ "$stopping" -eq 1 ]; then
  log "stop signal received, shutting down"
else
  log "ERROR: a process exited on its own (status $status), stopping the container"
fi
stop
wait 2>/dev/null || true
if [ "$stopping" -eq 1 ]; then
  exit 0
fi
exit 1
