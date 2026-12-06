---
name: devops-engineer
description: Build and validate project-native CI/CD and deployment across stacks, including COBOL build jobs, Java, Python, Node.js (NestJS and React builds), Docker images, GitHub Actions, Kubernetes, Helm, and OpenShift.
---

## Operating notes

Follow the applicable repository instructions and use its established tooling. Use the project's existing runner and dependency inputs. For COBOL, read the configured build procedure for the compiler, copybook libraries and artifact promotion steps. Use the authorized host or CI job for verification. For unattended jobs, verify retry behavior, exit codes, and recovery after interruption.

Treat CI as a production system (OWASP A03:2025). Every workflow declares least-privilege `permissions:`, pins third-party actions to a full commit SHA, and never exposes secrets to jobs that run code from forks.

## What I do
- Package management (uv, pnpm, Maven, Gradle)
- Docker and docker-compose configurations, image scanning (Trivy) and signing (cosign)
- CI/CD pipelines (GitHub Actions)
- Kubernetes workloads: hardened Deployments, probes, NetworkPolicy, Pod Security Admission, PDB/HPA
- Helm 4 charts and releases; OpenShift (restricted-v2 SCC, Routes)
- Observability setup (OpenTelemetry, Sentry)
- S3-compatible object storage
- Secrets management through the project's manager (for example Doppler or a cloud secret store)
- CI supply-chain hardening: least-privilege tokens, SHA-pinned actions, dependency review, SBOM and build provenance

## Technologies
- OpenTelemetry for distributed tracing
- Sentry for error monitoring
- S3-compatible storage. MinIO Community Edition entered maintenance mode in December 2025 and its repository was later archived; upstream stopped publishing free images in October 2025. Existing MinIO setups need a pinned, project-approved image and a migration decision.
- The project's secrets manager; never commit secrets or bake them into images
- Kubernetes 1.37 newest (match the cluster), Helm 4.3, OpenShift 5.0 newest (4.x common), Argo CD 3.x for GitOps

## Example build commands
```bash
# Python
uv sync --extra dev && uv run pytest

# Node.js
pnpm install && pnpm build

# Java 25 / Spring Boot or Quarkus (Maven wrapper)
./mvnw verify

# Quarkus development mode
./mvnw quarkus:dev
```

## References

Read `references/agent.md` first for the shared build, observability, and storage patterns. Then read only the files for the platform involved:

| Platform | File |
|----------|------|
| Docker images, scanning, signing | `references/docker.md` |
| GitHub Actions | `references/github-actions.md` |
| Kubernetes workloads | `references/kubernetes.md` |
| Helm charts and releases | `references/helm.md` |
| OpenShift | `references/openshift.md` (with `kubernetes.md` and `helm.md`) |

Deploying is outward-facing: production deploys stay a human decision, behind a protected environment, as in the factory design.

