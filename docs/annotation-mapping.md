# Annotation & Feature Mapping: Ingress-NGINX → Istio v1 & Gateway API

Use this reference when translating legacy `networking.k8s.io/v1` `Ingress` manifests to **Istio `networking.istio.io/v1`** or the portable **Kubernetes Gateway API (`gateway.networking.k8s.io/v1`)**.

| Capability | Ingress-NGINX Annotation | Istio (`networking.istio.io/v1`) | Kubernetes Gateway API (`v1`) |
| --- | --- | --- | --- |
| **Listener / TLS Termination** | `spec.tls[].secretName` (same namespace) | `Gateway.spec.servers[].tls` (`credentialName` in gateway namespace) | `Gateway.spec.listeners[].tls.certificateRefs` (+ `ReferenceGrant` if cross-ns) |
| **SSL Redirect** | `nginx.ingress.kubernetes.io/ssl-redirect: "true"` | `VirtualService` HTTP `redirect.scheme: https` (or `Gateway` `tls.httpsRedirect: true`) | `HTTPRoute` filter `RequestRedirect` (`scheme: https`, `statusCode: 301`) |
| **Path Rewrite** | `nginx.ingress.kubernetes.io/rewrite-target: /$2` + `use-regex: "true"` | `VirtualService.spec.http[].rewrite.uri` | `HTTPRoute` filter `URLRewrite` (`ReplacePrefixMatch`) |
| **Request Headers** | `proxy-set-headers` / `configuration-snippet` | `VirtualService.spec.http[].headers.request.set` | `HTTPRoute` filter `RequestHeaderModifier` |
| **Response Headers** | `more_set_headers` / `configuration-snippet` | `VirtualService.spec.http[].headers.response.set` | `HTTPRoute` filter `ResponseHeaderModifier` |
| **Request Timeout** | `nginx.ingress.kubernetes.io/proxy-read-timeout` | `VirtualService.spec.http[].timeout: 10s` | `HTTPRoute.spec.rules[].timeouts` |
| **Retries** | `nginx.ingress.kubernetes.io/proxy-next-upstream-tries` | `VirtualService.spec.http[].retries` (`attempts`, `perTryTimeout`, `retryOn`) | `HTTPRoute.spec.rules[].retry` (GA in Gateway API v1.7) |
| **Canary / Weight Split** | `canary: "true"` + `canary-weight: "10"` (separate Ingress) | `VirtualService.spec.http[].route[].weight` + `DestinationRule` subsets | `HTTPRoute.spec.rules[].backendRefs[].weight` |
| **Circuit Breaking** | Not natively supported | `DestinationRule.spec.trafficPolicy.connectionPool` & `outlierDetection` | Controller-specific policy attachment |
| **Service-to-Service mTLS** | Not supported | `PeerAuthentication` (`PERMISSIVE` → `STRICT`) | Ambient/sidecar mesh policy |
| **Inbound Access Control** | `whitelist-source-range` | `AuthorizationPolicy` (`source.principals`, `ipBlocks`, `remoteIpBlocks`) | `AuthorizationPolicy` / `NetworkPolicy` |
| **Arbitrary Snippets** | `configuration-snippet` (disabled by default for CVEs) | **Eliminated** — use typed Envoy/Istio APIs or `WasmPlugin` / `EnvoyFilter` only as last resort | **Eliminated** — typed, role-oriented CRDs |
| **Max Body Size** | `proxy-body-size: "10m"` | Enforce at backend app (or Envoy `local_rate_limit`/buffer only if strictly required) | Enforce at backend app or controller policy |

## Key Rule of Thumb

- Choose **Kubernetes Gateway API** (`manifests/gateway-api/`) for portable L4/L7 routing across controllers (Istio, Envoy Gateway, Cilium, GKE, kgateway) with clear role separation (`GatewayClass` → infra, `Gateway` → platform team, `HTTPRoute` → app teams).
- Pair with **Istio mesh CRDs** (`DestinationRule`, `PeerAuthentication`, `AuthorizationPolicy`) when you need mTLS, zero-trust identity policies, outlier detection, and circuit breaking.
