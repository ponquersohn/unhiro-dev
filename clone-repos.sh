#!/usr/bin/env bash
set -euo pipefail

BASE="$(cd "$(dirname "$0")" && pwd)"
ORG="ponquersohn"

repos=(
  unhiro-backend
  unhiro-frontend
  unhiro-www
  unhiro-demo
)

if [[ -d "$BASE/unhiro-cli/.git" || "${UNHIRO_CLONE_CLI:-}" == 1 ]]; then repos+=(unhiro-cli); fi
if [[ -d "$BASE/unhiro-infra/.git" || "${UNHIRO_CLONE_INFRA:-}" == 1 ]]; then repos+=(unhiro-infra); fi
for repo in "${repos[@]}"; do
  dir="$BASE/$repo"
  if [ -d "$dir/.git" ]; then
    git -C "$dir" remote get-url origin >/dev/null 2>&1 || continue
    echo "==> $repo: pulling"
    git -C "$dir" pull
  else
    echo "==> $repo: cloning"
    git clone "https://github.com/$ORG/$repo.git" "$dir"
  fi
done

echo "Done."
