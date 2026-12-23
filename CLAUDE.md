# core-scripts

Internal dev tooling for a CORElet-based microservices platform. These are personal/team shell scripts; they are not deployed or published.

## What's here

| Path | Purpose |
|---|---|
| `core-local-deploy/core-local-deploy.sh` | Start or tear down one CORElet project locally |
| `core-sync-projects/core-sync-projects.sh` | Batch-sync all CORElet repos to their remote default branch |
| `core-mcp/core_mcp.py` | Read-only MCP server that gives Claude Code ambient knowledge of the workspace |
| `core-mcp/install.sh` | Installs the MCP Python package and registers `core-mcp` with Claude Code |
| `core-dev-hub/index.html` | Local browser dashboard (CORE Dev Hub) with tabbed views; tab logic lives in `core-dev-hub/tabs/` |

## Key lists to keep in sync

Both shell scripts contain a hardcoded list that must be updated when a new CORElet is added:

- `CORELETS` in `core-local-deploy/core-local-deploy.sh` — drives shell tab-completion only; does not affect runtime behaviour
- `PROJECTS` in `core-sync-projects/core-sync-projects.sh` — determines which repos are synced

These two lists are intentionally independent: not every project in `PROJECTS` needs a full local-deploy setup, and vice versa.

## Assumed directory layout

```
~/Projects/
  <corelet>/
    .env.local.docker
    docker-compose.dev.yml
    images/
      <corelet>-ui/       # npm project
      <corelet>-api/      # Micronaut/Maven project
      <corelet>-*/        # optional extra services (auto-detected)
```

`core-local-deploy` builds all paths from this layout. If the structure differs for a specific corelet, the script will fail early with a clear error.

## Sidecars (`--sidecar`)

Pass one or more `--sidecar '<image-dir-name> [KEY=VALUE ...]'` arguments to start services from other corelets alongside the main one. Nothing is committed to any repo — sidecars are purely a personal run-time concern.

```bash
core-local-deploy corelet-tenant-provisioning \
  --sidecar 'corelet-auth-mgmt-ui PORT=3003' \
  --sidecar 'corelet-auth-mgmt-api CORELET_AUDIT_ENABLED=false'
```

The script derives `~/Projects/<corelet-name>` by stripping the last `-<suffix>` from the image name, uses that corelet's own `.env.local.docker`, and detects the run command by the same rules as extra services. `KEY=VALUE` pairs are prepended to the run command as inline env overrides. Sidecars are killed alongside the main services on `--teardown`.

## Extra services auto-detection

When `core-local-deploy` finds additional directories under `images/` (beyond `-ui` and `-api`), it starts them using the first matching rule:

1. `package.json` present -> `npm run dev`
2. `mvnw` present -> `./mvnw clean mn:run`
3. `go.mod` present -> `go build` to `/tmp/core-local-deploy/bin/<service>`, then run it with `PORT=$GO_SERVICE_PORT` (default `9080`) and `MANAGEMENT_PORT=PORT+1`; `--teardown` and `--restart-dev` stop it by that binary path
4. `Makefile` present -> `make run`
5. `start.sh` present -> `bash start.sh`

If none match, the service is skipped with a warning. The fix is to add a `start.sh` to that service directory.

## Script conventions

- Both scripts use `set -euo pipefail`
- `core-local-deploy` doubles as a shell completion source; the early `return 0` guard at the top is intentional and must be preserved
- `core-sync-projects` reads from `/dev/tty` directly for the dirty-branch prompt so it works correctly inside subshells and pipelines
- Dev server processes run in the background; logs go to `/tmp/core-local-deploy/`. If a supported terminal emulator is detected, each service opens in its own window instead.

## What not to change

- Do not add inter-script dependencies or shared libraries; these scripts are meant to be independently usable
- Do not replace the hardcoded `CORELETS`/`PROJECTS` lists with dynamic discovery; the explicit list is intentional for control over what gets touched
- The terminal emulator detection order in `open_term()` is preference-ordered; do not reorder without reason
