# GitHub Actions

Load with the shared rules in `agent.md`.

Third-party actions are pinned to the full commit SHA of a reviewed release, with the tag in a comment so Dependabot can propose updates. The SHAs below were resolved from the tags on 2026-12-06. Re-resolve them with `gh api repos/<owner>/<repo>/commits/<tag> --jq .sha` when updating.

```yaml
name: CI
on:
  push:
    branches: [main]
  pull_request:

permissions:
  contents: read            # least privilege by default; jobs widen only what they need

jobs:
  backend:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - uses: astral-sh/setup-uv@36300bab3f61b84e19f32b6bd26b7897f3c7e951 # v10.4.2
      - run: uv sync --locked --all-extras
      - run: uv run ruff check .
      - run: uv run pytest --cov

  frontend:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - uses: pnpm/action-setup@73e46992e05b19abd31f2f3c20e0e7370d762115 # v6.1.1
      - uses: actions/setup-node@8fccf151e3ba8038c300f83b40c8fd1e94f9c5ce # v7.2.0
        with:
          node-version: 26  # Active LTS since October 2026
          cache: pnpm
      - run: pnpm install --frozen-lockfile
      - run: pnpm lint && pnpm build

  dependency-review:
    if: github.event_name == 'pull_request'
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - uses: actions/dependency-review-action@bbc44d14a204704ccc493733616cd1e93a0321ec # v5.0.1
        with:
          fail-on-severity: high
```

The dependency review action works on public repositories, and on private repositories only with GitHub Advanced Security or GitHub Code Security enabled. Elsewhere, replace that job with a lockfile scan such as `osv-scanner scan source -r .`.

### Workflow security rules

- Use `pull_request`, not `pull_request_target`, for anything that checks out or runs PR code. `pull_request_target` runs with secrets and a write token.
- Never interpolate untrusted event fields (`${{ github.event.pull_request.title }}`, branch names, issue bodies) directly into `run:`. Pass them through `env:` and quote the variable.
- Grant `id-token: write` only to the job that needs OIDC (cloud deploy, attestations). Prefer OIDC federation over long-lived cloud keys in secrets.
- For release artifacts, generate an SBOM (for example `anchore/sbom-action`) and build provenance (`actions/attest-build-provenance`), pinned by SHA like the actions above.
- Run `osv-scanner scan source -r .` or the ecosystem audit tool on a schedule, not only on PRs, so new advisories against unchanged code surface.

