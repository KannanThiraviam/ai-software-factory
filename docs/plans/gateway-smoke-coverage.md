# Gateway smoke coverage

Reusable example from a local MCP gateway pilot. For a new run, supply the target checkout and record its current base commit.

Correct one checklist item in `docs/04-testing/test-strategy.md`. The current item claims that `gateway-smoke` tests the actual HTTP MCP endpoint. The project's console script maps `gateway-smoke` to `app.main:smoke`. That function uses Starlette TestClient, sends GET requests to /health, /ready, and /catalog, and exits unsuccessfully if any status differs from 200.

Replace the item with this sentence:

> `uv run gateway-smoke` uses Starlette’s test client to verify that GET requests to `/health`, `/ready`, and `/catalog` each return HTTP 200.

## Acceptance

- Verify the console entry point and all three requests at the pinned revision.
- Make the one-line documentation change in a dedicated worktree.
- Run the repository's Ruff check on app, tests, cli and scripts, the full pytest suite, the local gateway catalog check, and gateway-smoke. Use an isolated runner with local test settings and no service credentials.
- Give Claude the exact base, head, diff, source evidence and gate results for a fresh review. Report any failed gates or open findings. Leave merge to the operator.
