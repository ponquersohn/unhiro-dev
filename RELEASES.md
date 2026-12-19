# Builds and releases

Backend and frontend images are built in their own source repositories and
published to `ghcr.io/ponquersohn/unhiro-backend` and
`ghcr.io/ponquersohn/unhiro-frontend`.

| Trigger | Image tags | Gate |
| --- | --- | --- |
| Pull request to `main` | Image built but not published | Backend tests or frontend build |
| Push to `main` | `nonprod`, `nonprod-<short SHA>` | Backend tests or frontend build |
| Manual `workflow_dispatch` | `dev`, `dev-<short SHA>` | Backend tests or frontend build |
| Published GitHub release `vX.Y.Z` | `X.Y.Z`, `X.Y`, `prod`, `latest` | Commit on `main`; backend tests or frontend build |

All images are built with Docker Buildx, following `ttllm-gateway`. GitHub
Actions uses its `GITHUB_TOKEN` with `packages: write` to publish to GHCR. Set
the package visibility in GHCR if anonymous pulls are needed.
The frontend serves its static files with nginx and proxies `/api/` to
`API_UPSTREAM` (default `http://backend:8000`). Set `DNS_RESOLVER` when the
deployment does not use Docker's `127.0.0.11` resolver.

From this workspace, run `make release` and select a repository, or use
`make release REPO=backend` or `make release REPO=frontend` directly for a patch
release. Use `make release-minor` or
`make release-major` with the same `REPO` value to choose another increment.
The command requires a clean local `main` matching `origin/main`, creates and
pushes an annotated tag, then publishes a GitHub release. The published release
starts the production image workflow. `REPO=cli` can create a CLI release tag,
but it does not publish to PyPI yet.

The CLI has a separate build and test workflow on pull requests, pushes to
`main`, and manual runs. Its distribution remains a Python package rather than
a container image.
