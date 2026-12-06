# Kubernetes workloads

Load with the shared rules in `agent.md`. Kubernetes 1.37 is the newest release (August 2026). Clusters often run two or three minors behind, so check `kubectl version` and the provider's supported versions before using a newer field. Package the manifests with Helm (see `helm.md`). The examples below show what the rendered output must contain.

Kubernetes 1.37 notes that affect operations: no beta APIs were removed. kubelet refuses to start on cgroup v1 nodes by default, kube-proxy `ipvs` mode is deprecated, and kube-dns is deprecated in favor of CoreDNS.

## Hardened Deployment

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: orders-api
  labels: { app.kubernetes.io/name: orders-api }
spec:
  replicas: 3
  revisionHistoryLimit: 5
  strategy:
    rollingUpdate: { maxUnavailable: 0, maxSurge: 1 }    # never drop below desired capacity
  selector:
    matchLabels: { app.kubernetes.io/name: orders-api }
  template:
    metadata:
      labels: { app.kubernetes.io/name: orders-api }
    spec:
      automountServiceAccountToken: false                # most apps never call the Kubernetes API
      serviceAccountName: orders-api
      terminationGracePeriodSeconds: 40
      securityContext:
        runAsNonRoot: true
        runAsUser: 10001                                 # match the image's USER; omit on OpenShift
        seccompProfile: { type: RuntimeDefault }
      topologySpreadConstraints:
        - maxSkew: 1
          topologyKey: topology.kubernetes.io/zone
          whenUnsatisfiable: ScheduleAnyway
          labelSelector: { matchLabels: { app.kubernetes.io/name: orders-api } }
      containers:
        - name: app
          image: registry.example.com/orders-api@sha256:<digest>   # deploy the scanned, signed digest
          ports: [{ name: http, containerPort: 8000 }]
          envFrom: [{ configMapRef: { name: orders-api-config } }]
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities: { drop: ["ALL"] }
          volumeMounts: [{ name: tmp, mountPath: /tmp }]          # writable scratch only where needed
          resources:
            requests: { cpu: 250m, memory: 384Mi }
            limits: { memory: 384Mi }                    # memory limit = request; see note on CPU limits
          startupProbe:                                  # gates the other probes during slow starts
            httpGet: { path: /health/live, port: http }
            failureThreshold: 30
            periodSeconds: 2
          readinessProbe:                                # dependencies OK: receive traffic
            httpGet: { path: /health/ready, port: http }
            periodSeconds: 5
          livenessProbe:                                 # process wedged: restart. Never check dependencies here
            httpGet: { path: /health/live, port: http }
            periodSeconds: 10
            failureThreshold: 3
          lifecycle:
            preStop: { sleep: { seconds: 5 } }           # let endpoints update before SIGTERM
      volumes: [{ name: tmp, emptyDir: { sizeLimit: 64Mi } }]
```

Notes:
- **Probes**: liveness must not depend on the database or downstream services. If the DB is slow, every pod restarts at once. Readiness carries dependency checks.
- **CPU limits** throttle latency-sensitive services even when the node is idle. Many teams set CPU requests only, plus memory request = limit. Follow the cluster's policy; a `LimitRange` may require limits.
- **`preStop.sleep`** is a built-in lifecycle action on current Kubernetes. On clusters too old to accept it, use `exec: { command: ["sleep", "5"] }` if the image has a `sleep` binary.
- **Shutdown**: the app must handle `SIGTERM` by finishing in-flight requests within `terminationGracePeriodSeconds`. NestJS uses `enableShutdownHooks()`; Uvicorn and Spring Boot drain gracefully when configured.
- **Secrets**: never commit them to manifests or Helm values. Use the cluster's secret operator (External Secrets Operator, Sealed Secrets, or the cloud's CSI secret store), and mount them as files where the app supports it.

## Namespace guardrails

```yaml
apiVersion: v1
kind: Namespace
metadata:
  name: orders
  labels:
    pod-security.kubernetes.io/enforce: restricted     # Pod Security Admission
    pod-security.kubernetes.io/warn: restricted
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: default-deny, namespace: orders }
spec:
  podSelector: {}
  policyTypes: [Ingress, Egress]                        # then allow only the flows the app needs
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: orders-api-ingress, namespace: orders }
spec:
  podSelector: { matchLabels: { app.kubernetes.io/name: orders-api } }
  ingress:
    # Label of the ingress controller's namespace on this cluster (ingress-nginx shown); OpenShift differs, see openshift.md
    - from: [{ namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: ingress-nginx } } }]
      ports: [{ port: http }]
```

A default-deny egress policy also blocks DNS. Allow egress to the cluster DNS pods (on upstream Kubernetes, `k8s-app: kube-dns` in `kube-system`, UDP and TCP 53), plus each database or API the app calls. OpenShift uses different selectors and ports (see `openshift.md`). Verify with a DNS lookup and an external request from a pod in the namespace.

## Availability

```yaml
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata: { name: orders-api }
spec:
  minAvailable: 2
  selector: { matchLabels: { app.kubernetes.io/name: orders-api } }
---
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata: { name: orders-api }
spec:
  scaleTargetRef: { apiVersion: apps/v1, kind: Deployment, name: orders-api }
  minReplicas: 3
  maxReplicas: 12
  metrics:
    - type: Resource
      resource: { name: cpu, target: { type: Utilization, averageUtilization: 70 } }
```

When an HPA manages replicas, leave `spec.replicas` out of the Deployment that Helm renders, or every upgrade resets the scale.

## RBAC for automation

The CI deploy identity gets a namespaced `Role` limited to the resource kinds the chart creates, plus what Helm itself needs:
- release storage: Helm's default driver keeps release history in Secrets, which would need `get, list, create, update, patch, delete` on **all** Secrets in the namespace, including the application's. The chart's values hold no secrets, so set `HELM_DRIVER=configmap` in the deploy job and grant those verbs on `configmaps` instead;
- `get, list, watch` on `pods`, `replicasets`, and `events` for `--wait`.

With the ConfigMap driver, the deploy identity needs no Secret API access. It still has **indirect** access: it can change the Deployment, so it could mount any Secret in the namespace into a pod it controls. Treat the deployer as able to reach the namespace's Secrets. If they must be isolated from it, put workload changes behind an independent control: a GitOps repository with required reviews, where Argo CD applies changes and CI has no cluster write access. An admission policy restricting which Secrets a workload may mount narrows the blast radius, but doesn't isolate an allowed Secret from someone who can change the code of the workload that mounts it. It never gets `cluster-admin`. Verify an install and a rollback using that identity. Check with `kubectl auth can-i --list --as=system:serviceaccount:orders:deployer -n orders`. Prefer OIDC federation from GitHub Actions to the cluster or cloud over long-lived kubeconfig secrets.

## Verification

```bash
helm template orders ./chart -n orders -f values-prod.yaml --set image.digest="$DIGEST" > rendered.yaml   # render once
kubeconform -strict -kubernetes-version 1.37.0 -summary rendered.yaml
# Pod Security enforces on Pods, not Deployments; for workload templates it only warns (the namespace sets warn: restricted).
# --warnings-as-errors turns those warnings into a failing exit code.
kubectl apply --dry-run=server --warnings-as-errors -n orders -f rendered.yaml
# Exercise real Pod admission (enforce) with a Pod built from the rendered template (mikefarah yq v4).
# `create` with generateName always tests creation, never an update of an existing Pod.
# A server dry-run needs the same RBAC as a real request: run it as a verifier identity allowed to
# `create` pods in orders (the deployer above only reads Pods).
yq 'select(.kind == "Deployment") | {"apiVersion": "v1", "kind": "Pod",
    "metadata": {"generateName": "psa-check-", "namespace": "orders",
                 "labels": .spec.template.metadata.labels,
                 "annotations": (.spec.template.metadata.annotations // {})},
    "spec": .spec.template.spec}' rendered.yaml   | kubectl create --dry-run=server -f -
kubectl rollout status deployment/orders-api -n orders --timeout=10m
```

Test a rollout that fails readiness and confirm the previous ReplicaSet keeps serving.
