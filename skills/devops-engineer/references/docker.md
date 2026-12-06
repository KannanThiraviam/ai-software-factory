# Docker images

Load with the shared rules in `agent.md`. Images built here must run unchanged on Kubernetes and OpenShift: a non-root user, no writes outside mounted volumes, and configuration from the environment.

### FastAPI
```dockerfile
ARG PYTHON_VERSION=3.15
FROM python:${PYTHON_VERSION}-slim AS builder
COPY --from=ghcr.io/astral-sh/uv:0.13.13 /uv /bin/uv
WORKDIR /app
COPY pyproject.toml uv.lock ./
RUN uv sync --locked --no-dev --no-install-project
COPY . .
RUN uv sync --locked --no-dev --no-editable

FROM python:${PYTHON_VERSION}-slim
RUN useradd --system --uid 10001 --no-create-home app
WORKDIR /app
COPY --from=builder --chown=app:app /app /app
ENV PATH="/app/.venv/bin:$PATH"
USER 10001
EXPOSE 8000
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
```

Set PYTHON_VERSION to the minor supported by the application. Run as a non-root user. For release images, pin base images by digest and let Dependabot or Renovate update them. Keep local virtual environments, credentials, Git metadata and build artifacts out of the Docker context with .dockerignore.

### NestJS (Node.js)
```dockerfile
FROM node:26-slim AS build
WORKDIR /app
# Corepack no longer ships with Node.js 25+. Install the pnpm version the project pins
# (package.json "packageManager" field) explicitly.
ARG PNPM_VERSION
RUN test -n "$PNPM_VERSION" && npm install -g "pnpm@${PNPM_VERSION}"
COPY package.json pnpm-lock.yaml ./
RUN pnpm install --frozen-lockfile
COPY . .
RUN pnpm build && pnpm prune --prod

FROM node:26-slim
ENV NODE_ENV=production
WORKDIR /app
COPY --from=build --chown=node:node /app/node_modules ./node_modules
COPY --from=build --chown=node:node /app/dist ./dist
COPY --from=build --chown=node:node /app/package.json ./
USER node
EXPOSE 3000
CMD ["node", "--enable-source-maps", "dist/main.js"]
```

Build with `--build-arg PNPM_VERSION=<version from packageManager>`. The official Node images include the unprivileged `node` user. Handle `SIGTERM` with `app.enableShutdownHooks()` so in-flight requests drain; NestJS 12's Express adapter drains them on shutdown.

## Image scanning and signing

Scan every release image and sign what you ship:

```bash
set -euo pipefail
IMAGE=registry.example.com/orders-api@sha256:<digest>
# Report every High/Critical finding for triage: unfixed ones too, and no ignore file applied
trivy image --severity HIGH,CRITICAL --ignorefile /dev/null --format sarif -o trivy.sarif "$IMAGE"
# Gate: fail unless each remaining finding has a recorded, expiring exception from triage,
# and sign only when the gate passed
trivy image --exit-code 1 --severity HIGH,CRITICAL --ignorefile .trivyignore.yaml "$IMAGE" \
  && cosign sign --yes "$IMAGE"                         # keyless (OIDC) in CI
```

Don't use `--ignore-unfixed` in the release gate: an unfixed High is still a release decision. Triage the SARIF output with security-findings-triage. Each exception in `.trivyignore.yaml` names the finding, the triage verdict, and an expiry date. Sign and deploy by digest, not tag, so what was scanned is what runs.
