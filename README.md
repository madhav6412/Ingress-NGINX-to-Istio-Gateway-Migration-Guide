# Ingress-NGINX to Istio Gateway Migration

An end-to-end, CLI-driven Kubernetes migration lab demonstrating a **zero-downtime migration from retired `kubernetes/ingress-nginx` (EOL March 2026) to Istio Gateway (Envoy)**—with an optional **portable Kubernetes Gateway API (`v1`)** track, TLS termination, progressive canary traffic shifting, `STRICT` mTLS lockdown, rollback automation, and GitHub Actions CI.

No VS Code tasks, no manual port-forwards, and no double-hop proxy hacks. Everything runs cleanly from any Linux, macOS, or WSL2 terminal via `make`.

---

## Architecture

Both controllers run **independently** via isolated Kind `NodePort` mappings and route to the **exact same backend Services** in the `apps` namespace:

```mermaid
flowchart LR
    Client["Client (curl / CI)"]

    subgraph Kind["Kind Cluster (ingress-istio-migration)"]
        subgraph Legacy["Legacy Baseline (Removed in Phase 5)"]
            NGINX["Ingress-NGINX<br/>controller-v1.15.1<br/>NodePort 30080/30443"]
        end

        subgraph Target["Target Edge (Istio 1.32.1)"]
            IGW["istio-ingressgateway<br/>Envoy Proxy<br/>NodePort 31080/31443"]
            GWAPI["k8s-gateway-istio<br/>Gateway API v1 (Optional)<br/>NodePort 32080"]
        end

        subgraph Apps["Namespace: apps (istio-injection: enabled)"]
            HTTPBIN["httpbin<br/>(go-httpbin 2.26.0)"]
            ECHOV1["echo-v1"]
            ECHOV2["echo-v2"]
        end
    end

    Client -->|":8080 / :8443<br/>app.local, echo.local"| NGINX
    Client -->|":8081 / :8444<br/>app.istio.local, app.local"| IGW
    Client -.->|":8082<br/>app.gw.local"| GWAPI

    NGINX -->|"Plaintext HTTP<br/>(PERMISSIVE mTLS)"| HTTPBIN
    NGINX -->|"Plaintext HTTP"| ECHOV1
    IGW -->|"Auto mTLS → STRICT"| HTTPBIN
    IGW -->|"Weighted Canary"| ECHOV1
    IGW -->|"Weighted Canary"| ECHOV2
    GWAPI -.->|"HTTPRoute"| HTTPBIN
```

---

## Migration Lifecycle

| Phase | Command | What It Does |
| --- | --- | --- |
| **0. Tooling** | `make tools` | Installs pinned `kind` (`v0.33.0`), `kubectl` (stable), and `istioctl` (`1.32.1`) into `./.bin` (skips already-installed tools). |
| **1. Baseline** | `make baseline` | Creates the Kind cluster, installs `ingress-nginx` (`controller-v1.15.1`), generates a local CA + SAN TLS cert, deploys shared `httpbin` & `echo-v1`/`v2` workloads, and applies baseline `Ingress` rules. |
| **2. Istio Side-by-Side** | `make istio` | Installs Istio `1.32.1` with JSON access logs and a `NodePort` gateway, syncs `lab-tls` into `istio-system`, enables **`PERMISSIVE` mTLS** so legacy NGINX traffic never drops, restarts `apps` to inject sidecars, and deploys `Gateway`, `VirtualService`, and `DestinationRule` resources. |
| **3. Parity Validation** | `make validate` | Runs end-to-end checks against **both** controllers: HTTP `200 OK`, JSON payloads, `/api/*` → `/*` rewrites, custom headers, TLS chain/SNI verification, `Server` signatures, and negative `404` checks. |
| **4. Canary Shift** | `make canary V1=50 V2=50` | Progressively shifts `echo.istio.local` traffic weights between `v1` and `v2`. Verify live distribution with `make validate-canary`. |
| **Bonus: Gateway API** | `make gateway-api` | Installs Kubernetes Gateway API CRDs (`v1.7.0`) and deploys portable `Gateway` + `HTTPRoute` resources on `localhost:8082`. Verify with `make validate-gateway-api`. |
| **5. Decommission** | `make decommission` | Runs Istio pre-flight validation, removes legacy `Ingress` manifests, promotes mTLS to **`STRICT`**, applies least-privilege `AuthorizationPolicy`, and uninstalls the full Ingress-NGINX manifest (including webhooks & RBAC). |
| **Post-Cutover Check** | `make validate-post-migration` | Proves `ingress-nginx` namespace is deleted, `PeerAuthentication` is `STRICT`, `AuthorizationPolicy` is active, and Istio Gateway continues serving `200 OK`. |
| **Rollback** | `make rollback` | Reverts to `PERMISSIVE` mTLS, removes strict `AuthorizationPolicy`, and restores Ingress-NGINX + baseline `Ingress` rules. |
| **Cleanup** | `make down` | Deletes the Kind cluster and removes local `.bin/` and `.certs/` directories. |

---

## Quickstart

### Prerequisites
- Linux, macOS, or WSL2 (Ubuntu 20.04+) with **Docker** running
- `curl`, `tar`, `jq`, `openssl`, `make`, and `bash` 4+
- ~4 GB free RAM (Kind + Istio + workloads)

### Run End-to-End

```bash
git clone https://github.com/madhav6412/Ingress-NGINX-to-Istio-Gateway-Migration-Guide.git
cd Ingress-NGINX-to-Istio-Gateway-Migration-Guide

# 1. Inspect available commands
make help

# 2. Install pinned CLI tools into ./.bin (optional if already installed)
make tools
export PATH="${PWD}/.bin:${PATH}"

# 3. Deploy Phase 1 (NGINX baseline) + Phase 2 (Istio side-by-side)
make up

# 4. Validate parity across both controllers
make validate

# 5. Shift canary traffic on Istio VirtualService (90/10 -> 50/50 -> 0/100)
make canary V1=50 V2=50
make validate-canary

make canary V1=0 V2=100
make validate-canary

# 6. (Optional) Deploy & validate portable Kubernetes Gateway API HTTPRoute
make gateway-api
make validate-gateway-api

# 7. Decommission Ingress-NGINX, lock down STRICT mTLS + AuthZ, and re-verify
make decommission
make validate-post-migration

# 8. (Optional) Test rollback back to dual-controller coexistence
make rollback
make validate

# 9. Clean up cluster and local artifacts
make down
```

---

## Endpoints & Ports

| Entrypoint | HTTP | HTTPS | Hostnames | Expected `Server` |
| --- | --- | --- | --- | --- |
| Ingress-NGINX (Baseline) | `http://localhost:8080` | `https://localhost:8443` | `app.local`, `echo.local` | omitted (`v1.15.1`) / `nginx` |
| Istio Gateway (`networking.istio.io/v1`) | `http://localhost:8081` | `https://localhost:8444` | `app.istio.local`, `echo.istio.local`, `app.local`, `echo.local` | `istio-envoy` |
| Kubernetes Gateway API (`HTTPRoute`, optional) | `http://localhost:8082` | — | `app.gw.local` | `istio-envoy` |

### Manual Verification Examples

```bash
# HTTP via Ingress-NGINX (baseline)
curl -sS -H "Host: app.local" http://127.0.0.1:8080/api/get | jq '.url'

# HTTP via Istio Gateway (migrated) with response header check
curl -sS -D - -H "Host: app.istio.local" http://127.0.0.1:8081/api/get | grep -iE '^(HTTP/|server:|x-edge-controller:)'

# TLS verification using the generated local CA (no -k / --insecure)
curl -sS --cacert .certs/ca.crt \
  --resolve app.istio.local:8444:127.0.0.1 \
  https://app.istio.local:8444/get | jq '.url'
```

---

## Repository Structure

```text
.
├── .github/workflows/ci.yml        # Lint (shellcheck, yamllint, kubeconform) + full E2E Kind test
├── Makefile                        # Self-documenting CLI workflow for every migration phase
├── kind-config.yaml                # Isolated NodePort/hostPort mappings (no LoadBalancer pending)
├── manifests/
│   ├── app/                        # Shared 'apps' namespace, go-httpbin, echo-v1/v2
│   ├── ingress/                    # Baseline Ingress-NGINX manifests (TLS + separate rewrite rule)
│   ├── istio/                      # IstioOperator, Gateway, VirtualServices, DestinationRules, mTLS & AuthZ
│   └── gateway-api/                # Optional portable Kubernetes Gateway API v1 Gateway & HTTPRoute
├── scripts/                        # Modular, idempotent lifecycle scripts (common.sh shared library)
├── tests/validate.sh               # Parity, rewrite, header, TLS, canary, negative & post-cutover suite
└── docs/
    ├── migration-runbook.md        # Production cutover & rollback checklist
    ├── annotation-mapping.md       # Ingress-NGINX -> Istio v1 & Gateway API mapping table
    └── behavior-changes.md         # Key behavioral differences (Envoy vs NGINX)
```

---

## CI Pipeline

[`.github/workflows/ci.yml`](.github/workflows/ci.yml) runs on every push and pull request:
1. **`lint`**: `shellcheck -x -P scripts`, `yamllint`, and `kubeconform -strict` manifest validation.
2. **`e2e-migration`**: Spins up a real Kind cluster and executes the entire lifecycle (`baseline` → `istio` → `validate` → `canary` → `gateway-api` → `decommission` → `validate-post-migration` → `rollback` → `down`).

---

## Engineering Decisions Highlighted

- **Zero-downtime mTLS transition**: Starts with `PeerAuthentication: PERMISSIVE` while Ingress-NGINX (non-mesh plaintext) coexists with Istio, and only promotes to `STRICT` mTLS + SPIFFE-based `AuthorizationPolicy` after pre-flight validation and NGINX removal.
- **No `configuration-snippet` dependency**: Replaces CVE-prone untyped NGINX snippets with typed `VirtualService` / `HTTPRoute` header and rewrite rules.
- **Proper TLS secret scoping**: Places `lab-tls` in `apps` for Ingress-NGINX and in `istio-system` for `istio-ingressgateway` (matching Istio's gateway-namespace requirement).
- **Clean webhook decommissioning**: Deletes the full Ingress-NGINX manifest (including `ValidatingWebhookConfiguration` and RBAC) rather than leaving orphaned cluster-scoped resources that break rollbacks.
- **Safe negative & rewrite testing**: Separates regex-rewrite rules from `/` in NGINX Ingress (avoiding `rewrite-target` bleed) and tests `404` responses, JSON payloads, and verified TLS chains instead of checking only a `Server` header.

---

## Documentation

- [Production Migration Runbook](docs/migration-runbook.md)
- [Annotation Mapping: Ingress-NGINX → Istio v1 & Gateway API](docs/annotation-mapping.md)
- [Key Behavior Changes (Envoy vs NGINX)](docs/behavior-changes.md)

## Troubleshooting

- **Ports 8080–8082 / 8443–8444 already in use**: Override via env vars (or edit `kind-config.yaml`). For example, stop conflicting local services before running `make baseline`.
- **Docker permission denied on Linux/WSL2**: Add your user to the `docker` group (`sudo usermod -aG docker "$USER" && newgrp docker`).
- **Gateway logs & config debugging**:
  ```bash
  kubectl -n istio-system logs -l app=istio-ingressgateway --tail=50
  istioctl analyze -n apps
  kubectl get gateway,virtualservice,destinationrule,peerauthentication,authorizationpolicy -n apps
  ```
- **Clean reset**: `RECREATE=true make baseline` or `make down && make up`.
