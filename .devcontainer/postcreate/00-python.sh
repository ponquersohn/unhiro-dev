#!/bin/bash
set -e

until command -v python3 >/dev/null 2>&1; do
    echo "Waiting for python3..."
    sleep 2
done

sudo chown vscode:vscode .venv


if [ ! -f .venv/bin/activate ]; then python3 -m venv .venv; fi
source .venv/bin/activate
pip install -e unhiro-backend/
if [ -f unhiro-cli/pyproject.toml ]; then pip install -e unhiro-cli/; fi
pip install black flake8 isort

grep -q "unhiro-dev/.venv/bin/activate" ~/.bashrc || echo 'source /workspaces/unhiro-dev/.venv/bin/activate' >> ~/.bashrc
