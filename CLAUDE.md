# Unhiro Dev

## Environment

Usually running inside the devcontainer. Use `./devcontainer-shell.sh` to open a shell, or `./devcontainer-refresh.sh` to reinstall dependencies.

## Running the backend

```bash
python run-backend.py
```

Starts uvicorn (port 8000) and a Celery worker together. Ctrl+C stops both.

## Services

Postgres, Neo4j, and Redis run as Docker Compose sidecars alongside the devcontainer.

The Docker socket is mounted into the devcontainer, so you can control all sibling containers from inside it. The compose file and project name must be specified explicitly:

```bash
docker compose \
  -f /workspaces/unhiro-dev/.devcontainer/docker-compose.devcontainer.yml \
  -p unhiro-dev_devcontainer \
  <command>
```

Common operations:

```bash
# Check status
docker compose -f .devcontainer/docker-compose.devcontainer.yml -p unhiro-dev_devcontainer ps

# Restart a service
docker compose -f .devcontainer/docker-compose.devcontainer.yml -p unhiro-dev_devcontainer restart postgres

# Wipe and recreate postgres + neo4j (destroys all data)
docker compose -f .devcontainer/docker-compose.devcontainer.yml -p unhiro-dev_devcontainer stop postgres neo4j
docker compose -f .devcontainer/docker-compose.devcontainer.yml -p unhiro-dev_devcontainer rm -f postgres neo4j
docker volume rm unhiro_dev_postgres_data unhiro_dev_neo4j_data unhiro_dev_neo4j_logs
docker volume create unhiro_dev_postgres_data
docker volume create unhiro_dev_neo4j_data
docker volume create unhiro_dev_neo4j_logs
docker compose -f .devcontainer/docker-compose.devcontainer.yml -p unhiro-dev_devcontainer up -d postgres neo4j
```

Note: volumes are declared `external: true` in the compose file, so they must be created manually with `docker volume create` before the containers can start.

## Repository structure

All repos live under `github.com/ponquersohn/`:

| Directory | Repo | Notes |
|---|---|---|
| `unhiro-backend/` | `ponquersohn/unhiro-backend` | FastAPI + Celery |
| `unhiro-frontend/` | `ponquersohn/unhiro-frontend` | Vue 3 SPA (see FRONTEND.md) |
| `unhiro-www/` | `ponquersohn/unhiro-www` | Website |
| `unhiro-demo/` | `ponquersohn/unhiro-demo` | Demo instance: synthetic data, mock external APIs, deployment (see its PLAN.md) |
| `unhiro-infra/` | `ponquersohn/unhiro-infra` | Hosting: tunnel, website and demo stacks (private). A push to `main` deploys to the server |

Each is an independent git repo, gitignored by `unhiro-dev`. To clone or pull all of them:

```bash
./clone-repos.sh
UNHIRO_CLONE_INFRA=1 ./clone-repos.sh   # also the private unhiro-infra (needs access)
```

## Running the frontend

```bash
cd unhiro-frontend
npm install        # first time only
npm run dev        # starts on http://localhost:3000, proxies /api to localhost:8000
```

Requires the backend on port 8000 to be running alongside.

## Public access (Cloudflare Tunnel)

The hostname in `.devcontainer/tunnel/.env` exposes the host's `:3000` behind Basic Auth. Lives in
`.devcontainer/tunnel/` (own compose project, independent of the devcontainer); credentials in
`.devcontainer/tunnel/.secrets/gate.json` (gitignored). See `.devcontainer/tunnel/README.md` and the
ignored `.localconfig` for live deployment details.

## Planned work

[TODO.md](TODO.md) indexes planned-but-not-yet-implemented work; detailed implementation plans live in [`todo/`](todo/).

## Backend architecture

See [BACKEND.md](BACKEND.md) for folder structure and conventions.

## Frontend architecture

See [FRONTEND.md](FRONTEND.md) for folder structure and conventions.
