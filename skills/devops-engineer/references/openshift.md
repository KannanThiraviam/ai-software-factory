# OpenShift

Load with `kubernetes.md` and `helm.md`; OpenShift adds the rules below. OpenShift 5.0 (November 2026) is the newest release, and 4.x clusters remain common. This guidance reflects established OpenShift 4.x behavior, and the 5.0 release notes couldn't be checked when it was written. Before relying on a detail for a 5.0 cluster, confirm it in Red Hat's release notes for the cluster's version (`oc version`).

## Security Context Constraints

The default SCC depends on the installation. Red Hat documents `restricted-v3` (which requires pod-level user namespaces) as the default on new 4.20 installations. Earlier releases, and clusters upgraded from them, use `restricted-v2` (the default since 4.11). The rules below are `restricted-v2`'s. `restricted-v3` keeps the same goals (non-root, no privilege escalation, no fixed UIDs), but its UID mapping differs, so check Red Hat's documentation for that SCC when it admits your pods:
- The pod runs with an **arbitrary UID** from the namespace's assigned range, and with **GID 0**.
- `allowPrivilegeEscalation: false`, all capabilities dropped, and the `RuntimeDefault` seccomp profile are required.
- Don't set `runAsUser`, `runAsGroup`, or `fsGroup` to fixed values. A UID outside the namespace range is rejected. Set `openshift: true` in the chart values so the template omits `runAsUser`.

Images must therefore work under an unknown UID:

```dockerfile
# Any path the app writes to must be group-writable by GID 0
RUN mkdir -p /app/var && chgrp -R 0 /app/var && chmod -R g=u /app/var
USER 10001
```

Prefer `readOnlyRootFilesystem` plus an `emptyDir` for scratch space. Never request `anyuid` or `privileged` SCCs for an application. If a vendor image demands one, treat it as a security finding and escalate.

Check which SCC admitted a pod with `oc get pod <name> -o jsonpath='{.metadata.annotations.openshift\.io/scc}'`.

## NetworkPolicy on OpenShift (OVN-Kubernetes)

The upstream examples in `kubernetes.md` need OpenShift selectors:

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: allow-router-and-dns, namespace: orders }
spec:
  podSelector: { matchLabels: { app.kubernetes.io/name: orders-api } }
  policyTypes: [Ingress, Egress]
  ingress:
    - from: [{ namespaceSelector: { matchLabels: { policy-group.network.openshift.io/ingress: "" } } }]
      ports: [{ port: http }]                     # only the app port, not every listener
  egress:
    - to: [{ namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: openshift-dns } } }]
      ports: [{ protocol: UDP, port: 5353 }, { protocol: TCP, port: 5353 }]   # OpenShift DNS listens on 5353
```

Verify an external request through the Route and a DNS lookup from a pod in the namespace after applying default-deny.

## Exposing services: Routes

```yaml
apiVersion: route.openshift.io/v1
kind: Route
metadata:
  name: orders-api
  annotations:
    haproxy.router.openshift.io/timeout: 30s
spec:
  host: orders.apps.example.com
  to: { kind: Service, name: orders-api }
  port: { targetPort: http }
  tls:
    termination: edge                       # or reencrypt to keep TLS to the pod
    insecureEdgeTerminationPolicy: Redirect
```

Clusters that standardize on the Kubernetes Gateway API or `Ingress` can use those instead. Follow the platform team's convention, and keep the chart's choice behind a values flag.

## Workloads and builds

- Use `Deployment`, not `DeploymentConfig`. DeploymentConfig has been deprecated since 4.14.
- Build images in CI (GitHub Actions) and push to the registry by digest. Use OpenShift BuildConfigs or ImageStreams only where the platform team requires them.
- Use the project's quotas and `LimitRange` defaults (`oc describe quota,limitrange -n <project>`) to size requests.

## Commands

```bash
oc login --server=https://api.example.com:6443 --token="$OC_TOKEN"   # CI: a namespaced service account token
oc project orders
helm upgrade --install orders ./chart -f values-openshift.yaml --set openshift=true --rollback-on-failure --wait --timeout 10m
oc rollout status deployment/orders-api
oc adm policy who-can update deployments -n orders                  # verify the deploy identity's reach
```

OpenShift GitOps (Argo CD) and OpenShift Pipelines (Tekton) are the platform-native alternatives to deploying from GitHub Actions. Use them when the platform team provides them.
