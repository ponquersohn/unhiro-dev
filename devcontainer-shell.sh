#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
COMPOSE_FILE="$SCRIPT_DIR/.devcontainer/docker-compose.devcontainer.yml"

CONTAINER=$(docker ps --filter "status=running" --format "{{.Names}}" | grep "unhiro" | grep "devcontainer" | head -1)

if [ -z "$CONTAINER" ]; then
    docker compose -f "$COMPOSE_FILE" up -d
    CONTAINER=$(docker ps --filter "status=running" --format "{{.Names}}" | grep "unhiro" | grep "devcontainer" | head -1)
fi

docker exec -it -u vscode -w /workspaces/unhiro-dev "$CONTAINER" bash -i
