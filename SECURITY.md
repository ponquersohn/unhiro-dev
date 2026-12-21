# Authentication and administration

The development runner opts into automatic administrator access. Use it only on a trusted development network. The tunnel proxy marks forwarded requests, which the API rejects in development mode. Rebuild the tunnel proxy when upgrading.

## Protected installations

Install the updated backend dependencies. Back up PostgreSQL and run the existing schema setup with migration 009 before serving requests. For an existing schema with audit_logs, apply the migration with

```sh
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -1 -f unhiro-backend/app/db/migrations/009_security.sql
```

Set these values in the API and worker deployment environment.

```dotenv
APP_ENVIRONMENT=production
AUTH_MODE=protected
PUBLIC_ORIGIN=https://unhiro.example.com
UNHIRO_ADMIN_PASSWORD_FILE=/run/secrets/unhiro_admin_password
```

Use the exact browser origin without a trailing slash. Terminate HTTPS at the trusted ingress. Keep PostgreSQL, Redis and Celery private. Redis holds sessions and external refresh tokens. Disable request query logging for the OIDC callback at the ingress; the API's own access log hides it. Use Redis 6.2 or later.

Workbench queries and risk rules run user Cypher in read transactions. Configure Neo4j with `dbms.security.procedures.allowlist=apoc.coll.*` and no unrestricted procedures, and block outbound network access from Neo4j where possible. Set UNHIRO_DETAILED_ERRORS=true only where full query error text may be shown to users; the development runner turns it on.

Supply a nonempty password file readable by the API or set UNHIRO_ADMIN_PASSWORD for first startup. Remove the bootstrap secret after initialization. The administrator username is admin. Recover the password on the backend host with protected settings loaded.

```sh
cd unhiro-backend
python -m app.management reset-admin-password
```

Recovery and password changes invalidate existing local sessions. Development bypass requires both APP_ENVIRONMENT=development and AUTH_MODE=dev.

## Microsoft sign-in

Set UNHIRO_AUTH_ENTRA_TENANT_ID to the tenant GUID, UNHIRO_AUTH_ENTRA_CLIENT_ID to the web API application ID and UNHIRO_AUTH_ENTRA_CLIENT_SECRET to its secret. Register the web redirect at /api/v1/auth/callback/entra on PUBLIC_ORIGIN. UNHIRO_AUTH_ENTRA_LABEL sets the text of the sign-in button (default "Sign in with Microsoft").

Set UNHIRO_AUTH_ENTRA_DEFAULT=true to send visitors straight to this sign-in. Open Unhiro with ?local_logon=true to get the sign-in page with the local form instead. The sign-in page also appears after signing out and when single sign-on does not end in access, with the reason: no_access (no Unhiro role, or not assigned to the application), cancelled, expired or failed. These attempts are in the audit log and the API log, with the reason and its cause (such as an AADSTS code).

The web flow requests delegated User.Read. Assign application roles Unhiro.Admin or Unhiro.Reader. ENTRA_ROLES accepts a JSON map of claim values to lists of internal role IDs. A user without a mapped role cannot sign in, in the browser or the CLI, and gets no account. An existing account that loses all its roles is signed out and deactivated at its next refresh (every 15 minutes of use), and is active again when it signs in with a role.

For CLI login, expose the delegated scope api://<web-application-id>/access_as_user, configure v2 access tokens, and authorize a public client with a localhost loopback redirect. Set ENTRA_CLI_ID to its application ID. These settings are independent of inventory credentials.

## Workspace

Install the independent local checkout with pip install -e ./unhiro-cli. Set UNHIRO_CLONE_CLI=1 when running clone-repos.sh to include the private CLI repository. Run setup-dev-entraid.sh with the matching environment variables in the workspace .env file.

The backend integration test flag UNHIRO_TEST_DISPOSABLE_DB=yes is exclusively for disposable PostgreSQL and Redis instances. The tests change the administrator password.

## Repository data policy

Never commit secrets, credentials, private keys, tokens, customer or employee PII, tenant exports, production logs, database dumps, or screenshots containing real identities. Keep these in local ignored paths such as `local-data/`, `exports/`, and `dumps/`; use fictional data for examples, tests, and marketing images. Every Unhiro repository must maintain ignore rules for local environment files and sensitive exports. Before staging a release, review the file list and scan the staged content for secrets. `.gitignore` does not remove a file already tracked or prevent an explicit forced add. If a secret was committed, revoke or rotate it and review remote history and caches as well as the current tree. Keep local history backups private because they may retain removed data.
