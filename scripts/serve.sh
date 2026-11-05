#!/usr/bin/env bash
# Run the sleep-tracker backend. Reads .env for config/secrets.
set -euo pipefail
cd "$(dirname "$0")/.."
PORT="${PORT:-8001}"
exec .venv/bin/uvicorn app.main:app --host 0.0.0.0 --port "$PORT" --workers 1 "$@"
