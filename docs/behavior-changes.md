# Key Behavior Changes: Ingress-NGINX → Istio Gateway (Envoy)

This document summarizes real behavioral differences you will observe when migrating workloads from `kubernetes/ingress-nginx` to Istio's Envoy-based Gateway.

### 1. Default `Server` Header
- Ingress-NGINX `controller-v1.15.1` omits the `Server` header by default (hardened configuration; older releases emitted `Server: nginx`).
- Istio Gateway responds with `server: istio-envoy` (HTTP/2 lowercases header names automatically).

### 2. TLS Secret Namespace & Protocol Defaults
- **Ingress-NGINX** reads TLS `Secret` objects from the same namespace as the `Ingress` resource.
- **Istio Gateway** (`networking.istio.io/v1`) reads `credentialName` from the **gateway proxy's namespace** (`istio-system`), preventing cross-namespace secret leaks.
- Minimum TLS version is set explicitly (`minProtocolVersion: TLSV1_2`).

### 3. Path Rewrite Semantics
- In Ingress-NGINX, `rewrite-target` applies to **all paths** in the same `Ingress` object, forcing regex-rewrite paths into separate `Ingress` resources.
- In Istio `VirtualService` and Gateway API `HTTPRoute`, `rewrite` / `URLRewrite` is scoped **per match rule**, eliminating accidental rewrite bleed across unrelated routes.

### 4. Request Body Size Limits (`proxy-body-size`)
- Ingress-NGINX defaults to `client_max_body_size 1m` and commonly relies on `proxy-body-size` annotations.
- Istio/Envoy does **not** enforce NGINX's `1m` default limit out of the box. Enforce explicit payload limits in your application (or dedicated API gateway/WAF layer) rather than buffering large payloads in the proxy.

### 5. Dual-Controller mTLS Transition
- When sidecar injection is enabled in a namespace that is still served by Ingress-NGINX, `PeerAuthentication` **must** remain `PERMISSIVE` during migration so non-mesh plaintext requests from NGINX are accepted.
- Promote to `STRICT` mTLS and apply least-privilege `AuthorizationPolicy` **only after** all traffic has shifted and Ingress-NGINX is removed.

### 6. Observability & Structured Access Logs
- In this lab, `manifests/istio/istio-operator.yaml` enables JSON access logs on `istio-ingressgateway` (`/dev/stdout`), giving structured fields (`authority`, `path`, `response_code`, `duration`, `upstream_host`) ready for Loki/ELK/Datadog ingestion.
- Envoy also exposes native Prometheus metrics on port `15090` (`:15020/stats/prometheus`).

### 7. No Arbitrary Snippet Injection
- Ingress-NGINX `configuration-snippet` and `server-snippet` annotations have historically been a major source of CVEs and are disabled by default in modern releases.
- Istio replaces untyped NGINX directives with typed CRDs (`VirtualService`, `DestinationRule`, `AuthorizationPolicy`), which are validated by `istioctl analyze` and admission webhooks before hitting Envoy.
