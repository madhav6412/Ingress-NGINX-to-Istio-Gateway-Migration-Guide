# Production Migration Runbook: Ingress-NGINX to Istio Gateway

This runbook captures the exact zero-downtime migration sequence automated by this repository, along with how each step maps to a production cloud cluster (EKS / GKE / AKS / bare-metal).

## Why Migrate Now?

Community `kubernetes/ingress-nginx` reached **end of life in March 2026** (no further releases, bug fixes, or security patches). Running an unmaintained edge proxy creates escalating CVE and compliance exposure (SOC 2, PCI-DSS, HIPAA). Migrating to **Istio Gateway** (classic `networking.istio.io/v1` or portable Kubernetes **Gateway API `v1`**) provides an actively maintained Envoy data plane, native traffic splitting, mTLS, circuit breaking, and role-oriented configuration.

---

## Pre-Flight Checklist

- [ ] Inventory all existing `Ingress` objects and annotations (`kubectl get ingress -A -o yaml`).
- [ ] Flag high-risk annotations (`configuration-snippet`, `server-snippet`, `auth-url`, custom Lua) that do not translate 1:1.
- [ ] Confirm TLS `Secret` placement: Istio Gateway requires TLS secrets in the **gateway proxy namespace** (`istio-system`), not the workload namespace.
- [ ] Verify cluster resources for side-by-side operation (both controllers run concurrently during migration).
- [ ] Confirm rollback procedure and DNS TTL is lowered (e.g., 60s) before production cutover.

---

## Phase 1 — Baseline (Ingress-NGINX)

```bash
make baseline
make validate-baseline
```

- Provisions a Kind cluster with isolated NodePort mappings (`:8080/:8443` for Ingress-NGINX, `:8081/:8444` for Istio Gateway, `:8082` for optional Gateway API).
- Deploys shared workloads (`httpbin` and `echo-v1`/`echo-v2`) into the `apps` namespace.
- Generates a local CA and SAN TLS certificate synced into `apps/lab-tls`.
- Applies baseline NGINX `Ingress` rules including path rewriting (`/api/*` → `/*`) and TLS termination.

---

## Phase 2 — Side-by-Side Istio Install (Coexistence)

```bash
make istio
```

Critical production detail:
1. **`PeerAuthentication` starts in `PERMISSIVE` mode** (`manifests/istio/peer-authentication-permissive.yaml`).
   - Because Ingress-NGINX does **not** carry an Istio sidecar, it sends plaintext HTTP to `apps` pods.
   - Switching to `STRICT` mTLS before decommissioning Ingress-NGINX would immediately cause `502 Bad Gateway` errors for legacy traffic.
2. Workloads are enrolled via a rolling restart (`kubectl rollout restart deployment -n apps`) with zero downtime.
3. `istio-ingressgateway` is exposed independently via NodePort `31080`/`31443` (never double-hopped through NGINX).
4. `istioctl analyze -n apps` validates the generated Envoy configuration.

---

## Phase 3 — Parity Validation

```bash
make validate
```

Verifies both controllers against the **same backend Services** across:
- HTTP `200 OK` responses and valid JSON payloads (`/get`)
- Path prefix rewriting (`/api/get` → `/get`)
- Request & response header injection (`x-migrated-from`, `x-edge-controller`)
- Cutover hostname parity (`Host: app.local` works on **both** controllers)
- TLS 1.2+ certificate chain & SNI verification (no `-k` / `--insecure`)
- Negative routing (`Host: unknown.local` → `404`)

---

## Phase 4 — Progressive Canary Traffic Shift

In production, you shift ingress traffic gradually using **weighted DNS (Route 53 / Cloud DNS)** or an upstream global load balancer between the Ingress-NGINX LB IP and the Istio Gateway LB IP.

At the service-routing layer inside Istio, `make canary` demonstrates progressive weighted shifting between `echo-v1` and `echo-v2`:

```bash
make canary V1=90 V2=10 && make validate-canary
make canary V1=50 V2=50 && make validate-canary
make canary V1=0  V2=100 && make validate-canary
```

**Production cutover monitoring:** Watch Envoy access logs (`kubectl -n istio-system logs -l app=istio-ingressgateway -f`), p95/p99 latency, and 4xx/5xx error rate before advancing each weight step.

---

## Phase 5 — Zero-Trust Lockdown & Decommission

```bash
make decommission
make validate-post-migration
```

`scripts/decommission-nginx.sh` executes a safe cutover sequence:
1. Re-runs `tests/validate.sh istio` as a **pre-flight gate** (aborts if Istio fails any check).
2. Deletes legacy `Ingress` resources.
3. Promotes `PeerAuthentication` in `apps` from `PERMISSIVE` → **`STRICT` mTLS**.
4. Applies `AuthorizationPolicy` restricting inbound calls to `cluster.local/ns/istio-system/sa/istio-ingressgateway-service-account`.
5. Deletes the full Ingress-NGINX manifest (including `ClusterRole`, `IngressClass`, and `ValidatingWebhookConfiguration` — not just the namespace!).
6. Verifies `ingress-nginx` is gone, mTLS is `STRICT`, AuthZ is active, and Istio still serves `200 OK`.

> **Note:** If you also deployed the optional Kubernetes Gateway API bonus (`make gateway-api`), run `make validate-gateway-api` **before** `make decommission`, or add the `k8s-gateway-istio` service account principal to `authorization-policy-strict.yaml`.

---

## Rollback Procedure

If anomalies appear after cutover:

```bash
make rollback
make validate
```

This:
1. Removes the `allow-only-istio-gateway` `AuthorizationPolicy`.
2. Reverts `PeerAuthentication` back to `PERMISSIVE`.
3. Reinstalls Ingress-NGINX and reapplies baseline `Ingress` resources.
4. Re-validates parity across both controllers.
