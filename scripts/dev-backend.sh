#!/usr/bin/env bash
# Start the local backend: Postgres (Docker), migrations, then the dev server.
#
#   ./scripts/dev-backend.sh
#
# The default analysis provider is the free, deterministic stub. Configure a real
# OpenAI-compatible provider in server/.env when needed. The iOS app's provider
# key is separate and stays in the app Keychain.
set -Eeuo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVER_DIR="$REPO_ROOT/server"
ENV_FILE="$SERVER_DIR/.env"

if [[ ! -f "$ENV_FILE" ]]; then
    cat >&2 <<'MISSING'
server/.env is missing.

  cd server
  cp .env.example .env

Then set two values in server/.env:
  JWT_SECRET         (at least 32 random characters; do not keep the template value)
  POSTGRES_PASSWORD  (the local database password, also used by Docker Compose)
MISSING
    exit 1
fi

provider="$(grep -E '^ANALYSIS_PROVIDER=' "$ENV_FILE" | tail -1 | cut -d= -f2- || true)"
provider="${provider:-stub}"

cd "$SERVER_DIR"

echo "==> starting Postgres"
docker compose up -d --wait db

echo "==> applying migrations"
npm run db:migrate

echo "analysis provider: $provider"
echo "==> starting API (Ctrl-C to stop)"
exec npm run dev
