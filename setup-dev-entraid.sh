#!/usr/bin/env bash
# Creates a dev EntraID platform integration using DEV_* vars from .env.
# Run from the repo root: ./setup-dev-entraid.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="$SCRIPT_DIR/.env"

# Load .env
if [[ ! -f "$ENV_FILE" ]]; then
  echo "Error: .env not found at $ENV_FILE" >&2
  exit 1
fi
set -a
source "$ENV_FILE"
set +a

: "${DEV_ENTRA_TENANT_ID:?DEV_ENTRA_TENANT_ID not set in .env}"
: "${DEV_ENTRA_CLIENT_ID:?DEV_ENTRA_CLIENT_ID not set in .env}"
: "${DEV_ENTRA_CLIENT_SECRET:?DEV_ENTRA_CLIENT_SECRET not set in .env}"
: "${BACKEND_URL:=http://localhost:8000}"

CLI=(unhiro --url "$BACKEND_URL" --non-interactive)
CREDENTIAL_ID=$(printf '%s' "$DEV_ENTRA_CLIENT_SECRET" | "${CLI[@]}" credentials create --type client_secret --name dev-entraid --client-id "$DEV_ENTRA_CLIENT_ID" --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')
"${CLI[@]}" platforms create --type entraid --name "Dev EntraID" --tenant-id "$DEV_ENTRA_TENANT_ID" --credential "$CREDENTIAL_ID" --json
