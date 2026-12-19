#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
COMPOSE_FILE="$SCRIPT_DIR/.devcontainer/docker-compose.devcontainer.yml"

CONTAINER=$(docker ps --filter "status=running" --format "{{.Names}}" | grep "unhiro" | grep "devcontainer" | head -1)

if [ -z "$CONTAINER" ]; then
    echo "No running unhiro devcontainer found."
    exit 1
fi

echo "Refreshing $CONTAINER..."

docker exec -u vscode "$CONTAINER" bash -c '
    set -e
    cd /workspaces/unhiro-dev

    if [ ! -f .venv/bin/activate ]; then
        python3 -m venv .venv
    fi

    source .venv/bin/activate
    pip install --upgrade pip setuptools wheel
    pip install -e unhiro-backend/
    if [ -f unhiro-cli/pyproject.toml ]; then pip install -e unhiro-cli/; fi
    pip install black flake8 isort

    grep -q "unhiro-dev/.venv/bin/activate" ~/.bashrc || \
        echo "source /workspaces/unhiro-dev/.venv/bin/activate" >> ~/.bashrc

    echo "Done."
'
