# Unhiro dev public tunnel

- Local: http://localhost:3000 (unchanged — VS Code port forward / `npm run dev`), no outer auth.
- Shared: the hostname set in the ignored `.env` file — Basic Auth on every route.

Path: Cloudflare Tunnel `unhiro-dev` → `cloudflared` → `auth-proxy` (no host port) → `host.docker.internal:3000` (the Vite dev server on the host, which proxies `/api` to the backend on :8000). Databases are not routed.
The tunnel's ingress is managed remotely in Cloudflare (Zero Trust → Tunnels).

The proxy exchanges valid Basic Auth for a signed, Secure, HttpOnly, SameSite=Strict cookie
valid for eight hours. Basic credentials and the gate cookie are stripped before forwarding.
The Host header is rewritten to `localhost:3000` so Vite's host check accepts the request.
Public HTTP is redirected to HTTPS.

Credentials: `.secrets/gate.json` (Username / Password). Never share SessionKey or `tunnel-token`.
`.secrets/` is gitignored and mode 700.

Copy `.env.example` to `.env` and set `UNHIRO_DEV_PUBLIC_HOST` to the hostname
configured for the tunnel. Keep live deployment notes in the workspace root
`.localconfig`; both files are gitignored. The root `.localconfig` is for local
operational notes, while this directory's `.env` supplies the Compose variable.

`npm run dev` (on the host) and the backend must be running; otherwise the tunnel returns 502.

```sh
cd .devcontainer/tunnel
docker compose up -d --build     # start / restart
docker compose stop cloudflared  # cut public access, keep local
docker compose down              # stop everything
```

Rotate credentials (also revokes existing sessions):

```sh
python3 - <<'PY'
import json, pathlib, secrets
p = pathlib.Path('.secrets/gate.json')
d = json.loads(p.read_text())
d['Password'] = secrets.token_urlsafe(24)
d['SessionKey'] = secrets.token_urlsafe(48)
p.chmod(0o600); p.write_text(json.dumps(d)); p.chmod(0o444)
PY
docker compose restart auth-proxy
```

Proxy tests: `docker run --rm -v "$PWD/auth-proxy":/src -w /src golang:1.26-alpine go test main.go main_test.go`
