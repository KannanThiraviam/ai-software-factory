# Helm charts and releases

Load with the shared rules in `agent.md` and the workload rules in `kubernetes.md`. Helm 4 is current (4.3.x as of December 2026). Charts with `apiVersion: v2` work unchanged in Helm 4. Charts v3 is experimental, so don't author charts against it.

## Helm 4 changes that affect pipelines

- **Server-side apply** is the default for new releases. Releases first installed with Helm 3 keep client-side apply on upgrade and rollback unless you pass `--server-side=true` (the flag takes a value on `upgrade` and `rollback`). Field-ownership conflicts with other controllers now surface as errors instead of silent overwrites.
- **Renamed flags**: `--atomic` is now `--rollback-on-failure`, and `--force` is now `--force-replace`. The old names still work but warn, so update scripts now.
- **Post-renderers** are plugins. `--post-renderer` takes a plugin name, not an executable path.
- **Registries**: `helm registry login` takes a domain only (`registry.example.com`), not a URL. Install by digest (`oci://registry.example.com/charts/orders-api@sha256:<digest>`) to deploy exactly the chart you tested.

## Chart layout

```text
chart/
  Chart.yaml            # apiVersion: v2; version (chart) and appVersion (image)
  Chart.lock            # committed: pins dependency versions
  values.yaml           # safe defaults: hardened securityContext, no secrets
  values.schema.json    # JSON Schema: rejects typos and wrong types at install time
  templates/
    deployment.yaml  service.yaml  networkpolicy.yaml  pdb.yaml  hpa.yaml  serviceaccount.yaml
    _helpers.tpl
```

## Values: hardened by default, OpenShift-aware

```yaml
# values.yaml
image:
  repository: registry.example.com/orders-api
  digest: ""                       # required; set by CI to the scanned, signed digest
replicaCount: 3                    # used only when autoscaling is disabled; keep it >= the PDB minimum
openshift: false                   # true: let OpenShift assign the UID (restricted SCCs)
podSecurityContext:
  runAsNonRoot: true
  runAsUser: 10001                 # dropped by the template when openshift: true
  seccompProfile: { type: RuntimeDefault }
containerSecurityContext:
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: true
  capabilities: { drop: ["ALL"] }
autoscaling: { enabled: true, minReplicas: 3, maxReplicas: 12 }
```

```yaml
# templates/deployment.yaml (excerpt)
spec:
  {{- if not .Values.autoscaling.enabled }}
  replicas: {{ required "replicaCount is required when autoscaling is disabled" .Values.replicaCount }}
  {{- end }}
  template:
    spec:
      securityContext:
        {{- $psc := deepCopy .Values.podSecurityContext }}
        {{- if .Values.openshift }}{{- $_ := unset $psc "runAsUser" }}{{- end }}
        {{- toYaml $psc | nindent 8 }}
      containers:
        - name: app
          image: "{{ .Values.image.repository }}@{{ required "image.digest is required" .Values.image.digest }}"
          securityContext:
            {{- toYaml .Values.containerSecurityContext | nindent 12 }}
```

Mark `image.digest` as required in `values.schema.json` as well, so a missing digest fails at install time, not after a rollout.

## Secrets

Values files are committed and shown by `helm get values`. Keep secrets out of them. Reference a `Secret` created by the cluster's secret operator (External Secrets Operator, Sealed Secrets) by name in values, and mount it.

## Lint, render, and deploy in CI

```bash
set -euo pipefail
# DIGEST = the image digest that passed scanning and signing; reuse it in every step
helm lint ./chart --strict -f values-prod.yaml --set image.digest="$DIGEST"
PKG_DIR=$(mktemp -d)                                   # empty dir: no leftover archives
helm package ./chart -d "$PKG_DIR"
CHART_TGZ=$(ls "$PKG_DIR"/*.tgz)                       # exactly the archive this run produced
# Validate the packaged archive itself, then push that same file
helm template orders "$CHART_TGZ" -n orders -f values-prod.yaml --set image.digest="$DIGEST" > rendered.yaml
kubeconform -strict -kubernetes-version 1.37.0 -summary rendered.yaml
CHART_DIGEST=$(helm push "$CHART_TGZ" oci://registry.example.com/charts 2>&1 | sed -n 's/^Digest: //p')
test -n "$CHART_DIGEST"

helm upgrade --install orders "oci://registry.example.com/charts/orders-api@${CHART_DIGEST}" \
  -n orders -f values-prod.yaml --set image.digest="$DIGEST" \
  --rollback-on-failure --wait --timeout 10m
```

Validation renders the packaged archive, the same archive is pushed, and deployment uses its pushed digest and the same image digest, so the deployed release is the one that was validated. Render with `autoscaling.enabled=false` as well, to check the replica branch.

Pass `--wait` and `--timeout` explicitly: don't rely on default wait behavior across Helm versions. Run the deploy job with a namespaced deploy identity (see RBAC in `kubernetes.md`), behind a GitHub environment with required reviewers for production. In the factory, merging and production deploys stay human decisions.

For GitOps instead of `helm upgrade` from CI, Argo CD (3.x; OpenShift GitOps is based on it) syncs the chart from Git. CI then only updates the image digest in the environment's values file.
