#!/usr/bin/env bash
# =============================================================================
# Sleep Tracker backend — installer / updater
#
# Target: Debian 12/13 or Ubuntu 24.04+, systemd, root.
#
#   ./install.sh                      interactive install
#   ./install.sh --yes                non-interactive (ANALYSIS_API_KEY from env)
#   ./install.sh --update             pull the branch, reinstall deps, restart
#   ./install.sh --self-test          exercise the pure logic, change nothing
#
# Idempotent: a second run pulls, reinstalls and restarts without touching the
# database, the clips or an existing SECRET_KEY.
#
# Three things bite every time, and all three are decided here, not in prose:
#   1. uvicorn runs with exactly ONE worker. The analysis queue lives in the
#      process (app/services/analysis_queue.py) and the rate limiter is an
#      in-memory deque; extra workers mean duplicate analyses and limits that do
#      nothing.
#   2. SECRET_KEY is not just the JWT secret: it derives the Fernet key that
#      encrypts stored provider API keys. Rotating it silently makes every saved
#      key unreadable, so an existing value is never overwritten (see
#      --rotate-secret).
#   3. DATABASE_URL needs an ABSOLUTE sqlite path (four slashes). With three it
#      is relative to WorkingDirectory, and a later change quietly forks the
#      database into a second, empty file.
# =============================================================================
set -Eeuo pipefail
IFS=$'\n\t'

SCRIPT_VERSION="1.0.0"

# --- Defaults ---------------------------------------------------------------
APP_ROOT="${APP_ROOT:-/opt/sleeptracker}"
APP_DIR="$APP_ROOT/app"
VENV_DIR="$APP_ROOT/venv"
DATA_DIR="${DATA_DIR:-/var/lib/sleeptracker}"
SERVICE_USER="${SERVICE_USER:-sleeptracker}"
SERVICE_NAME="sleeptracker"
SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}.service"
CRON_FILE="/etc/cron.d/${SERVICE_NAME}"
PORT="${PORT:-8001}"
REPO_URL="${REPO_URL:-https://github.com/julimuli1997/Sleep-tracker-app.git}"
BRANCH="${BRANCH:-main}"
PYTHON_VERSION="${PYTHON_VERSION:-3.12}"

ASSUME_YES=0
SKIP_SERVICE=0
SKIP_WHISPER=0
INSTALL_TAILSCALE=0
INSTALL_UFW=0
INSTALL_CRON=0
FORCE_DEPS=0
DRY_RUN=0
SELF_TEST=0
ROTATE_SECRET=0
MODE="install"

# --- Output -----------------------------------------------------------------
if [[ -t 1 ]]; then
    C_RESET=$'\033[0m'; C_BOLD=$'\033[1m'; C_DIM=$'\033[2m'
    C_OK=$'\033[32m'; C_WARN=$'\033[33m'; C_ERR=$'\033[31m'
else
    C_RESET=""; C_BOLD=""; C_DIM=""; C_OK=""; C_WARN=""; C_ERR=""
fi

log()  { printf '%s==>%s %s\n' "$C_BOLD" "$C_RESET" "$*"; }
ok()   { printf '%s ok %s %s\n' "$C_OK" "$C_RESET" "$*"; }
warn() { printf '%s warn %s %s\n' "$C_WARN" "$C_RESET" "$*" >&2; }
die()  { printf '%s fail %s %s\n' "$C_ERR" "$C_RESET" "$*" >&2; exit 1; }
note() { printf '     %s%s%s\n' "$C_DIM" "$*" "$C_RESET"; }

on_error() {
    local status=$?
    printf '\n%sAborted at line %s (exit %s)%s\n' "$C_ERR" "$1" "$status" "$C_RESET" >&2
    exit "$status"
}
trap 'on_error $LINENO' ERR

# Runs a command, or prints it when --dry-run is set.
run() {
    if (( DRY_RUN )); then
        printf '     %s$ %s%s\n' "$C_DIM" "$*" "$C_RESET"
        return 0
    fi
    "$@"
}

usage() {
    cat <<'USAGE'
Sleep Tracker backend installer

Usage: ./install.sh [options]

  --yes                  no prompts; read ANALYSIS_API_KEY from the environment
  --update               pull BRANCH, reinstall dependencies, restart the service
  --port N               listen port (default 8001)
  --branch NAME          git branch to deploy (default main)
  --repo URL             git remote (default the GitHub repo)
  --app-root DIR         install root (default /opt/sleeptracker)
  --data-dir DIR         database, clips, model cache (default /var/lib/sleeptracker)
  --python VERSION       interpreter for the venv (default 3.12)
  --force-deps           reinstall dependencies even if the venv exists
  --rotate-secret        generate a NEW SECRET_KEY (invalidates stored provider keys!)
  --skip-service         write the systemd unit but do not enable/start it
  --skip-whisper         do not pre-download the Whisper model
  --tailscale            install Tailscale and expose the API over tailnet HTTPS
  --ufw                  configure ufw (SSH + tailnet only, no public ports)
  --with-cron            install retention + nightly backup cron
  --dry-run              print what would happen, change nothing
  --self-test            exercise the pure logic (env merge, unit render, secrets)
  -h, --help             this help

Environment (non-interactive use):
  ANALYSIS_API_KEY   provider key; without it the service starts in inline mode
  ANALYSIS_BASE_URL  default https://ollama.com/v1
  ANALYSIS_MODEL     default deepseek-v4.1-flash
  SECRET_KEY         reuse a known key instead of generating one
USAGE
}

# --- Pure helpers (exercised by --self-test) --------------------------------
gen_secret() {
    if command -v openssl >/dev/null 2>&1; then
        openssl rand -hex 32
    elif command -v python3 >/dev/null 2>&1; then
        python3 -c 'import secrets; print(secrets.token_hex(32))'
    else
        # Last resort: needs nothing but the shell and /dev/urandom.
        local hex
        hex="$(LC_ALL=C tr -dc 'a-f0-9' < /dev/urandom | head -c 64)"
        printf '%s\n' "$hex"
    fi
}

# Appends "key=value" only when the key is absent. Never rewrites an existing
# value — that is how SECRET_KEY would get rotated by accident.
ensure_env_key() {
    local file="$1" key="$2" value="$3"
    [[ -f "$file" ]] || : >"$file"
    if grep -qE "^[[:space:]]*${key}=" "$file"; then
        return 0
    fi
    printf '%s=%s\n' "$key" "$value" >>"$file"
}

# .env is parsed as KEY=VALUE; whitespace or newlines break it silently.
validate_secret_value() {
    local value="${1:-}"
    [[ -n "$value" ]] || return 1
    case "$value" in
        *" "*|*$'\t'*|*$'\n'*) return 1 ;;
    esac
    return 0
}

render_unit() {
    cat <<UNIT
[Unit]
Description=Sleep Tracker API
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${SERVICE_USER}
Group=${SERVICE_USER}
WorkingDirectory=${APP_DIR}
Environment=PYTHONUNBUFFERED=1
Environment=PYTHONDONTWRITEBYTECODE=1
Environment=HF_HOME=${DATA_DIR}/hf
# The app reads its secrets from ${APP_DIR}/.env (pydantic-settings). There is
# deliberately no EnvironmentFile: two sources of truth is how you end up
# debugging a value that systemd and the app disagree about.
ExecStart=${VENV_DIR}/bin/uvicorn app.main:app --host 0.0.0.0 --port ${PORT} --workers 1
Restart=always
RestartSec=3
TimeoutStopSec=30

# Hardening. ProtectSystem=strict makes everything read-only except the paths
# below, so DATABASE_URL and STORAGE_DIR must live under DATA_DIR.
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=yes
ReadWritePaths=${DATA_DIR}
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
RestrictSUIDSGID=yes
LockPersonality=yes

[Install]
WantedBy=multi-user.target
UNIT
}

render_cron() {
    cat <<CRON
# Sleep Tracker housekeeping — installed by install.sh
# The backend has no server-side audio retention, so clips would grow forever.
# Deleting a clip makes GET .../audio return 410; transcripts and analyses stay.
30 4 * * * ${SERVICE_USER} find ${DATA_DIR}/storage -type f -name '*.m4a' -mtime +90 -delete
15 4 * * * ${SERVICE_USER} sqlite3 ${DATA_DIR}/sleep_tracker.db ".backup '${DATA_DIR}/backup/sleep-\$(date +\%F).db'"
45 4 * * * ${SERVICE_USER} find ${DATA_DIR}/backup -name 'sleep-*.db' -mtime +30 -delete
CRON
}

# --- Argument parsing -------------------------------------------------------
parse_args() {
    while (($#)); do
        case "$1" in
            --yes) ASSUME_YES=1 ;;
            --update) MODE="update" ;;
            --port) PORT="${2:?--port needs a value}"; shift ;;
            --branch) BRANCH="${2:?--branch needs a value}"; shift ;;
            --repo) REPO_URL="${2:?--repo needs a value}"; shift ;;
            --app-root) APP_ROOT="${2:?--app-root needs a value}"; APP_DIR="$APP_ROOT/app"; VENV_DIR="$APP_ROOT/venv"; shift ;;
            --data-dir) DATA_DIR="${2:?--data-dir needs a value}"; shift ;;
            --python) PYTHON_VERSION="${2:?--python needs a value}"; shift ;;
            --force-deps) FORCE_DEPS=1 ;;
            --rotate-secret) ROTATE_SECRET=1 ;;
            --skip-service) SKIP_SERVICE=1 ;;
            --skip-whisper) SKIP_WHISPER=1 ;;
            --tailscale) INSTALL_TAILSCALE=1 ;;
            --ufw) INSTALL_UFW=1 ;;
            --with-cron) INSTALL_CRON=1 ;;
            --dry-run) DRY_RUN=1 ;;
            --self-test) SELF_TEST=1 ;;
            -h|--help) usage; exit 0 ;;
            *) printf 'unknown option: %s (try --help)\n' "$1" >&2; return 2 ;;
        esac
        shift
    done
    return 0
}

# --- Self test --------------------------------------------------------------
SELF_TEST_FAILURES=0

st_pass() { printf '%sPASS%s  %s\n' "$C_OK" "$C_RESET" "$1"; }
st_fail() { printf '%sFAIL%s  %s\n' "$C_ERR" "$C_RESET" "$1"; SELF_TEST_FAILURES=$((SELF_TEST_FAILURES + 1)); }

# expect <name> <command...> — passes when the command exits 0.
expect()       { local name="$1"; shift; if "$@" >/dev/null 2>&1; then st_pass "$name"; else st_fail "$name"; fi; }
expect_false() { local name="$1"; shift; if "$@" >/dev/null 2>&1; then st_fail "$name"; else st_pass "$name"; fi; }

self_test() {
    local tmp; tmp="$(mktemp -d)"
    # shellcheck disable=SC2064
    trap "rm -rf '$tmp'" EXIT

    log "self-test — nothing on this machine is modified"

    local secret other
    secret="$(gen_secret | tr -d '[:space:]')"
    other="$(gen_secret | tr -d '[:space:]')"
    expect "gen_secret: 64 hex chars"        bash -c "[[ '${secret}' =~ ^[0-9a-f]{64}\$ ]]"
    expect "gen_secret: not constant"        bash -c "[[ '${secret}' != '${other}' ]]"

    expect "validate: plain key accepted"    validate_secret_value "sk-abc123"
    expect_false "validate: space rejected"  validate_secret_value "sk abc"
    local tabbed; tabbed="$(printf 'a\tb')"
    expect_false "validate: tab rejected"    validate_secret_value "$tabbed"
    expect_false "validate: empty rejected"  validate_secret_value ""
    expect "validate: long key accepted"     validate_secret_value "sk-$(printf 'a%.0s' {1..60})"

    # env merge: existing values win, missing keys are added exactly once.
    local env="$tmp/.env"
    printf 'SECRET_KEY=keepme\n' >"$env"
    ensure_env_key "$env" "SECRET_KEY" "NEWVALUE"
    ensure_env_key "$env" "ANALYSIS_MODE" "worker"
    ensure_env_key "$env" "ANALYSIS_MODE" "inline"
    expect "env merge: existing SECRET_KEY untouched" grep -qx 'SECRET_KEY=keepme' "$env"
    expect "env merge: missing key added"             grep -qx 'ANALYSIS_MODE=worker' "$env"
    expect "env merge: no duplicate on re-run"        bash -c "[[ \$(grep -c '^ANALYSIS_MODE=' '${env}') -eq 1 ]]"

    # unit rendering: the decisions from the header must be visible in the unit.
    local unit
    unit="$(PORT=9999 render_unit)"
    expect "unit: single worker"          grep -q -- '--workers 1' <<<"$unit"
    expect "unit: requested port"         grep -q -- '--port 9999' <<<"$unit"
    expect "unit: WorkingDirectory set"   grep -qF "WorkingDirectory=${APP_DIR}" <<<"$unit"
    expect "unit: data dir writable"      grep -qF "ReadWritePaths=${DATA_DIR}" <<<"$unit"
    expect "unit: HF_HOME in data dir"    grep -qF "HF_HOME=${DATA_DIR}/hf" <<<"$unit"
    expect "unit: restarts on crash"      grep -q '^Restart=always' <<<"$unit"

    # cron: % must be escaped or crontab swallows it.
    local cron
    cron="$(render_cron)"
    expect "cron: prunes old clips"       grep -q 'mtime +90 -delete' <<<"$cron"
    # The literal $(date +\%F) is the point: % is escaped for crontab.
    # shellcheck disable=SC2016
    expect "cron: escapes %F for crontab" grep -qF '$(date +\%F)' <<<"$cron"

    # argument parsing (restored afterwards so the real run is unaffected)
    local save_port="$PORT" save_yes="$ASSUME_YES" save_branch="$BRANCH"
    parse_args --port 9100 --yes --branch dev >/dev/null
    expect "parse: port applied"          bash -c "[[ '${PORT}' == '9100' ]]"
    expect "parse: yes applied"           bash -c "[[ '${ASSUME_YES}' == '1' ]]"
    expect "parse: branch applied"        bash -c "[[ '${BRANCH}' == 'dev' ]]"
    PORT="$save_port"; ASSUME_YES="$save_yes"; BRANCH="$save_branch"
    expect_false "parse: rejects unknown option" parse_args --nonsense

    echo
    if (( SELF_TEST_FAILURES == 0 )); then
        printf '%sALL SELF-TESTS PASSED%s\n' "$C_OK" "$C_RESET"
        return 0
    fi
    printf '%s%d SELF-TEST(S) FAILED%s\n' "$C_ERR" "$SELF_TEST_FAILURES" "$C_RESET"
    return 1
}

# --- Preflight --------------------------------------------------------------
preflight() {
    (( EUID == 0 )) || die "must run as root (sudo ./install.sh)"

    [[ -r /etc/os-release ]] || die "no /etc/os-release — unsupported system"
    # shellcheck disable=SC1091
    . /etc/os-release
    case "${ID:-}" in
        debian|ubuntu) ok "OS: ${PRETTY_NAME:-$ID}" ;;
        *) die "unsupported distro '${ID:-unknown}' — targets Debian/Ubuntu with systemd" ;;
    esac
    command -v systemctl >/dev/null 2>&1 || die "systemd not found"

    local arch; arch="$(uname -m)"
    case "$arch" in
        x86_64|aarch64) ok "arch: $arch" ;;
        *) die "unsupported arch $arch" ;;
    esac

    if command -v ss >/dev/null 2>&1; then
        if ss -Hltn 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${PORT}\$"; then
            if systemctl is-active --quiet "$SERVICE_NAME" 2>/dev/null; then
                note "port ${PORT} is held by our own service — it will be restarted"
            else
                die "port ${PORT} is in use by another process (ss -Hltnp | grep ${PORT})"
            fi
        fi
    else
        warn "ss not available — skipping the port check"
    fi

    local free_gb
    free_gb="$(df -Pk "$(dirname "$DATA_DIR")" | awk 'NR==2{print int($4/1024/1024)}')"
    (( free_gb >= 5 )) || die "need >= 5 GB free under $(dirname "$DATA_DIR") (have ${free_gb} GB)"
    ok "disk: ${free_gb} GB free under $(dirname "$DATA_DIR")"
}

# --- Steps ------------------------------------------------------------------
install_packages() {
    log "system packages"
    export DEBIAN_FRONTEND=noninteractive
    run apt-get update -qq
    run apt-get install -y -qq --no-install-recommends \
        ca-certificates curl git sqlite3 openssl rsync iproute2
    ok "base packages installed"
}

create_user() {
    log "service user and directories"
    if id "$SERVICE_USER" >/dev/null 2>&1; then
        ok "user ${SERVICE_USER} exists"
    else
        run adduser --system --group --home "$APP_ROOT" --shell /usr/sbin/nologin "$SERVICE_USER"
        ok "user ${SERVICE_USER} created"
    fi
    run install -d -o "$SERVICE_USER" -g "$SERVICE_USER" -m 750 "$APP_ROOT"
    run install -d -o "$SERVICE_USER" -g "$SERVICE_USER" -m 750 "$DATA_DIR"
    run install -d -o "$SERVICE_USER" -g "$SERVICE_USER" -m 750 "$DATA_DIR/storage"
    run install -d -o "$SERVICE_USER" -g "$SERVICE_USER" -m 750 "$DATA_DIR/hf"
    run install -d -o "$SERVICE_USER" -g "$SERVICE_USER" -m 700 "$DATA_DIR/backup"
}

install_uv() {
    log "uv (Python toolchain)"
    if command -v uv >/dev/null 2>&1; then
        ok "uv present: $(uv --version)"
        return 0
    fi
    run bash -c "curl -LsSf https://astral.sh/uv/install.sh | env UV_INSTALL_DIR=/usr/local/bin sh"
    if ! (( DRY_RUN )); then
        command -v uv >/dev/null 2>&1 || die "uv installation failed"
    fi
    ok "uv installed"
}

sync_code() {
    log "source code (${BRANCH})"
    if [[ -d "$APP_DIR/.git" ]]; then
        if [[ -n "$(git -C "$APP_DIR" status --porcelain)" ]]; then
            die "$APP_DIR has local changes — resolve them there first (git -C \"$APP_DIR\" status)"
        fi
        run git -C "$APP_DIR" fetch --quiet origin "$BRANCH"
        run git -C "$APP_DIR" checkout --quiet "$BRANCH"
        run git -C "$APP_DIR" merge --ff-only --quiet "origin/$BRANCH"
        if ! (( DRY_RUN )); then
            ok "updated: $(git -C "$APP_DIR" log -1 --format='%h %s' | cut -c1-64)"
        fi
    else
        [[ -e "$APP_DIR" ]] && die "$APP_DIR exists but is not a git checkout — move it away first"
        run install -d -o "$SERVICE_USER" -g "$SERVICE_USER" "$APP_ROOT"
        run sudo -u "$SERVICE_USER" git clone --quiet --branch "$BRANCH" "$REPO_URL" "$APP_DIR"
        ok "cloned $REPO_URL"
    fi
    run chown -R "$SERVICE_USER:$SERVICE_USER" "$APP_DIR"
}

setup_venv() {
    log "Python ${PYTHON_VERSION} environment"
    if [[ ! -x "$VENV_DIR/bin/python" || $FORCE_DEPS -eq 1 ]]; then
        run sudo -u "$SERVICE_USER" uv venv --python "$PYTHON_VERSION" "$VENV_DIR"
    fi
    if [[ ! -f "$VENV_DIR/.deps-installed" || $FORCE_DEPS -eq 1 || "$MODE" == "update" ]]; then
        # Editable install: the service runs the checked-out tree, not a copy.
        run sudo -u "$SERVICE_USER" uv pip install --python "$VENV_DIR/bin/python" -q -e "$APP_DIR"
        run install -o "$SERVICE_USER" -g "$SERVICE_USER" -m 644 /dev/null "$VENV_DIR/.deps-installed"
    else
        ok "dependencies already installed (use --force-deps to refresh)"
    fi

    (( DRY_RUN )) && return 0
    local pyver avver
    pyver="$("$VENV_DIR/bin/python" -c 'import sys; print(".".join(map(str, sys.version_info[:2])))')"
    [[ "$pyver" == "$PYTHON_VERSION" ]] || die "venv has Python $pyver, expected $PYTHON_VERSION"
    avver="$("$VENV_DIR/bin/python" -c 'import av; print(av.__version__)' 2>/dev/null || echo missing)"
    case "$avver" in
        missing) warn "PyAV not importable — transcription will fail" ;;
        *)
            if (( ${avver%%.*} >= 19 )); then
                die "PyAV ${avver} installed, but faster-whisper needs av<19 (metadata_errors was removed)"
            fi
            ok "Python ${pyver}, PyAV ${avver}"
            ;;
    esac
    return 0
}

write_env() {
    log "configuration (.env)"
    local env_file="$APP_DIR/.env"
    local api_key="${ANALYSIS_API_KEY:-}"
    local base_url="${ANALYSIS_BASE_URL:-https://ollama.com/v1}"
    local model="${ANALYSIS_MODEL:-deepseek-v4.1-flash}"

    if [[ -f "$env_file" ]]; then
        ok ".env exists — keeping its values"
        if (( ROTATE_SECRET )); then
            warn "--rotate-secret: new SECRET_KEY; stored provider keys become unreadable"
            run sed -i "s|^SECRET_KEY=.*|SECRET_KEY=$(gen_secret)|" "$env_file"
        fi
    else
        local secret="${SECRET_KEY:-$(gen_secret)}"
        if [[ -z "$api_key" ]] && (( ASSUME_YES == 0 )) && [[ -t 0 ]]; then
            printf '     Provider API key (empty = run without LLM analysis): '
            read -rs api_key || true
            printf '\n'
        fi
        if [[ -n "$api_key" ]] && ! validate_secret_value "$api_key"; then
            die "API key contains whitespace — refusing to write it into .env"
        fi
        # Mode follows the key: worker mode without a key answers 503 for every
        # analysis request, which looks like a broken deployment.
        local mode="inline"
        [[ -n "$api_key" ]] && mode="worker"

        if ! (( DRY_RUN )); then
            umask 077
            printf '%s\n' "# Written by install.sh — secrets live here, mode 600." >"$env_file"
            printf 'SECRET_KEY=%s\n' "$secret" >>"$env_file"
            ensure_env_key "$env_file" "DATABASE_URL" "sqlite+aiosqlite:///${DATA_DIR}/sleep_tracker.db"
            ensure_env_key "$env_file" "STORAGE_DIR" "${DATA_DIR}/storage"
            ensure_env_key "$env_file" "WHISPER_MODEL" "base"
            ensure_env_key "$env_file" "WHISPER_DEVICE" "cpu"
            ensure_env_key "$env_file" "WHISPER_COMPUTE_TYPE" "int8"
            ensure_env_key "$env_file" "MAX_AUDIO_BYTES" "10485760"
            ensure_env_key "$env_file" "MAX_EVENTS_PER_SESSION" "200"
            ensure_env_key "$env_file" "ALLOWED_AUDIO_EXTENSIONS" "m4a,mp4,wav,mp3,caf,aac"
            ensure_env_key "$env_file" "ANALYSIS_RATE_LIMIT_PER_HOUR" "12"
            ensure_env_key "$env_file" "ANALYSIS_MODE" "$mode"
            ensure_env_key "$env_file" "ANALYSIS_BASE_URL" "$base_url"
            ensure_env_key "$env_file" "ANALYSIS_MODEL" "$model"
            ensure_env_key "$env_file" "ANALYSIS_API_KEY" "$api_key"
            ensure_env_key "$env_file" "ANALYSIS_TIMEOUT_SECONDS" "120"
            ensure_env_key "$env_file" "ANALYSIS_MAX_ATTEMPTS" "2"
            ensure_env_key "$env_file" "ANALYSIS_CONCURRENCY" "1"
            ensure_env_key "$env_file" "ANALYSIS_MAX_OUTPUT_TOKENS" "1200"
            ensure_env_key "$env_file" "ANALYSIS_TEMPERATURE" "0"
            ensure_env_key "$env_file" "ANALYSIS_MAX_INPUT_EVENTS" "60"
            ensure_env_key "$env_file" "ANALYSIS_MAX_TRANSCRIPT_CHARS" "2000"
            ensure_env_key "$env_file" "CORS_ORIGINS" "http://localhost:8000"
            umask 022
        fi
        ok ".env written (mode 600)"
    fi

    run chown "$SERVICE_USER:$SERVICE_USER" "$env_file"
    run chmod 600 "$env_file"

    # Four slashes: scheme separator + absolute path.
    if ! (( DRY_RUN )) && ! grep -qE '^DATABASE_URL=sqlite\+aiosqlite:////' "$env_file"; then
        warn "DATABASE_URL is not an absolute sqlite path — check $env_file"
    fi
}

preload_whisper() {
    (( SKIP_WHISPER )) && { note "skipping Whisper preload (--skip-whisper)"; return 0; }
    log "pre-downloading the Whisper model (~150 MB)"
    note "without this the first analysis at night waits on a download"
    if (( DRY_RUN )); then
        note "would load WhisperModel(<WHISPER_MODEL>) as ${SERVICE_USER} with HF_HOME=${DATA_DIR}/hf"
        return 0
    fi
    local whisper_model
    whisper_model="$(grep -E '^WHISPER_MODEL=' "$APP_DIR/.env" | cut -d= -f2- | tr -d '"')"
    whisper_model="${whisper_model:-base}"
    if ! sudo -u "$SERVICE_USER" env HF_HOME="$DATA_DIR/hf" WHISPER_MODEL="$whisper_model" \
        "$VENV_DIR/bin/python" - <<'PY'
import os
from faster_whisper import WhisperModel
WhisperModel(os.environ["WHISPER_MODEL"], device="cpu", compute_type="int8")
print("model ready")
PY
    then
        warn "model download failed — the service will retry on first use"
        return 0
    fi
    ok "Whisper '${whisper_model}' cached in $DATA_DIR/hf"
}

install_service() {
    log "systemd unit"
    local tmp; tmp="$(mktemp)"; render_unit >"$tmp"
    if [[ -f "$SERVICE_FILE" ]] && cmp -s "$tmp" "$SERVICE_FILE"; then
        ok "unit unchanged"
        rm -f "$tmp"
    else
        run install -m 644 "$tmp" "$SERVICE_FILE"
        rm -f "$tmp"
        run systemctl daemon-reload
        ok "unit written to $SERVICE_FILE"
    fi
    if (( SKIP_SERVICE )); then
        note "--skip-service: not enabling or starting"
        return 0
    fi
    run systemctl enable "$SERVICE_NAME"
    run systemctl restart "$SERVICE_NAME"
    ok "service enabled and (re)started"
}

install_cron() {
    (( INSTALL_CRON )) || return 0
    log "housekeeping cron (retention + backups)"
    render_cron >"$CRON_FILE"
    chmod 644 "$CRON_FILE"
    ok "$CRON_FILE installed: clips >90 d pruned, nightly DB backup, 30 d rotation"
}

install_firewall() {
    (( INSTALL_UFW )) || return 0
    log "firewall (ufw)"
    run apt-get install -y -qq --no-install-recommends ufw
    run ufw default deny incoming
    run ufw default allow outgoing
    run ufw allow 22/tcp
    run ufw allow in on tailscale0
    run ufw --force enable
    ok "ufw active: SSH + tailnet only, ${PORT} stays private"
}

tailnet_dns() {
    command -v tailscale >/dev/null 2>&1 || return 0
    tailscale status --json 2>/dev/null \
        | grep -m1 '"DNSName"' | cut -d'"' -f4 | sed 's/\.$//' || true
}

setup_tailscale() {
    (( INSTALL_TAILSCALE )) || return 0
    log "Tailscale (HTTPS over the tailnet)"
    if ! command -v tailscale >/dev/null 2>&1; then
        run bash -c "curl -fsSL https://tailscale.com/install.sh | sh"
    fi
    if (( DRY_RUN )); then
        note "would run: tailscale up --ssh --hostname=your-host && tailscale serve --bg ${PORT}"
        return 0
    fi
    if ! tailscale status >/dev/null 2>&1; then
        warn "not logged in — run: tailscale up --ssh --hostname=your-host"
        note "then: tailscale serve --bg ${PORT}"
        return 0
    fi
    run tailscale serve --bg "$PORT"
    local dns; dns="$(tailnet_dns || true)"
    ok "tailnet HTTPS active${dns:+ → https://$dns}"
}

verify() {
    log "verification"
    if (( DRY_RUN )); then note "dry run — skipping runtime checks"; return 0; fi
    if (( SKIP_SERVICE )); then note "--skip-service — skipping health checks"; return 0; fi

    local health="" attempt=0
    while (( attempt < 40 )); do
        attempt=$((attempt + 1))
        if health="$(curl -fsS --max-time 3 "http://127.0.0.1:${PORT}/health" 2>/dev/null)"; then
            break
        fi
        sleep 0.5
    done
    [[ -n "$health" ]] || die "no answer on :${PORT}/health — journalctl -u ${SERVICE_NAME} -n 50"
    ok "health: $health"

    # Route presence proves the running process is the current code and not a
    # stale one started before the deploy. This exact trap cost an evening.
    if curl -fsS --max-time 5 "http://127.0.0.1:${PORT}/openapi.json" | grep -q '"/api/settings"'; then
        ok "current code running (/api/settings present)"
    else
        warn "/api/settings missing — the process may still serve an older build"
    fi

    local code
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "http://127.0.0.1:${PORT}/api/settings")"
    if [[ "$code" == "401" ]]; then
        ok "auth enforced on /api/settings (401 without a token)"
    else
        warn "/api/settings returned ${code} without a token, expected 401"
    fi
}

summary() {
    local dns state
    dns="$(tailnet_dns || true)"
    state="not started"
    (( SKIP_SERVICE )) || state="$(systemctl is-active "$SERVICE_NAME" 2>/dev/null || echo inactive)"

    echo
    printf '%sSleep Tracker backend installed%s\n' "$C_BOLD" "$C_RESET"
    echo "  service   ${SERVICE_NAME}.service (${state})"
    echo "  code      ${APP_DIR} @ ${BRANCH}"
    echo "  python    ${VENV_DIR}"
    echo "  data      ${DATA_DIR}  ${C_DIM}(database, storage/, hf/)${C_RESET}"
    echo "  listen    :${PORT}  ${C_DIM}(one uvicorn worker, by design)${C_RESET}"
    echo "  health    http://127.0.0.1:${PORT}/health   ${C_DIM}(not /healthz)${C_RESET}"
    echo "  logs      journalctl -u ${SERVICE_NAME} -f"
    echo
    echo "  iPhone → Settings → Backend → API URL:"
    [[ -n "${dns:-}" ]] && echo "      https://${dns}"
    echo "      http://$(hostname -I 2>/dev/null | awk '{print $1}'):${PORT}   ${C_DIM}(same network only)${C_RESET}"
    echo
    echo "  Update:   sudo ${APP_DIR}/install.sh --update"
    echo "  ${C_DIM}The API URL lives in the iOS Keychain, so it must be changed once per device.${C_RESET}"
    echo
}

main() {
    parse_args "$@" || die "invalid arguments — see --help"

    if (( SELF_TEST )); then
        self_test
        exit $?
    fi

    printf '%sSleep Tracker backend installer %s%s\n' "$C_BOLD" "$SCRIPT_VERSION" "$C_RESET"
    (( DRY_RUN )) && note "dry run: nothing will be changed"

    preflight
    install_packages
    create_user
    install_uv
    sync_code
    setup_venv
    write_env
    preload_whisper
    install_service
    install_cron
    install_firewall
    setup_tailscale
    verify
    (( SKIP_SERVICE )) || summary
}

main "$@"
